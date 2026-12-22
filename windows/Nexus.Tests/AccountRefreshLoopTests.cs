using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text.Json.Nodes;
using Microsoft.Extensions.Logging;
using Nexus.Agent.Account;
using Nexus.Agent.Security;
using Nexus.Agent.Server;
using Nexus.Core.Entitlements;
using Nexus.Core.Protocol;
using Nexus.DevClient;

namespace Nexus.Tests;

/// <summary>Wall clock, monotonic clock and timers move only by <see cref="Advance"/>.</summary>
internal sealed class VirtualTime(DateTimeOffset now) : TimeProvider
{
    private readonly Lock _lock = new();
    private readonly List<VirtualTimer> _timers = [];
    private readonly DateTimeOffset _start = now;
    private DateTimeOffset _now = now;

    public override DateTimeOffset GetUtcNow()
    {
        lock (_lock)
        {
            return _now;
        }
    }

    public override long TimestampFrequency => TimeSpan.TicksPerSecond;

    public override long GetTimestamp() => (GetUtcNow() - _start).Ticks;

    public int Timers
    {
        get
        {
            lock (_lock)
            {
                return _timers.Count;
            }
        }
    }

    public void Advance(TimeSpan by)
    {
        List<VirtualTimer> due;
        lock (_lock)
        {
            _now += by;
            due = [.. _timers.Where(t => t.Take(_now))];
        }
        due.ForEach(t => t.Fire());
    }

    public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period)
    {
        var timer = new VirtualTimer(this, () => callback(state));
        timer.Change(dueTime, period);
        lock (_lock)
        {
            _timers.Add(timer);
        }
        return timer;
    }

    private sealed class VirtualTimer(VirtualTime owner, Action fire) : ITimer
    {
        private DateTimeOffset? _due;
        private TimeSpan _period;

        public void Fire() => fire();

        public bool Take(DateTimeOffset now)
        {
            if (_due is not { } due || now < due)
            {
                return false;
            }
            _due = _period > TimeSpan.Zero ? now + _period : null;
            return true;
        }

        public bool Change(TimeSpan dueTime, TimeSpan period)
        {
            lock (owner._lock)
            {
                _due = dueTime == Timeout.InfiniteTimeSpan ? null : owner._now + dueTime;
                _period = period;
            }
            return true;
        }

        public void Dispose()
        {
            lock (owner._lock)
            {
                owner._timers.Remove(this);
            }
        }

        public ValueTask DisposeAsync()
        {
            Dispose();
            return ValueTask.CompletedTask;
        }
    }
}

/// <summary>REF-2: weeks of the service without a phone, by minute steps of a virtual clock, with a fake account server.</summary>
public sealed class AccountRefreshLoopTests : IDisposable
{
    private static readonly AccountServerConfig Server = AccountServerConfig.ForTests(new Uri("https://accounts.test/"), FakeAccountServer.AnonKey);
    private static readonly TimeSpan Step = AccountRefreshLoop.Interval;

    private readonly string _dir = Path.Combine(Path.GetTempPath(), "nexus-refresh-" + Guid.NewGuid().ToString("N"));
    private readonly System.Text.Json.JsonDocument _doc = EntitlementVerifierTests.Fixture();
    private readonly VirtualTime _time = new(DateTimeOffset.FromUnixTimeSeconds(DateTimeOffset.UtcNow.ToUnixTimeSeconds()));
    private readonly MemoryEntitlementStore _entitlementStore = new();
    private readonly LoopLogger _log = new();
    private readonly CapturingLogger _clientLog = new();
    private readonly List<string> _audit = [];
    private readonly FileDeviceKey _key;
    private readonly EntitlementTracker _tracker;
    private readonly RefreshTokenStore _store;
    private readonly FakeAccountServer _fake;
    private readonly AccountClient _client;
    private readonly AccountRefreshLoop _loop;
    private string _plan = "pro";

    private sealed class LoopLogger : ILogger<AccountRefreshLoop>
    {
        public List<string> Lines { get; } = [];

        public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;

        public bool IsEnabled(LogLevel logLevel) => true;

        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter) =>
            Lines.Add($"{logLevel} {formatter(state, exception)}{exception}");
    }

    public AccountRefreshLoopTests()
    {
        AgentTestHost.TrustTestAccount();
        Directory.CreateDirectory(_dir);
        _key = FileDeviceKey.OpenOrCreate(_dir);
        var pcId = Nexus.Core.Security.PcIdDerivation.FromSpki(_key.Spki);
        _tracker = new EntitlementTracker(new EntitlementVerifier(EntitlementVerifierTests.TestTrust(_doc)), pcId, _entitlementStore, new SystemEntitlementClock(_time));
        _store = new RefreshTokenStore(_dir, new XorProtector());
        _fake = new FakeAccountServer(_ =>
        {
            var iat = _time.GetUtcNow().ToUnixTimeSeconds();
            return EntitlementVerifierTests.Sign(_doc, _plan == "pro"
                ? EntitlementVerifierTests.Payload(pcId, iat, iat + 86_400, iat + 86_400 + 604_800)
                : EntitlementVerifierTests.Payload(pcId, iat, iat + 86_400, iat + 86_400, plan: "free", features: ""));
        })
        { Clock = _time.GetUtcNow };
        _client = new AccountClient(Server, _fake, _key, pcId, "PC", _tracker, _store, _time, _clientLog, [],
            (action, ok, error) => _audit.Add($"{action} {ok} {error}"));
        var random = new Random(20261222); // the same run every time
        _loop = new AccountRefreshLoop(() => _client, _tracker, _time, new RefreshSchedule(_time.GetUtcNow(), random.NextDouble), _log);
    }

    public void Dispose()
    {
        _loop.Dispose();
        _client.Dispose();
        _key.Dispose();
        _doc.Dispose();
        AgentTestHost.DeleteDirectory(_dir);
    }

    private void SignIn() => _store.Save(_fake.SignIn(_key.Spki));

    private EntitlementStatus Plan => _tracker.Current;

    /// <summary>One minute of the service: both loops.</summary>
    private async Task StepAsync()
    {
        _time.Advance(Step);
        _tracker.Tick();
        await _loop.TickAsync(_client, CancellationToken.None);
    }

    private async Task RunAsync(TimeSpan length, Action? each = null)
    {
        for (var passed = TimeSpan.Zero; passed < length; passed += Step)
        {
            await StepAsync();
            each?.Invoke();
        }
    }

    /// <summary>Virtual time until <paramref name="condition"/>; fails after <paramref name="limit"/> plus one step of the loop.</summary>
    private async Task WithinAsync(TimeSpan limit, Func<bool> condition)
    {
        for (var passed = TimeSpan.Zero; !condition(); passed += Step)
        {
            Assert.True(passed <= limit, $"not within {limit}");
            await StepAsync();
        }
    }

    private async Task StartProAsync()
    {
        SignIn();
        await WithinAsync(TimeSpan.FromMinutes(3), () => Plan.Plan == "pro");
    }

    [Fact]
    public async Task Thirty_days_without_a_phone_stay_pro_and_active()
    {
        await StartProAsync();
        await RunAsync(TimeSpan.FromDays(30), () => Assert.Equal((EntitlementState.Active, "pro"), (Plan.State, Plan.Plan)));
        Assert.InRange(_fake.TokenRequests, 50, 75);
        Assert.Equal(_fake.CurrentRefresh, _store.Load());
        Assert.DoesNotContain(_audit, a => a.Contains("False", StringComparison.Ordinal));
        Assert.Empty(_log.Lines);
    }

    [Fact]
    public async Task Three_days_offline_are_grace_and_end_soon_after_the_network_is_back()
    {
        await StartProAsync();
        _fake.Down = true;
        await RunAsync(TimeSpan.FromDays(3), () => Assert.Equal("pro", Plan.Plan));
        Assert.Equal(EntitlementState.Grace, Plan.State);
        Assert.Single(_audit, a => a.StartsWith("account.token False", StringComparison.Ordinal));
        Assert.Empty(_clientLog.Warnings);
        Assert.Empty(_log.Lines);
        _fake.Down = false;
        await WithinAsync(TimeSpan.FromMinutes(75), () => Plan.State == EntitlementState.Active);
    }

    [Fact]
    public async Task Ten_days_offline_are_free_after_eight_days_then_pro_again()
    {
        await StartProAsync();
        var issued = _tracker.IssuedAt!.Value;
        _fake.Down = true;
        await RunAsync(TimeSpan.FromDays(10), () =>
            Assert.Equal(_time.GetUtcNow() <= issued.AddDays(8) ? "pro" : "free", Plan.Plan));
        Assert.Equal(EntitlementState.Expired, Plan.State);
        _fake.Down = false;
        await WithinAsync(TimeSpan.FromMinutes(75), () => Plan is { State: EntitlementState.Active, Plan: "pro" });
    }

    [Fact]
    public async Task Refund_is_free_within_14_hours_without_grace_and_pro_can_return()
    {
        await StartProAsync();
        (_plan, _fake.EntitlementState) = ("free", "revoked");
        await WithinAsync(TimeSpan.FromHours(14), () => Plan.Plan == "free");
        Assert.Equal(EntitlementState.Revoked, Plan.State);
        var requests = _fake.TokenRequests;
        await RunAsync(TimeSpan.FromHours(9)); // no frequent checks after a revocation
        Assert.Equal(requests, _fake.TokenRequests);
        (_plan, _fake.EntitlementState) = ("pro", "active");
        await WithinAsync(TimeSpan.FromHours(14), () => Plan is { State: EntitlementState.Active, Plan: "pro" });
    }

    [Fact]
    public async Task Free_between_the_period_end_and_the_renewal_message_is_corrected_within_75_minutes()
    {
        await StartProAsync();
        _plan = "free";
        await WithinAsync(TimeSpan.FromHours(14), () => Plan.Plan == "free");
        Assert.Equal(EntitlementState.Active, Plan.State);
        _plan = "pro";
        await WithinAsync(TimeSpan.FromMinutes(75), () => Plan.Plan == "pro");
    }

    [Fact]
    public async Task Nothing_is_sent_without_a_sign_in_or_while_a_code_is_shown()
    {
        await RunAsync(TimeSpan.FromDays(2));
        Assert.Empty(_fake.Requests);

        SignIn(); // linked, no token yet: due as soon as the pause ends
        Assert.True((await _client.StartLoginAsync(CancellationToken.None)).Ok);
        await RunAsync(TimeSpan.FromMinutes(4));
        Assert.Equal(0, _fake.TokenRequests);
        await WithinAsync(TimeSpan.FromHours(1), () => _fake.TokenRequests == 1); // the abandoned code expired
    }

    [Fact]
    public async Task Failed_writes_of_both_files_do_not_stop_the_loop()
    {
        await StartProAsync();
        var old = _store.Load();
        var blocker = Directory.CreateDirectory(_store.FilePath + ".tmp"); // account.dat cannot be written
        _entitlementStore.Failure = MemoryEntitlementStore.Error(typeof(IOException));
        await WithinAsync(TimeSpan.FromHours(14), () => _fake.TokenRequests == 2);
        Assert.Contains("account.token False account.saveFailed", _audit);
        Assert.NotNull(_tracker.SaveError);
        Assert.Equal(old, _store.Load());
        Assert.Equal((EntitlementState.Active, "pro"), (Plan.State, Plan.Plan));

        blocker.Delete();
        _entitlementStore.Failure = null;
        await WithinAsync(TimeSpan.FromHours(14), () => _fake.TokenRequests == 3);
        Assert.Equal(_fake.CurrentRefresh, _store.Load());
        Assert.Equal("account.token True ", _audit[^1]);
        await StepAsync();
        Assert.Null(_tracker.SaveError);
        Assert.Equal((EntitlementState.Active, "pro"), (Plan.State, Plan.Plan));
    }

    [Fact]
    public async Task An_unexpected_exception_is_a_warning_and_counts_as_offline()
    {
        SignIn();
        _fake.TokenContent = _ => throw new NotSupportedException("C:\\secret");
        await RunAsync(TimeSpan.FromMinutes(12)); // start 1-3 min, then 1 and 5 min
        Assert.InRange(_fake.TokenRequests, 2, 3);
        Assert.Equal(_fake.TokenRequests, _log.Lines.Count);
        Assert.All(_log.Lines, l => Assert.StartsWith("Warning ", l, StringComparison.Ordinal));
        Assert.All(_log.Lines, l => Assert.DoesNotContain("secret", l, StringComparison.Ordinal));
        _fake.TokenContent = null;
        await WithinAsync(TimeSpan.FromMinutes(75), () => Plan.Plan == "pro");
    }

    [Fact]
    public async Task Stopping_waits_for_the_answer_and_sends_nothing_more()
    {
        SignIn();
        var old = _store.Load();
        _fake.HoldTokenAnswers = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        await _loop.StartAsync(CancellationToken.None);
        await AgentIntegrationTests.WaitUntil(() => _time.Timers == 1); // ExecuteAsync runs in the background
        _time.Advance(TimeSpan.FromMinutes(3));
        Assert.True(await _fake.TokenProcessed.WaitAsync(TimeSpan.FromSeconds(10)));

        var stop = _loop.StopAsync(CancellationToken.None);
        Assert.False(stop.IsCompleted);
        Assert.Equal(old, _store.Load());
        _fake.HoldTokenAnswers.SetResult();
        await stop.WaitAsync(TimeSpan.FromSeconds(10));
        Assert.Equal(0, _fake.AbandonedAnswers);
        Assert.NotEqual(old, _store.Load());
        Assert.Equal(_fake.CurrentRefresh, _store.Load());
        Assert.Equal("pro", Plan.Plan);

        _time.Advance(TimeSpan.FromDays(2));
        Assert.Equal(0, _time.Timers);
        Assert.Equal(RefreshOutcome.Offline, (await _client.RefreshAsync(CancellationToken.None)).Outcome); // nor for a phone
        Assert.Equal(1, _fake.TokenRequests);
    }

    [Fact]
    public async Task Without_an_account_server_the_loop_ends_at_once()
    {
        using var loop = new AccountRefreshLoop(() => null, _tracker, _time, new RefreshSchedule(_time.GetUtcNow()), _log);
        await loop.StartAsync(CancellationToken.None);
        await loop.ExecuteTask!.WaitAsync(TimeSpan.FromSeconds(10));
        await loop.StopAsync(CancellationToken.None);
        Assert.Equal(0, _time.Timers);
    }
}

/// <summary>REF-2 through the real agent: account.refresh with a slow server, a phone that leaves, a stop of the service.</summary>
public sealed class AccountRefreshAgentTests : IAsyncLifetime, IDisposable
{
    public void Dispose() // xUnit calls it after DisposeAsync
    {
        _fake.Dispose();
        _doc.Dispose();
    }

    private readonly System.Text.Json.JsonDocument _doc = EntitlementVerifierTests.Fixture();
    private AgentTestHost _host = null!;
    private FakeAccountServer _fake = null!;
    private RefreshTokenStore _store = null!;
    private string _signedInWith = null!;
    private bool _stopped;

    public async Task InitializeAsync()
    {
        _fake = new FakeAccountServer(_ =>
        {
            var iat = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            return EntitlementVerifierTests.Sign(_doc, EntitlementVerifierTests.Payload(_host.PcId, iat, iat + 86_400, iat + 86_400 + 604_800));
        });
        _host = await AgentTestHost.StartAsync(entitlementTrust: EntitlementVerifierTests.TestTrust(_doc),
            accountServer: AccountServerConfig.ForTests(new Uri("https://accounts.test/"), FakeAccountServer.AnonKey), accountHandler: _fake);
        _store = new RefreshTokenStore(_host.DataDirectory, new XorProtector());
        _signedInWith = _fake.SignIn(_host.Services.Identity.DeviceKey!.Spki);
        _store.Save(_signedInWith);
    }

    public async Task DisposeAsync()
    {
        _fake.HoldTokenAnswers?.TrySetResult();
        if (!_stopped)
        {
            await _host.DisposeAsync();
        }
        AgentTestHost.DeleteDirectory(_host.DataDirectory);
    }

    private void Hold() => _fake.HoldTokenAnswers = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

    private static ClientWebSocket Socket(NexusClient client) =>
        (ClientWebSocket)typeof(NexusClient).GetField("_socket", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance)!.GetValue(client)!;

    private static async Task IgnoreAsync(Task request)
    {
        try
        {
            await request.WaitAsync(TimeSpan.FromSeconds(15));
        }
        catch (Exception ex) when (ex is WebSocketException or OperationCanceledException or IOException or ObjectDisposedException)
        {
        }
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task Phone_that_leaves_does_not_lose_the_new_refresh_token(bool abort)
    {
        var (client, _, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        Hold();
        var request = client.RequestAsync("account.refresh");
        Assert.True(await _fake.TokenProcessed.WaitAsync(TimeSpan.FromSeconds(10)));
        if (abort)
        {
            Socket(client).Abort();
        }
        else
        {
            await Socket(client).CloseOutputAsync(WebSocketCloseStatus.NormalClosure, null, CancellationToken.None);
        }
        await Task.Delay(500); // real time: the agent notices the lost connection
        Assert.Equal(0, _fake.AbandonedAnswers);
        Assert.Equal(_signedInWith, _store.Load());
        _fake.HoldTokenAnswers!.SetResult();
        // The plan comes after the save. Reading account.dat while it is being saved would break the save (Load deletes the temp file).
        await AgentIntegrationTests.WaitUntil(() => _host.Services.Entitlements.Current.Plan == "pro");
        Assert.Equal(_fake.CurrentRefresh, _store.Load());
        Assert.Equal(1, _fake.TokenRequests);
        await IgnoreAsync(request);
    }

    [Fact]
    public async Task Stopping_the_service_does_not_lose_the_answer_to_a_phone_request()
    {
        var (client, _, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        Hold();
        var request = client.RequestAsync("account.refresh");
        Assert.True(await _fake.TokenProcessed.WaitAsync(TimeSpan.FromSeconds(10)));
        _stopped = true;
        var stop = _host.DisposeAsync().AsTask();
        await Task.Delay(500); // real time: everything that does not wait has stopped
        Assert.False(stop.IsCompleted);
        _fake.HoldTokenAnswers!.SetResult();
        await stop.WaitAsync(TimeSpan.FromSeconds(30));
        Assert.Equal(0, _fake.AbandonedAnswers);
        Assert.Equal(_fake.CurrentRefresh, _store.Load());
        Assert.NotEqual(_signedInWith, _store.Load());
        Assert.NotNull(new Nexus.Agent.Storage.EntitlementFileStore(_host.DataDirectory).Load()?.Token);
        await IgnoreAsync(request);
    }

    [Fact]
    public async Task Silent_server_does_not_hold_the_phone()
    {
        Assert.Equal(TimeSpan.FromSeconds(10), _host.Services.Dispatcher.AccountRefreshWait);
        _host.Services.Dispatcher.AccountRefreshWait = TimeSpan.FromMilliseconds(300);
        var (client, _, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        Hold();
        var answer = await client.RequestAsync("account.refresh").WaitAsync(TimeSpan.FromSeconds(8));
        Assert.True(answer.IsOk(), answer.ToJsonString());
        Assert.Equal(("free", "none"), (answer["payload"]!["plan"]!.GetValue<string>(), answer["payload"]!["entitlementState"]!.GetValue<string>()));
        Assert.True((await client.RequestAsync("pc.status")).IsOk()); // the same connection goes on
        var again = await client.RequestAsync("account.refresh");
        Assert.Equal(ErrorCodes.RateLimited, again.ErrorCode());
        Assert.InRange(again["error"]!["details"]!["retryAfter"]!.GetValue<int>(), 1, 60);

        _fake.HoldTokenAnswers!.SetResult();
        await AgentIntegrationTests.WaitUntil(() => _host.Services.Entitlements.Current.Plan == "pro");
        var hello = await client.RequestAsync("system.hello");
        Assert.Equal("pro", hello["payload"]!["plan"]!.GetValue<string>());
        Assert.Equal(_fake.CurrentRefresh, _store.Load());
        Assert.Equal(1, _fake.TokenRequests);
    }

    [Fact]
    public async Task Purchase_opens_pro_commands_without_a_new_sign_in()
    {
        var (client, _, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        var history = new JsonObject { ["range"] = "1h" };
        Assert.Equal(ErrorCodes.PlanRequired, (await client.RequestAsync("metrics.history", history.DeepClone().AsObject())).ErrorCode());
        var refreshed = await client.RequestAsync("account.refresh");
        Assert.Equal("pro", refreshed["payload"]!["plan"]!.GetValue<string>());
        var opened = await client.RequestAsync("metrics.history", history);
        Assert.True(opened.IsOk(), opened.ToJsonString());
    }
}
