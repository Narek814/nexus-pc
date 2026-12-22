using System.Net;
using System.Security.Cryptography;
using Nexus.Agent.Account;
using Nexus.Core.Entitlements;

namespace Nexus.Tests;

/// <summary>PRO-SYNC-1: the agent keeps its plan up to date by itself. Time moves minute by minute, one tick each.</summary>
public sealed class AccountRefreshLoopTests : IDisposable
{
    private const int Hour = 60;
    private readonly string _dir = Path.Combine(Path.GetTempPath(), "nexus-refresh-loop-" + Guid.NewGuid().ToString("N"));
    private readonly System.Text.Json.JsonDocument _doc = EntitlementVerifierTests.Fixture();
    // Whole seconds, so that both clocks agree exactly.
    private readonly FixedTimeProvider _time = new(DateTimeOffset.FromUnixTimeSeconds(DateTimeOffset.UtcNow.ToUnixTimeSeconds()));
    private readonly FakeEntitlementClock _clock;
    private readonly ECDsa _ecdsa = ECDsa.Create(ECCurve.NamedCurves.nistP256);
    private readonly Guid _pcId;
    private readonly EntitlementTracker _tracker;
    private readonly CapturingLogger _log = new();
    private readonly List<string> _audit = [];
    private readonly AccountClientTests.BusyProtector _protector = new();
    private readonly RefreshTokenStore _store;
    private readonly FakeAccountServer _fake;
    private AccountClient _client;
    private string _serverPlan = "pro";
    private double _random = 0.5;
    /// <summary>Minutes since the start of the test; moved by <see cref="Move"/> only, not by clock changes.</summary>
    private int _minute;

    public AccountRefreshLoopTests()
    {
        AgentTestHost.TrustTestAccount();
        Directory.CreateDirectory(_dir);
        _clock = new FakeEntitlementClock(_time.Now.ToUnixTimeSeconds());
        var key = new AccountClientTests.TestKey(_ecdsa);
        _pcId = Nexus.Core.Security.PcIdDerivation.FromSpki(key.Spki);
        _tracker = new EntitlementTracker(new EntitlementVerifier(EntitlementVerifierTests.TestTrust(_doc)), _pcId, new MemoryEntitlementStore(), _clock);
        _store = new RefreshTokenStore(_dir, _protector);
        _fake = new FakeAccountServer(Issue) { PendingPolls = 0 };
        // No retries inside one refresh: every pc-token request is one attempt of the loop.
        _client = NewClient();
    }

    private AccountClient NewClient() =>
        new(AccountServerConfig.ForTests(new Uri("https://accounts.test/"), FakeAccountServer.AnonKey), _fake, new AccountClientTests.TestKey(_ecdsa), _pcId, "PC",
            _tracker, _store, _time, _log, [], (action, ok, error) => _audit.Add($"{action} {ok} {error}"));

    /// <summary>The service restarts: only what is on disk is left.</summary>
    private AccountRefreshLoop Restart()
    {
        _client.Dispose();
        _client = NewClient();
        return NewLoop();
    }

    public void Dispose()
    {
        _client.Dispose();
        _ecdsa.Dispose();
        _doc.Dispose();
        Directory.Delete(_dir, recursive: true);
    }

    private string Issue(long n)
    {
        var iat = _clock.Wall;
        return EntitlementVerifierTests.Sign(_doc, _serverPlan == "pro"
            ? EntitlementVerifierTests.Payload(_pcId, iat, iat + 86_400, iat + 86_400 + 604_800)
            : EntitlementVerifierTests.Payload(_pcId, iat, iat + 86_400, iat + 86_400, plan: "free", features: ""));
    }

    private AccountRefreshLoop NewLoop(Func<AccountClient?>? client = null) =>
        new(client ?? (() => _client), _tracker, _time, _log, () => _random);

    private int TokenRequests => _fake.Requests.Count(r => r.Function == "pc-token");

    private async Task SignInAsync()
    {
        Assert.True((await _client.StartLoginAsync(CancellationToken.None)).Ok);
        Pass(5);
        Assert.Equal("ok", (await _client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>());
        Assert.Equal(_fake.CurrentRefresh, _store.Load());
    }

    /// <summary>Real time passes (no ticks: the loop does not run or does not exist yet).</summary>
    private void Pass(long seconds)
    {
        _time.Now = _time.Now.AddSeconds(seconds);
        _clock.Pass(seconds);
    }

    /// <summary>Someone sets the PC clock; no real time passes.</summary>
    private void SetClock(TimeSpan shift)
    {
        _time.Now += shift;
        _clock.Wall += (long)shift.TotalSeconds;
    }

    /// <summary>The service works for this many minutes; returns the minutes at which it asked the server.</summary>
    private async Task<List<int>> Move(AccountRefreshLoop loop, int minutes)
    {
        var asked = new List<int>();
        for (var i = 0; i < minutes; i++)
        {
            _minute++;
            Pass(60);
            var before = TokenRequests;
            await loop.TickAsync(CancellationToken.None);
            Assert.InRange(TokenRequests - before, 0, 1);
            if (TokenRequests > before)
            {
                asked.Add(_minute);
            }
        }
        return asked;
    }

    private static List<int> Gaps(int start, List<int> asked) => [.. asked.Select((m, i) => m - (i == 0 ? start : asked[i - 1]))];

    [Theory]
    [InlineData(0.0)]
    [InlineData(0.5)]
    [InlineData(0.999)]
    public async Task Fresh_token_is_renewed_once_after_11_hours_and_then_every_11_to_12(double random)
    {
        _random = random;
        await SignInAsync();
        var loop = NewLoop();
        Assert.Empty(await Move(loop, (11 * Hour) - 1));
        Assert.Equal([11 * Hour], await Move(loop, 1));
        Assert.Equal(_fake.CurrentRefresh, _store.Load());
        var gaps = Gaps(11 * Hour, await Move(loop, 5 * 24 * Hour));
        Assert.InRange(gaps.Count, 10, 11);
        Assert.All(gaps, g => Assert.InRange(g, 11 * Hour, 12 * Hour));
        Assert.Equal("pro", _tracker.Current.Plan);
        Assert.Equal(EntitlementState.Active, _tracker.Current.State);
        Assert.Equal(_fake.CurrentRefresh, _store.Load());
        AccountClientTests.AssertNoSecrets(_fake, _log, _audit);
    }

    [Fact]
    public async Task Purchase_reaches_the_pc_without_a_phone_or_a_new_sign_in()
    {
        _serverPlan = "free";
        await SignInAsync();
        var loop = NewLoop();
        Assert.Equal("free", _tracker.Current.Plan);
        Assert.Single(await Move(loop, 12 * Hour)); // Free is refreshed like Pro
        Assert.Equal("free", _tracker.Current.Plan);
        _serverPlan = "pro"; // bought in the app
        Assert.Single(await Move(loop, 12 * Hour));
        Assert.Equal("pro", _tracker.Current.Plan);
        Assert.True(_tracker.Current.Has(PlanPolicy.RgbSync));
    }

    [Fact]
    public async Task Refund_removes_pro_keeps_the_sign_in_and_a_new_purchase_returns_it()
    {
        await SignInAsync();
        var loop = NewLoop();
        _fake.EntitlementState = "revoked";
        Assert.Equal([11 * Hour], await Move(loop, 11 * Hour));
        Assert.Equal(EntitlementState.Revoked, _tracker.Current.State);
        Assert.Equal("free", _tracker.Current.Plan);
        Assert.Equal(_fake.CurrentRefresh, _store.Load());
        _fake.EntitlementState = "active";
        var again = Assert.Single(await Move(loop, 12 * Hour)); // not active, yet the pause holds
        Assert.InRange(again, 22 * Hour, 23 * Hour);
        Assert.Equal("pro", _tracker.Current.Plan);
    }

    [Theory]
    [InlineData(11 * Hour, EntitlementState.Active, 0.0)]
    [InlineData(20 * Hour, EntitlementState.Active, 0.5)]
    [InlineData(30 * Hour, EntitlementState.Grace, 0.999)]
    [InlineData(10 * 24 * Hour, EntitlementState.Expired, 0.5)]
    public async Task Old_token_at_service_start_is_renewed_within_1_to_5_minutes(int ageMinutes, EntitlementState state, double random)
    {
        await SignInAsync();
        Pass(ageMinutes * 60L);
        Assert.Equal(state, _tracker.Current.State);
        _random = random;
        var asked = Assert.Single(await Move(NewLoop(), 2 * Hour));
        Assert.Equal((int)Math.Ceiling(1 + (4 * random)), asked);
        Assert.Equal("pro", _tracker.Current.Plan);
        Assert.Equal(EntitlementState.Active, _tracker.Current.State);
    }

    [Theory]
    [InlineData(0.0)]
    [InlineData(0.5)]
    [InlineData(0.999)]
    public async Task Fresh_token_at_service_start_is_renewed_once_and_then_as_usual(double random)
    {
        await SignInAsync();
        Pass(3600);
        _random = random;
        var loop = Restart();
        var first = Assert.Single(await Move(loop, 10 * Hour));
        Assert.Equal((int)Math.Ceiling(1 + (4 * random)), first);
        Assert.InRange(Assert.Single(await Move(loop, 3 * Hour)) - first, 11 * Hour, 12 * Hour);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Refresh_after_a_start_is_not_needed_after_the_phone_or_a_new_sign_in(bool signIn)
    {
        await SignInAsync();
        var loop = Restart();
        Assert.Empty(await Move(loop, 1));
        if (signIn)
        {
            await SignInAsync();
        }
        else
        {
            Assert.Equal(RefreshOutcome.Updated, (await _client.RefreshAsync(CancellationToken.None)).Outcome);
        }
        Assert.Empty(await Move(loop, 10 * Hour));
    }

    [Fact]
    public async Task Refresh_after_a_start_without_a_connection_is_repeated_as_usual()
    {
        await SignInAsync();
        var loop = Restart();
        _fake.NoNetwork = true;
        Assert.Equal([3, 8, 23, 83, 143], await Move(loop, 150)); // 5, 15, 60, 60 minutes, though the token is fresh
        _fake.NoNetwork = false;
        Assert.Equal([203], await Move(loop, 10 * Hour));
    }

    [Fact]
    public async Task Rate_limit_after_a_start_is_repeated_soon_but_only_for_15_minutes()
    {
        await SignInAsync();
        var loop = Restart();
        _fake.TokenError = "rate.limited";
        _fake.TokenRetryAfter = 3600;
        // Another 5 minutes after 13 would end later than 15 minutes after the start: the server's hour + 5 minutes.
        Assert.Equal([3, 8, 13, 13 + 65], await Move(loop, 100));
        _fake.TokenError = null;
        Assert.Equal([13 + 130], await Move(loop, 2 * Hour));
    }

    [Theory]
    [InlineData("bad.request")]
    [InlineData("revoked")]
    [InlineData("reuse.detected")]
    public async Task Any_answer_ends_the_refresh_after_a_start(string error)
    {
        await SignInAsync();
        var loop = Restart();
        _fake.TokenError = error;
        Assert.Equal([3], await Move(loop, 11 * Hour));
    }

    [Fact]
    public async Task Answer_lost_before_a_restart_is_repeated_and_the_sign_in_stays()
    {
        await SignInAsync();
        var old = _store.Load()!;
        _fake.LoseTokenAnswers = 1;
        Assert.Equal(RefreshOutcome.Offline, (await _client.RefreshAsync(CancellationToken.None)).Outcome); // the phone, with a fresh token
        var loop = Restart();
        Assert.Equal([3], await Move(loop, Hour));
        Assert.Equal(_fake.Rotations[old], _store.Load());
        Assert.True(_client.SignedIn);
        Assert.Equal("pro", _tracker.Current.Plan);
        AccountClientTests.AssertNoSecrets(_fake, _log, _audit);
    }

    [Fact]
    public async Task Erased_file_is_deleted_by_the_first_tick_after_it_is_free()
    {
        await SignInAsync();
        var loop = NewLoop();
        Assert.Single(await Move(loop, 11 * Hour)); // a long pause
        using (new AccountClientTests.BusyFile(_store.FilePath))
        {
            await _client.UnlinkAsync(CancellationToken.None);
            Assert.Empty(await Move(loop, 5));
        }
        Assert.True(File.Exists(_store.FilePath));
        Assert.Empty(await Move(loop, 1));
        Assert.False(File.Exists(_store.FilePath));
        Assert.Empty(await Move(loop, 24 * Hour));
    }

    [Theory]
    [InlineData(0.0)]
    [InlineData(0.5)]
    [InlineData(0.999)]
    public async Task No_connection_is_repeated_after_5_15_60_60_minutes(double random)
    {
        await SignInAsync();
        var loop = NewLoop();
        _random = random;
        _fake.NoNetwork = true;
        var asked = await Move(loop, 15 * Hour);
        Assert.Equal(11 * Hour, asked[0]);
        AssertBackoff(asked);
        Assert.Equal("pro", _tracker.Current.Plan);

        _fake.NoNetwork = false;
        var restored = Assert.Single(await Move(loop, 2 * Hour));
        Assert.Equal(EntitlementState.Active, _tracker.Current.State);
        Assert.Equal(_fake.CurrentRefresh, _store.Load());

        _fake.NoNetwork = true; // the count starts over
        asked = await Move(loop, 15 * Hour);
        Assert.InRange(asked[0] - restored, 11 * Hour, 12 * Hour);
        AssertBackoff(asked);

        static void AssertBackoff(List<int> asked)
        {
            int[] nominal = [5, 15, 60, 60];
            var gaps = Gaps(0, asked).Skip(1).Take(4).ToList();
            Assert.Equal(4, gaps.Count);
            for (var i = 0; i < 4; i++)
            {
                Assert.InRange(gaps[i], nominal[i] * 0.8, (nominal[i] * 1.2) + 1); // + the 1-minute tick
            }
        }
    }

    [Fact]
    public async Task Refresh_by_the_phone_also_resets_the_failure_count()
    {
        await SignInAsync();
        var loop = NewLoop();
        _fake.NoNetwork = true;
        Assert.True((await Move(loop, 14 * Hour)).Count >= 4);
        _fake.NoNetwork = false;
        Assert.Equal(RefreshOutcome.Updated, (await _client.RefreshAsync(CancellationToken.None)).Outcome);
        _fake.NoNetwork = true;
        var asked = await Move(loop, (11 * Hour) + 10);
        Assert.Equal([14 * Hour + (11 * Hour), 14 * Hour + (11 * Hour) + 5], asked);
    }

    [Theory]
    [InlineData(3600, 60)]
    [InlineData(30, 5)] // never sooner than 5 minutes
    [InlineData(86_400, 24 * Hour)]
    public async Task Rate_limited_waits_as_long_as_the_server_asked(int retryAfter, int minutes)
    {
        _random = 0;
        await SignInAsync();
        var loop = NewLoop();
        _fake.TokenError = "rate.limited";
        _fake.TokenRetryAfter = retryAfter;
        Assert.Equal([11 * Hour], await Move(loop, 11 * Hour));
        Assert.Empty(await Move(loop, minutes - 1));
        _fake.TokenError = null;
        Assert.Equal([(11 * Hour) + minutes], await Move(loop, 1));
        Assert.Equal("pro", _tracker.Current.Plan);
    }

    [Fact]
    public async Task Reuse_detected_signs_out_and_sends_nothing_until_a_new_sign_in()
    {
        await SignInAsync();
        var loop = NewLoop();
        _fake.TokenError = "reuse.detected";
        Assert.Equal([11 * Hour], await Move(loop, 11 * Hour));
        Assert.Null(_store.Load());
        Assert.Equal((EntitlementState.Active, "pro"), (_tracker.Current.State, _tracker.Current.Plan)); // the plan runs its term
        Assert.Empty(await Move(loop, 3 * 24 * Hour));
        Assert.Equal((EntitlementState.Grace, "pro"), (_tracker.Current.State, _tracker.Current.Plan));
        Assert.Empty(await Move(loop, 5 * 24 * Hour));
        Assert.Equal((EntitlementState.Expired, "free"), (_tracker.Current.State, _tracker.Current.Plan));

        _fake.TokenError = null;
        await SignInAsync();
        Assert.Equal("pro", _tracker.Current.Plan);
        var start = _minute;
        Assert.Equal([start + (11 * Hour)], await Move(loop, 12 * Hour));
        Assert.Equal(_fake.CurrentRefresh, _store.Load());
        AccountClientTests.AssertNoSecrets(_fake, _log, _audit);
    }

    [Fact]
    public async Task Bad_request_erases_nothing_and_is_repeated_after_11_to_12_hours()
    {
        await SignInAsync();
        var refresh = _store.Load();
        var loop = NewLoop();
        _fake.TokenError = "bad.request";
        _fake.TokenStatus = HttpStatusCode.BadRequest;
        Assert.Equal([11 * Hour], await Move(loop, 11 * Hour));
        Assert.Equal(refresh, _store.Load());
        Assert.Equal("pro", _tracker.Current.Plan);
        Assert.InRange(Assert.Single(await Move(loop, 12 * Hour)), 22 * Hour, 23 * Hour);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Without_a_client_or_a_sign_in_nothing_is_sent(bool withClient)
    {
        Assert.False(_client.Answered); // as after a service start
        var loop = NewLoop(() => withClient ? _client : null);
        await Move(loop, 3 * 24 * Hour);
        Assert.Empty(_fake.Requests);
        Assert.DoesNotContain(_log.Lines, l => l.Contains("failed", StringComparison.OrdinalIgnoreCase));
    }

    [Fact]
    public async Task Exception_in_the_exchange_keeps_the_loop_alive()
    {
        await SignInAsync();
        var loop = NewLoop();
        _fake.BeforeTokenAnswer = () => throw new InvalidOperationException("detail " + _fake.CurrentRefresh);
        Assert.Equal([11 * Hour], await Move(loop, 11 * Hour)); // Move would fail if TickAsync threw
        Assert.Contains(_log.Lines, l => l.Contains("Scheduled account refresh failed (InvalidOperationException)", StringComparison.Ordinal));
        _fake.BeforeTokenAnswer = null;
        Assert.Equal([(11 * Hour) + 5], await Move(loop, Hour));
        Assert.Equal(_fake.CurrentRefresh, _store.Load());
        Assert.Equal("pro", _tracker.Current.Plan);
        AccountClientTests.AssertNoSecrets(_fake, _log, _audit);
    }

    [Fact]
    public async Task Service_stop_during_the_exchange_is_not_an_error()
    {
        await SignInAsync();
        var loop = NewLoop();
        await Move(loop, (11 * Hour) - 1);
        var rotated = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        _fake.BeforeTokenAnswer = () =>
        {
            rotated.TrySetResult();
            return release.Task;
        };
        Pass(60);
        using var stopping = new CancellationTokenSource();
        var tick = loop.TickAsync(stopping.Token);
        await rotated.Task.WaitAsync(TimeSpan.FromSeconds(20));
        await stopping.CancelAsync();
        await tick.WaitAsync(TimeSpan.FromSeconds(20));
        release.SetResult();
        _client.Dispose(); // as ApplicationStopped does: waits until the new token is saved
        Assert.Equal(_fake.CurrentRefresh, _store.Load());
        Assert.DoesNotContain(_log.Lines, l => l.Contains("failed", StringComparison.OrdinalIgnoreCase));
    }

    [Fact]
    public async Task Clock_set_back_neither_stops_the_loop_nor_floods_the_server()
    {
        await SignInAsync();
        var loop = NewLoop();
        Assert.Single(await Move(loop, 12 * Hour));
        SetClock(TimeSpan.FromDays(-3));
        _fake.TokenError = "request.stale"; // the server knows the real time
        var asked = await Move(loop, 48 * Hour);
        Assert.InRange(asked.Count, 1, 40);
        Assert.True(Gaps(0, asked).Skip(4).All(g => g >= 48), string.Join(' ', asked));
        SetClock(TimeSpan.FromDays(3)); // time sync works again
        _fake.TokenError = null;
        Assert.Single(await Move(loop, 73));
        Assert.Equal("pro", _tracker.Current.Plan);
        Assert.Equal(EntitlementState.Active, _tracker.Current.State);
    }

    [Fact]
    public async Task Clock_set_forward_and_corrected_does_not_leave_a_pause_in_the_future()
    {
        await SignInAsync();
        var loop = NewLoop();
        Assert.Empty(await Move(loop, Hour));
        SetClock(TimeSpan.FromDays(400));
        _fake.TokenError = "request.stale";
        var asked = await Move(loop, 10 * Hour);
        Assert.InRange(asked.Count, 8, 14); // 5, 15, 60, 60… minutes
        SetClock(TimeSpan.FromDays(-400));
        _fake.TokenError = null;
        Assert.Single(await Move(loop, 1)); // the pause taken at the wrong time does not hold
        Assert.Equal("pro", _tracker.Current.Plan);
        Assert.Equal(EntitlementState.Active, _tracker.Current.State);
        Assert.Empty(await Move(loop, (11 * Hour) - 1));
    }

    [Fact]
    public async Task Sleeping_pc_is_refreshed_soon_after_it_wakes_up()
    {
        await SignInAsync();
        var loop = NewLoop();
        Assert.Single(await Move(loop, 12 * Hour));
        Pass(3 * 86_400); // asleep: no ticks
        Assert.Single(await Move(loop, 1));
        Assert.Equal(EntitlementState.Active, _tracker.Current.State);
    }

    [Fact]
    public async Task Refresh_by_the_phone_moves_the_scheduled_one_by_11_hours()
    {
        await SignInAsync();
        var loop = NewLoop();
        Assert.Empty(await Move(loop, 5 * Hour));
        Assert.Equal(RefreshOutcome.Updated, (await _client.RefreshAsync(CancellationToken.None)).Outcome); // what account.refresh calls
        Assert.Equal([16 * Hour], await Move(loop, 12 * Hour));
    }

    // ---- PRO-SYNC-3B: an answer was lost ----

    [Fact]
    public async Task Lost_answer_is_repeated_every_5_minutes_within_the_window_then_as_usual()
    {
        await SignInAsync();
        var loop = NewLoop();
        _fake.LoseTokenAnswers = int.MaxValue;
        const int T = 11 * Hour;
        Assert.Equal([T, T + 5, T + 10, T + 15, T + 20, T + 35, T + 95, T + 155], await Move(loop, T + 160));
        Assert.Equal("pro", _tracker.Current.Plan);
    }

    [Theory]
    [InlineData(0.0)]
    [InlineData(0.5)]
    [InlineData(0.999)]
    public async Task Answer_lost_for_the_phone_is_repeated_in_4_to_7_minutes_with_a_fresh_plan(double random)
    {
        _random = random;
        await SignInAsync();
        var loop = NewLoop();
        Assert.Equal([11 * Hour], await Move(loop, 13 * Hour)); // the loop is in its 11-12 h pause
        _fake.LoseTokenAnswers = 1;
        Assert.Equal(RefreshOutcome.Offline, (await _client.RefreshAsync(CancellationToken.None)).Outcome);
        var repeat = Assert.Single(await Move(loop, Hour));
        Assert.InRange(repeat - (13 * Hour), 4, 7);
        Assert.Equal(_fake.CurrentRefresh, _store.Load());
        Assert.InRange(Assert.Single(await Move(loop, (12 * Hour) - 50)) - repeat, 11 * Hour, 12 * Hour);
        AccountClientTests.AssertNoSecrets(_fake, _log, _audit);
    }

    [Fact]
    public async Task Rate_limit_does_not_postpone_a_repeat_beyond_the_window()
    {
        _random = 0.5;
        await SignInAsync();
        var loop = NewLoop();
        const int T = 11 * Hour;
        _fake.LoseTokenAnswers = 1;
        Assert.Equal([T], await Move(loop, T));
        _fake.TokenError = "rate.limited";
        _fake.TokenRetryAfter = 3600;
        // Repeats at +5 and +10; the request at +15 is after the window, so the server's hour (+ 5 min spread) holds.
        Assert.Equal([T + 5, T + 10, T + 15, T + 15 + 65], await Move(loop, 90));
    }

    [Theory]
    [InlineData("bad.request")]
    [InlineData("rate.limited")]
    public async Task Refusal_that_says_nothing_about_the_token_does_not_cancel_the_repeat(string error)
    {
        await SignInAsync();
        var loop = NewLoop();
        _fake.LoseTokenAnswers = 1;
        await Move(loop, 11 * Hour);
        _fake.TokenError = error;
        Assert.Single(await Move(loop, 5));
        _fake.TokenError = null;
        Assert.Equal([(11 * Hour) + 10], await Move(loop, Hour));
        Assert.Equal(_fake.CurrentRefresh, _store.Load());
    }

    [Fact]
    public async Task Old_server_answers_the_repeat_with_reuse_detected_and_pro_stays()
    {
        await SignInAsync();
        var loop = NewLoop();
        _fake.LoseTokenAnswers = 1;
        await Move(loop, 11 * Hour);
        _fake.TokenError = "reuse.detected"; // its window is 60 s
        Assert.Equal([(11 * Hour) + 5], await Move(loop, 24 * Hour));
        Assert.Null(_store.Load());
        Assert.Equal("pro", _tracker.Current.Plan);
    }

    [Fact]
    public async Task Clock_set_back_with_a_repeat_due_neither_stops_the_loop_nor_floods_the_server()
    {
        await SignInAsync();
        var loop = NewLoop();
        _fake.LoseTokenAnswers = int.MaxValue;
        await Move(loop, 11 * Hour);
        SetClock(TimeSpan.FromMinutes(-10));
        var asked = await Move(loop, 2 * Hour);
        Assert.InRange(asked.Count, 2, 8);
        Assert.All(Gaps(asked[0], asked).Skip(1), g => Assert.True(g >= 4, string.Join(' ', asked)));
        _fake.LoseTokenAnswers = 0;
        Assert.Single(await Move(loop, 73));
        Assert.Equal(_fake.CurrentRefresh, _store.Load());
    }

    [Fact]
    public async Task Refresh_token_that_could_not_be_written_is_written_by_the_next_tick_without_a_request()
    {
        await SignInAsync();
        var loop = NewLoop();
        _protector.Failures = 2; // the exchange (no pauses in this client) and the first tick after it
        Assert.Equal([11 * Hour], await Move(loop, 11 * Hour));
        Assert.Equal("pro", _tracker.Current.Plan);
        Assert.NotEqual(_fake.CurrentRefresh, _store.Load());
        Assert.Empty(await Move(loop, 1));
        Assert.NotEqual(_fake.CurrentRefresh, _store.Load());
        Assert.Empty(await Move(loop, 1));
        Assert.Equal(_fake.CurrentRefresh, _store.Load());
    }

    [Fact]
    public async Task Phone_gets_ok_and_pro_after_reuse_detected()
    {
        var pcId = Guid.Empty;
        var fake = new FakeAccountServer(n => EntitlementVerifierTests.Sign(_doc,
            EntitlementVerifierTests.Payload(pcId, _clock.Wall, _clock.Wall + 86_400, _clock.Wall + 86_400 + 604_800)));
        await using var host = await StartAgentAsync(fake, time: null);
        try
        {
            pcId = host.PcId;
            var (client, _, key) = await host.PairedClientAsync();
            await using var _ = client;
            using var __ = key;
            Assert.Equal(RefreshOutcome.Updated, (await host.Services.Account!.RefreshAsync(CancellationToken.None)).Outcome);
            fake.TokenError = "reuse.detected";
            var refreshed = await client.RequestAsync("account.refresh");
            Assert.True(refreshed.IsOk(), refreshed.ToJsonString());
            Assert.Equal("pro", refreshed["payload"]!["plan"]!.GetValue<string>());
            Assert.False(host.Services.Account.SignedIn);
        }
        finally
        {
            AgentTestHost.DeleteDirectory(host.DataDirectory);
        }
    }

    // ---- through the real agent ----

    [Fact]
    public async Task Agent_runs_the_loop_with_its_own_account_client()
    {
        var pcId = Guid.Empty;
        var fake = new FakeAccountServer(n => EntitlementVerifierTests.Sign(_doc,
            EntitlementVerifierTests.Payload(pcId, _clock.Wall, _clock.Wall + 86_400, _clock.Wall + 86_400 + 604_800)));
        await using var host = await StartAgentAsync(fake, _time);
        try
        {
            pcId = host.PcId;
            var loop = Assert.Single(host.HostedServices.OfType<AccountRefreshLoop>());
            Assert.Equal("free", host.Services.Entitlements.Current.Plan);
            await loop.TickAsync(CancellationToken.None);
            Assert.Empty(fake.Requests); // not right at the start
            Pass(6 * 60);
            await loop.TickAsync(CancellationToken.None);
            Assert.Equal("pc-token", Assert.Single(fake.Requests).Function);
            Assert.Equal("pro", host.Services.Entitlements.Current.Plan);
        }
        finally
        {
            AgentTestHost.DeleteDirectory(host.DataDirectory);
        }
    }

    [Fact]
    public async Task Scheduled_refresh_does_not_rate_limit_the_phone()
    {
        var pcId = Guid.Empty;
        var fake = new FakeAccountServer(n => EntitlementVerifierTests.Sign(_doc,
            EntitlementVerifierTests.Payload(pcId, _clock.Wall + n, _clock.Wall + n + 86_400, _clock.Wall + n + 86_400 + 604_800)));
        await using var host = await StartAgentAsync(fake, time: null);
        try
        {
            pcId = host.PcId;
            var (client, _, key) = await host.PairedClientAsync();
            await using var _ = client;
            using var __ = key;
            Assert.Equal(RefreshOutcome.Updated, (await host.Services.Account!.RefreshAsync(CancellationToken.None)).Outcome); // what the loop calls
            var refreshed = await client.RequestAsync("account.refresh");
            Assert.True(refreshed.IsOk(), refreshed.ToJsonString());
            Assert.Equal("pro", refreshed["payload"]!["plan"]!.GetValue<string>());
            Assert.Equal(2, fake.Requests.Count(r => r.Function == "pc-token"));
        }
        finally
        {
            AgentTestHost.DeleteDirectory(host.DataDirectory);
        }
    }

    /// <summary>An agent whose PC is already signed in (the refresh token is on disk, the entitlement is not).</summary>
    private async Task<AgentTestHost> StartAgentAsync(FakeAccountServer fake, TimeProvider? time)
    {
        var host = await AgentTestHost.StartAsync(entitlementTrust: EntitlementVerifierTests.TestTrust(_doc), entitlementClock: _clock,
            accountServer: AccountServerConfig.ForTests(new Uri("https://accounts.test/"), FakeAccountServer.AnonKey), accountHandler: fake, time: time);
        new RefreshTokenStore(host.DataDirectory, new XorProtector()).Save(fake.SignedInAs(host.Services.Identity.DeviceKey!.Spki));
        return host;
    }
}
