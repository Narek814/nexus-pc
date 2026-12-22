using System.Collections.Concurrent;
using System.Globalization;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Nexus.Agent.Server;
using Nexus.Agent.Storage;
using Nexus.Core.Pairing;
using Nexus.Core.Protocol;
using Nexus.Core.Security;
using Nexus.DevClient;

namespace Nexus.Tests;

internal static class AuditCount
{
    public static List<JsonNode> Read(string path) => File.Exists(path)
        ? [.. File.ReadAllLines(path).Where(l => l.Length > 0).Select(l => JsonNode.Parse(l)!)]
        : [];

    /// <summary>Events in the log: a summary stands for "repeated" of them, any other result line for one.</summary>
    public static long Of(IEnumerable<JsonNode> lines, string? type = null, string? error = null) => lines
        .Where(l => l["phase"] is null && (type is null || l["type"]!.GetValue<string>() == type) && (error is null || l["error"]?.GetValue<string>() == error))
        .Sum(l => l["repeated"]?.GetValue<long>() ?? 1);

    /// <summary>A large log without its text in memory.</summary>
    public static void Fill(string path, long bytes)
    {
        using var file = new FileStream(path, FileMode.Create);
        file.SetLength(bytes);
        file.Position = bytes - 1;
        file.WriteByte((byte)'\n');
    }
}

/// <summary>AUDIT-ROT-1: nobody can push records of actions out of audit.log.</summary>
public sealed class AuditRotationTests : IDisposable
{
    private readonly string _dir = Directory.CreateTempSubdirectory("nexus-auditrot-").FullName;
    private readonly FixedTimeProvider _time = new(new DateTimeOffset(2026, 12, 22, 10, 0, 0, TimeSpan.Zero));
    private readonly FaultyAuditFiles _files = new();

    public void Dispose() => Directory.Delete(_dir, recursive: true);

    private string LogPath => Path.Combine(_dir, "audit.log");

    private string RequestsPath => Path.Combine(_dir, "audit.requests.log");

    private AuditLog New() => new(_dir, _time, _files);

    private List<JsonNode> Lines() => AuditCount.Read(LogPath);

    private List<JsonNode> Requests() => AuditCount.Read(RequestsPath);

    [Theory]
    [InlineData(null, "power.shutdown", false, ErrorCodes.AuthRequired)]
    [InlineData("phone", "pc.status", true, null)]
    public void A_flood_of_requests_does_not_touch_the_actions(string? device, string type, bool ok, string? error)
    {
        const int Flood = 100_000; // more than 10 MB of single lines
        var log = New();
        Assert.True(log.TryBegin("d", "power.sleep", Guid.NewGuid(), "1.2.3.4"));
        Assert.True(log.Record("d", "power.sleep", true, null, "1.2.3.4"));
        var before = File.ReadAllBytes(LogPath);
        for (var i = 0; i < Flood; i++)
        {
            log.RecordRequest(device, type, ok, error, "192.168.1." + (i % 200));
            _time.Now += TimeSpan.FromMilliseconds(10);
        }
        log.Flush(all: true);
        Assert.Equal(before, File.ReadAllBytes(LogPath));
        Assert.False(File.Exists(LogPath + ".1"));
        Assert.Equal(Flood, AuditCount.Of(Requests()));
        Assert.True(new FileInfo(RequestsPath).Length < 100_000);
    }

    [Fact]
    public void A_summary_repeats_the_first_line_without_its_id()
    {
        var log = New();
        log.RecordGrouped("d", "input.move", true, null, "1.2.3.4", Guid.Parse("6f3c3f0e-3d0e-4c4e-9a43-6f0f2b1c9d11"));
        log.RecordGrouped("d", "input.key", true, null, "1.2.3.4"); // once: no summary
        _time.Now += TimeSpan.FromSeconds(1);
        log.RecordGrouped("d", "input.move", true, null, "1.2.3.4", Guid.NewGuid());
        _time.Now += TimeSpan.FromSeconds(1);
        log.RecordGrouped("d", "input.move", true, null, "1.2.3.4", Guid.NewGuid());
        _time.Now += TimeSpan.FromSeconds(1);
        log.Flush(all: true);
        log.Flush(all: true);
        Assert.Equal(
        [
            """{"ts":"2026-12-22T10:00:00+00:00","device":"d","type":"input.move","ok":true,"error":null,"remote":"1.2.3.4","id":"6f3c3f0e-3d0e-4c4e-9a43-6f0f2b1c9d11"}""",
            """{"ts":"2026-12-22T10:00:00+00:00","device":"d","type":"input.key","ok":true,"error":null,"remote":"1.2.3.4"}""",
            """{"ts":"2026-12-22T10:00:03+00:00","device":"d","type":"input.move","ok":true,"error":null,"remote":"1.2.3.4","repeated":2,"from":"2026-12-22T10:00:01+00:00","to":"2026-12-22T10:00:02+00:00"}""",
        ], File.ReadAllLines(LogPath));
    }

    [Fact]
    public void Ten_minutes_from_the_first_event_or_a_clock_set_back_end_a_window()
    {
        var log = New();
        void Twice()
        {
            log.RecordRequest("d", "pc.status", true, null, null);
            log.RecordRequest("d", "pc.status", true, null, null);
        }
        Twice();
        _time.Now += AuditGroups.Window - TimeSpan.FromSeconds(1);
        log.Flush(all: false);
        Assert.Single(Requests());
        _time.Now += TimeSpan.FromSeconds(1);
        log.Flush(all: false);
        Assert.Equal(2, Requests().Count);

        // The next event ends an old window too, without waiting for the loop.
        Twice();
        _time.Now += AuditGroups.Window;
        log.RecordRequest("d", "pc.status", true, null, null);
        Assert.Equal(5, Requests().Count);
        log.RecordRequest("d", "pc.status", true, null, null);
        _time.Now -= TimeSpan.FromHours(1);
        log.Flush(all: false);
        Assert.Equal(6, Requests().Count);
        Assert.Equal(6, AuditCount.Of(Requests()));

        // The same for actions.
        log.RecordGrouped("d", "input.move", true, null, null);
        log.RecordGrouped("d", "input.move", true, null, null);
        _time.Now -= TimeSpan.FromSeconds(1);
        log.RecordGrouped("d", "input.move", true, null, null);
        Assert.Equal([null, 1, null], Lines().Select(l => l["repeated"]?.GetValue<int>()));
    }

    [Fact]
    public void Too_many_keys_are_counted_together()
    {
        const int Keys = 5000;
        var log = New();
        for (var i = 0; i < Keys; i++)
        {
            log.RecordRequest(null, "system.hello", true, null, "10.0." + (i / 200) + "." + (i % 200));
            log.RecordRequest("d" + i, "pc.status", false, ErrorCodes.PermissionDenied, null);
            log.RecordGrouped("d" + i, "input.move", true, null, null);
            log.RecordGrouped("d", "input.key", false, "e" + i, null); // even if error codes were endless
            log.RecordAutomationTriggered("d", "rule" + i, "time");
        }
        Assert.InRange(log.GroupCount, 1, AuditLog.ActionKeys + AuditLog.AutomationKeys + AuditLog.AnonymousKeys + AuditLog.DeviceRequestKeys + (4 * AuditGroups.MaxOverflow));
        log.Flush(all: true);
        Assert.Equal(0, log.GroupCount);

        Assert.Equal(2 * Keys, AuditCount.Of(Requests()));
        Assert.Equal(3 * Keys, AuditCount.Of(Lines()));
        Assert.Equal(AuditLog.AnonymousKeys, AuditCount.Of(Requests(), "system.hello"));
        var hello = Assert.Single(Requests(), l => l["type"]!.GetValue<string>() == "*" && l["ok"]!.GetValue<bool>());
        Assert.Equal(Keys - AuditLog.AnonymousKeys, hello["repeated"]!.GetValue<int>());
        Assert.Null(hello["remote"]);
        Assert.Null(hello["device"]);
        // "*" keeps the device while it has places; the rest is one line without it.
        var refused = Requests().Where(l => l["type"]!.GetValue<string>() == "*" && !l["ok"]!.GetValue<bool>()).ToList();
        Assert.Equal(Keys - AuditLog.DeviceRequestKeys, AuditCount.Of(refused));
        var rest = Assert.Single(refused, l => l["device"] is null);
        Assert.Equal("*", rest["error"]!.GetValue<string>());
        Assert.All(refused.Where(l => l != rest), l => Assert.Equal(ErrorCodes.PermissionDenied, l["error"]!.GetValue<string>()));
    }

    [Fact]
    public void A_device_that_fills_the_keys_does_not_hide_another_one()
    {
        var log = New();
        for (var i = 0; i < 5000; i++)
        {
            log.RecordGrouped("A", "type" + i, true, null, null);
            log.RecordGrouped("A", "auth.prove", true, null, "10.0." + (i / 200) + "." + (i % 200));
        }
        log.RecordGrouped("B", "auth.prove", true, null, "9.9.9.9");
        log.RecordGrouped("B", "power.lock", true, null, null);
        Assert.InRange(log.GroupCount, 1, AuditLog.ActionKeys + AuditLog.SignInKeysPerDevice + 1 + (2 * AuditGroups.MaxOverflow));
        log.Flush(all: true);

        Assert.Single(Lines(), l => l["type"]!.GetValue<string>() == "auth.prove" && l["device"]?.GetValue<string>() == "B" && l["remote"]?.GetValue<string>() == "9.9.9.9");
        Assert.Single(Lines(), l => l["type"]!.GetValue<string>() == "*" && l["device"]?.GetValue<string>() == "B");
        Assert.Equal(10_002, AuditCount.Of(Lines()));
    }

    [Fact]
    public async Task An_unexpected_failure_of_a_flush_does_not_leave_the_loop()
    {
        var log = New();
        var logger = new CapturingLogger();
        using var loop = new AuditLoop(log, logger);
        void Twice()
        {
            log.RecordGrouped("d", "input.move", true, null, null);
            log.RecordGrouped("d", "input.move", true, null, null);
            log.RecordRequest("d", "pc.status", true, null, null);
            log.RecordRequest("d", "pc.status", true, null, null);
        }
        Twice();
        _files.OpenError = new InvalidOperationException("secret path");
        loop.Flush(all: true);
        loop.Flush(all: true);
        await loop.StopAsync(CancellationToken.None);
        var (level, message, exception) = Assert.Single(logger.Entries);
        Assert.Equal(LogLevel.Warning, level);
        Assert.Contains(nameof(InvalidOperationException), message, StringComparison.Ordinal);
        Assert.DoesNotContain("secret", message, StringComparison.Ordinal);
        Assert.Null(exception);

        _files.OpenError = null;
        loop.Flush(all: true);
        Assert.Equal(2, AuditCount.Of(Lines(), "input.move"));
        Assert.Equal(2, AuditCount.Of(Requests(), "pc.status"));
        Assert.Equal(0, log.GroupCount);

        // A success ended the series: the next one is told again.
        Twice();
        _files.OpenError = new InvalidOperationException("secret path");
        loop.Flush(all: true);
        Assert.Equal(2, logger.Entries.Count);
    }

    [Fact]
    public async Task The_loop_goes_on_after_a_failure()
    {
        var log = New();
        var logger = new CapturingLogger();
        log.RecordRequest("d", "pc.status", true, null, null);
        log.RecordRequest("d", "pc.status", true, null, null);
        _time.Now += AuditGroups.Window;
        _files.OpenError = new InvalidOperationException("secret path");
        using var loop = new AuditLoop(log, logger, TimeSpan.FromMilliseconds(20));
        await loop.StartAsync(CancellationToken.None);
        await AgentIntegrationTests.WaitUntil(() => !logger.Entries.IsEmpty);
        _files.OpenError = null;
        await AgentIntegrationTests.WaitUntil(() => log.GroupCount == 0);
        Assert.Equal(2, AuditCount.Of(Requests())); // before the loop stops
        await loop.StopAsync(CancellationToken.None);
        Assert.Single(logger.Entries);
    }

    private sealed class CapturingLogger : ILogger<AuditLoop>
    {
        public ConcurrentQueue<(LogLevel Level, string Message, Exception? Exception)> Entries { get; } = new();

        public IDisposable? BeginScope<TState>(TState state)
            where TState : notnull => null;

        public bool IsEnabled(LogLevel logLevel) => true;

        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter) =>
            Entries.Enqueue((logLevel, formatter(state, exception), exception));
    }

    [Fact]
    public void A_first_line_that_was_missed_is_not_in_the_summary_too()
    {
        var log = New();
        _files.Full = true;
        log.RecordGrouped("d", "input.move", true, null, null, useReserve: false); // missed
        log.RecordGrouped("d", "input.move", true, null, null, useReserve: false); // counted
        _files.Full = false;
        log.Flush(all: true);
        var lines = Lines();
        Assert.Equal(1, Assert.Single(lines, l => l["type"]!.GetValue<string>() == AuditLog.MissedType)["types"]!["input.move"]!.GetValue<int>());
        Assert.Equal(1, AuditCount.Of(lines, "input.move"));
    }

    [Fact]
    public void The_requests_log_is_tried_once_a_second_while_it_fails()
    {
        var log = New();
        _files.RequestsError = new UnauthorizedAccessException();
        log.RecordRequest("d", "pc.status", true, null, null);
        _files.RequestsError = null;
        log.RecordRequest("d", "metrics.snapshot", true, null, null);
        Assert.Empty(Requests()); // too early: only counted
        _time.Now += TimeSpan.FromSeconds(1);
        log.RecordRequest("d", "rgb.status", true, null, null);
        Assert.Single(Requests());
        log.Flush(all: true);
        Assert.Equal(3, AuditCount.Of(Requests()));
    }

    [Fact]
    public async Task The_loop_writes_finished_summaries_without_a_stop()
    {
        var log = New();
        log.RecordRequest("d", "pc.status", true, null, null);
        log.RecordRequest("d", "pc.status", true, null, null);
        _time.Now += AuditGroups.Window;
        using var loop = new AuditLoop(log, NullLogger<AuditLoop>.Instance, TimeSpan.FromMilliseconds(20));
        await loop.StartAsync(CancellationToken.None);
        await AgentIntegrationTests.WaitUntil(() => log.GroupCount == 0);
        Assert.Equal(2, AuditCount.Of(Requests())); // before the loop stops
        await loop.StopAsync(CancellationToken.None);
    }

    [Fact]
    public void A_failed_sign_in_is_seen_at_once_among_other_strangers()
    {
        var log = New();
        for (var i = 0; i < 200; i++)
        {
            log.RecordRequest(null, "auth.begin", true, null, "192.168.1." + i);
        }
        log.RecordRequest(null, "auth.prove", false, ErrorCodes.AuthFailed, "192.168.1.250");
        var last = Requests()[^1];
        Assert.Equal("auth.prove", last["type"]!.GetValue<string>());
        Assert.Equal("192.168.1.250", last["remote"]!.GetValue<string>());
    }

    [Theory]
    [InlineData("power.shutdown", "power.shutdown")]
    [InlineData("Power.Shutdown", "?")]
    [InlineData("power.shutdown\n", "?")]
    [InlineData("\u0000\u001b[2J", "?")]
    [InlineData("audit.missed", "?")]
    [InlineData("*", "?")]
    [InlineData("", "?")]
    [InlineData(null, "?")]
    public void Only_catalog_types_are_written(string? claimed, string written)
    {
        var log = New();
        log.RecordRequest(null, claimed, false, ErrorCodes.UnknownCommand, null);
        Assert.Equal(written, Assert.Single(Requests())["type"]!.GetValue<string>());
    }

    [Fact]
    public void Counters_survive_a_failing_disk()
    {
        var log = New();
        log.RecordGrouped("d", "input.move", true, null, null);
        log.RecordGrouped("d", "input.move", true, null, null);
        log.RecordAutomationTriggered("d", "night", "time");
        log.RecordAutomationTriggered("d", "night", "time");
        _files.Break();
        log.RecordRequest(null, "system.hello", true, null, null);
        log.RecordRequest(null, "system.hello", true, null, null);
        log.Flush(all: true);
        _time.Now += AuditGroups.Window; // also when their window ends during the failure
        log.RecordGrouped("d", "input.move", true, null, null);
        log.RecordRequest(null, "system.hello", true, null, null);
        log.Flush(all: false);
        Assert.Equal(2, Lines().Count);
        Assert.Empty(Requests());

        _files.Repair();
        log.Flush(all: false);
        Assert.Equal(3, AuditCount.Of(Lines(), "input.move"));
        Assert.Equal(2, AuditCount.Of(Lines(), AuditLog.TriggeredType));
        Assert.Equal(3, AuditCount.Of(Requests(), "system.hello"));
        Assert.Equal(0, log.GroupCount);
        Assert.DoesNotContain(Lines(), l => l["type"]!.GetValue<string>() == AuditLog.MissedType); // counted once, not twice
    }

    [Fact]
    public void Flush_moves_the_reserve_without_any_command()
    {
        var log = New();
        _files.Full = true;
        Assert.True(log.TryBegin("d", "power.sleep", Guid.NewGuid(), null));
        Assert.False(log.TryBegin(null, "pair.request", Guid.NewGuid(), null, useReserve: false));
        log.Flush(all: false);
        Assert.Empty(Lines());
        _files.Full = false;
        log.Flush(all: false);
        Assert.Equal(["power.sleep", AuditLog.MissedType], Lines().Select(l => l["type"]!.GetValue<string>()));
        Assert.True(File.ReadAllBytes(LogPath + ".reserve").All(b => b == '\n'));
    }

    [Fact]
    public void Flush_creates_a_missing_reserve()
    {
        _files.ReserveBroken = true;
        var log = New();
        Assert.False(File.Exists(LogPath + ".reserve"));
        _files.ReserveBroken = false;
        log.Flush(all: false);
        Assert.Equal(AuditLog.ReserveBytes, new FileInfo(LogPath + ".reserve").Length);
    }

    [Fact]
    public void Lines_without_the_reserve_try_a_failing_log_once_a_second()
    {
        var log = New();
        _files.Full = true;
        int Opens(Action action)
        {
            var before = _files.MainOpens;
            action();
            return _files.MainOpens - before;
        }
        void Begin() => Assert.False(log.TryBegin(null, "pair.request", null, null, useReserve: false));
        void Result() => Assert.False(log.Record(null, "pair.request", true, null, null, useReserve: false));
        Assert.Equal(1, Opens(Begin));
        Assert.Equal(0, Opens(Begin));
        Assert.Equal(0, Opens(Result));
        _time.Now += TimeSpan.FromMilliseconds(999);
        Assert.Equal(0, Opens(Result));
        _time.Now += TimeSpan.FromMilliseconds(1);
        Assert.Equal(1, Opens(Result));
        Assert.Equal(0, Opens(Begin));
        _time.Now -= TimeSpan.FromSeconds(1);
        Assert.Equal(1, Opens(Begin)); // a clock set back must not stop the log

        _files.Full = false;
        Assert.Equal(0, Opens(Begin));
        Assert.True(log.TryBegin("d", "power.sleep", null, null)); // an action does not wait
        var missed = Lines()[0];
        Assert.Equal(8, missed["count"]!.GetValue<int>());
        Assert.Equal(2, Lines().Count);
        Assert.True(log.TryBegin(null, "pair.request", null, null, useReserve: false));
    }

    [Fact]
    public void Actions_without_a_place_in_the_reserve_try_a_failing_log_once_a_second()
    {
        var log = New();
        _files.Full = true;
        var remote = new string('x', 4000); // fills the reserve with few lines
        var accepted = 0;
        while (log.TryBegin("d", "power.sleep", null, remote))
        {
            accepted++;
        }
        Assert.Equal(accepted, _files.MainOpens); // with a place in the reserve every line tries the log
        var refused = 1;
        int Refused(int times)
        {
            var before = _files.MainOpens;
            for (var i = 0; i < times; i++)
            {
                Assert.False(log.TryBegin("d", "power.sleep", null, remote));
                Assert.False(log.Record("d", "power.sleep", true, null, remote));
            }
            refused += 2 * times;
            return _files.MainOpens - before;
        }
        Assert.Equal(0, Refused(1000));
        _time.Now += TimeSpan.FromMilliseconds(999);
        Assert.Equal(0, Refused(1000));
        _time.Now += TimeSpan.FromMilliseconds(1);
        Assert.Equal(1, Refused(1000));
        _time.Now -= TimeSpan.FromSeconds(1);
        Assert.Equal(1, Refused(1000)); // a clock set back must not stop the log

        _files.Full = false;
        Assert.Equal(0, Refused(1)); // the price: up to a second after the disk is free again
        _time.Now += TimeSpan.FromSeconds(1);
        Assert.True(log.TryBegin("d", "power.sleep", null, remote));
        var lines = Lines();
        Assert.Equal(refused, Assert.Single(lines, l => l["type"]!.GetValue<string>() == AuditLog.MissedType)["count"]!.GetValue<int>());
        Assert.Equal(accepted + 2, lines.Count); // the reserve, "audit.missed" and the new line
    }

    [Fact]
    public void A_failing_requests_log_concerns_only_itself()
    {
        var events = new List<string>();
        var log = new AuditLog(_dir, _time, _files, events.Add);
        _files.RequestsError = new UnauthorizedAccessException();
        log.RecordRequest("d", "pc.status", true, null, null);
        Assert.True(log.TryBegin(null, "pair.request", null, null, useReserve: false));
        log.Flush(all: true);
        Assert.Single(Lines());
        Assert.Empty(events);
        _files.RequestsError = null;
        log.Flush(all: true);
        Assert.Equal(1, Assert.Single(Requests())["repeated"]!.GetValue<int>());
    }

    [Fact]
    public void Each_log_rotates_alone_and_old_files_are_kept_at_start()
    {
        File.WriteAllText(LogPath, """{"type":"old"}""" + "\n");
        File.WriteAllText(LogPath + ".1", """{"type":"older"}""" + "\n");
        AuditCount.Fill(RequestsPath, AuditLog.RequestsMaxBytes + 1);
        var log = New();
        log.RecordRequest("d", "pc.status", true, null, null);
        Assert.Single(Requests());
        Assert.Equal(AuditLog.RequestsMaxBytes + 1, new FileInfo(RequestsPath + ".1").Length);
        Assert.Equal("""{"type":"old"}""" + "\n", File.ReadAllText(LogPath));
        Assert.Equal("""{"type":"older"}""" + "\n", File.ReadAllText(LogPath + ".1"));

        // It cannot be renamed: it grows to its own limit, then lines are only counted.
        _files.MoveError = new IOException("in use", unchecked((int)0x80070020));
        AuditCount.Fill(RequestsPath, AuditLog.RequestsHardMaxBytes - 10);
        log.RecordRequest("d", "metrics.snapshot", true, null, null);
        Assert.Equal(AuditLog.RequestsHardMaxBytes - 10, new FileInfo(RequestsPath).Length);
        _files.MoveError = null;
        log.Flush(all: true);
        Assert.Equal(1, Assert.Single(Requests())["repeated"]!.GetValue<int>());
    }

    [Fact]
    public void Repeated_starts_of_a_rule_are_counted_by_rule()
    {
        var log = New();
        for (var i = 0; i < 5; i++)
        {
            log.RecordAutomationTriggered("d", "hot", "metric");
        }
        log.RecordAutomationTriggered("d", "night", "time");
        Assert.Equal(["hot", "night"], Lines().Select(l => l["automationId"]!.GetValue<string>()));
        log.Flush(all: true);
        var summary = Lines()[^1];
        Assert.Equal(3, Lines().Count);
        Assert.Equal("hot", summary["automationId"]!.GetValue<string>());
        Assert.Equal("metric", summary["reason"]!.GetValue<string>());
        Assert.Equal(4, summary["repeated"]!.GetValue<int>());
    }

    [Fact]
    public void Budget_is_a_hundred_commands_in_ten_minutes_for_each_device()
    {
        var budget = new AuditBudget(_time);
        Assert.All(Enumerable.Range(0, AuditBudget.Commands), _ => Assert.True(budget.TryTake("d")));
        Assert.False(budget.TryTake("d"));
        Assert.True(budget.TryTake("e"));
        _time.Now += AuditBudget.Window - TimeSpan.FromSeconds(1);
        Assert.False(budget.TryTake("d"));
        _time.Now += TimeSpan.FromSeconds(1);
        Assert.All(Enumerable.Range(0, AuditBudget.Commands), _ => Assert.True(budget.TryTake("d")));
        Assert.False(budget.TryTake("d"));
        _time.Now -= TimeSpan.FromSeconds(1);
        Assert.True(budget.TryTake("d"));
    }
}

/// <summary>AUDIT-ROT-1 through the real agent.</summary>
public sealed class AuditRotationProtocolTests : IAsyncLifetime
{
    private readonly FaultyAuditFiles _files = new();
    private readonly ShiftedTimeProvider _time = new();
    private AgentTestHost _host = null!;
    private bool _stopped;

    public async Task InitializeAsync() => _host = await AgentTestHost.StartAsync(auditFiles: _files, eventLog: _ => { }, time: _time);

    public async Task DisposeAsync()
    {
        await StopAsync();
        AgentTestHost.DeleteDirectory(_host.DataDirectory);
    }

    private async Task StopAsync()
    {
        if (!_stopped)
        {
            _stopped = true;
            await _host.DisposeAsync();
        }
    }

    private AuditLog Audit => _host.Services.Audit;

    private List<JsonNode> Lines(string? type = null) =>
        [.. AuditCount.Read(Audit.FilePath).Where(l => type is null || l["type"]!.GetValue<string>() == type)];

    private List<JsonNode> Requests() => AuditCount.Read(Audit.RequestsFilePath);

    /// <summary>Moves the clock a little each time, so that the rate limit of the connection is not reached.</summary>
    private Task<JsonObject> SendAsync(NexusClient client, string type, JsonObject? payload = null, bool confirmed = false)
    {
        _time.Shift(TimeSpan.FromMilliseconds(10));
        return client.RequestAsync(type, payload, confirmed);
    }

    private Task<JsonObject> ShutdownAsync(NexusClient client) =>
        SendAsync(client, "power.shutdown", new JsonObject { ["delaySeconds"] = 600 }, confirmed: true);

    private async Task SpendBudgetAsync(NexusClient client)
    {
        for (var i = 0; i < AuditBudget.Commands; i++)
        {
            Assert.True((await SendAsync(client, "power.cancel")).IsOk());
        }
    }

    [Fact]
    public async Task Refusals_and_reads_do_not_change_the_action_log()
    {
        var (client, deviceId, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        Audit.Flush(all: true);
        var before = await File.ReadAllBytesAsync(Audit.FilePath);
        var earlier = AuditCount.Of(Requests());
        await using var stranger = await _host.ConnectAsync();
        for (var i = 0; i < 25; i++)
        {
            Assert.Equal(ErrorCodes.AuthRequired, (await stranger.RequestAsync("power.shutdown", new JsonObject { ["delaySeconds"] = 0 })).ErrorCode());
            Assert.True((await client.RequestAsync("pc.status")).IsOk());
            Assert.Equal(ErrorCodes.PermissionDenied, (await client.RequestAsync("clipboard.get")).ErrorCode());
        }
        Assert.False((await stranger.AuthenticateAsync(_host.PcId, Guid.NewGuid(), key, _host.Fingerprint)).IsOk());
        Audit.Flush(all: true);
        Assert.Equal(before, await File.ReadAllBytesAsync(Audit.FilePath));
        var requests = Requests();
        Assert.Equal(25, AuditCount.Of(requests, "power.shutdown", ErrorCodes.AuthRequired));
        Assert.Equal(25, AuditCount.Of(requests.Where(l => l["device"]?.GetValue<string>() == deviceId.ToString("D")), "pc.status"));
        Assert.Equal(25, AuditCount.Of(requests, "clipboard.get", ErrorCodes.PermissionDenied));
        Assert.Equal(1, AuditCount.Of(requests, "auth.prove", ErrorCodes.AuthFailed));
        Assert.Equal(earlier + 77, AuditCount.Of(requests)); // + auth.begin and auth.prove
    }

    [Fact]
    public async Task A_thousand_actions_of_a_device_take_few_lines_and_are_all_counted()
    {
        var (client, _, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        for (var i = 0; i < 500; i++)
        {
            Assert.True((await ShutdownAsync(client)).IsOk());
        }
        for (var i = 0; i < 500; i++)
        {
            Assert.True((await SendAsync(client, "power.cancel")).IsOk());
        }
        Assert.Equal(1000, _host.Power!.Calls.Count);

        // A new type after the budget is spent is still seen at once.
        var launch = Guid.NewGuid();
        Assert.Equal(ErrorCodes.SessionUnavailable, (await client.RequestAsync("apps.launch", new JsonObject { ["appId"] = "calc" }, id: launch)).ErrorCode());
        Assert.Equal(["begin", null], Lines("apps.launch").Select(l => l["phase"]?.GetValue<string>()));
        Assert.All(Lines("apps.launch"), l => Assert.Equal(launch, l["id"]!.GetValue<Guid>()));

        Audit.Flush(all: true);
        var shutdowns = Lines("power.shutdown");
        // 100 of its own, then one for each started minute.
        Assert.InRange(shutdowns.Count(l => l["phase"] is not null), AuditBudget.Commands + 1, AuditBudget.Commands + 5);
        Assert.Equal(AuditBudget.Commands + 2, shutdowns.Count(l => l["phase"] is null));
        Assert.Equal(500, AuditCount.Of(shutdowns));
        Assert.Equal(2, Lines("power.cancel").Count);
        Assert.Equal(500, AuditCount.Of(Lines("power.cancel")));
    }

    [Fact]
    public async Task Beyond_the_budget_an_action_needs_a_record_not_older_than_a_minute()
    {
        var (client, _, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        await SpendBudgetAsync(client);
        int Begins() => Lines("power.shutdown").Count(l => l["phase"] is not null);
        int Done() => _host.Power!.Calls.Count(c => c.StartsWith("Shutdown", StringComparison.Ordinal));

        Assert.True((await ShutdownAsync(client)).IsOk());
        Assert.True((await ShutdownAsync(client)).IsOk());
        Assert.Equal(1, Begins());
        _time.Shift(TimeSpan.FromSeconds(61));
        Assert.True((await ShutdownAsync(client)).IsOk());
        Assert.Equal(2, Begins());

        _files.Break();
        Assert.True((await ShutdownAsync(client)).IsOk()); // the owner's trade-off: to the end of the minute
        Assert.Equal(4, Done());
        _time.Shift(TimeSpan.FromSeconds(61));
        Assert.Equal(ErrorCodes.Internal, (await ShutdownAsync(client)).ErrorCode());
        Assert.Equal(ErrorCodes.Internal, (await ShutdownAsync(client)).ErrorCode());
        Assert.Equal(4, Done());
        Assert.True((await SendAsync(client, "pc.status")).IsOk());

        _files.Repair();
        Assert.True((await ShutdownAsync(client)).IsOk());
        Assert.Equal(5, Done());
        Assert.Equal(3, Begins());
    }

    [Fact]
    public async Task Pairing_attempts_are_recorded_one_by_one_only_while_it_is_open()
    {
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        await using var stranger = await _host.ConnectAsync();
        async Task RefusedOutsideTheLogAsync(NexusClient client, string code)
        {
            var before = File.Exists(Audit.FilePath) ? new FileInfo(Audit.FilePath).Length : 0;
            Assert.Equal(code, (await client.PairAsync("12345678", "New", key)).ErrorCode());
            Assert.Equal(before, File.Exists(Audit.FilePath) ? new FileInfo(Audit.FilePath).Length : 0);
        }
        await RefusedOutsideTheLogAsync(stranger, ErrorCodes.PairNoActiveSession);

        var ticket = _host.Services.Pairing.Start();
        var wrong = ticket.Code == "00000000" ? "11111111" : "00000000";
        for (var i = 1; i <= PairingManager.MaxCodeAttempts; i++)
        {
            Assert.Equal(ErrorCodes.PairInvalidCode, (await stranger.PairAsync(wrong, "New", key)).ErrorCode());
            var lines = Lines("pair.request");
            Assert.Equal(2 * i, lines.Count);
            Assert.Equal("begin", lines[^2]["phase"]!.GetValue<string>());
            Assert.Equal(ErrorCodes.PairInvalidCode, lines[^1]["error"]!.GetValue<string>());
            Assert.Null(lines[^1]["repeated"]);
        }
        await RefusedOutsideTheLogAsync(stranger, ErrorCodes.PairNoActiveSession); // the attempts are over

        ticket = _host.Services.Pairing.Start();
        await using var first = await _host.ConnectAsync();
        var waiting = first.PairAsync(ticket.Code, "First", key);
        Assert.NotNull(await _host.Services.Pairing.WaitForRequestAsync(ticket.SessionId, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10)));
        await RefusedOutsideTheLogAsync(stranger, ErrorCodes.PairBusy);
        Assert.True(_host.Services.Pairing.Decide(ticket.SessionId, approve: false));
        Assert.Equal(ErrorCodes.PairRejected, (await waiting).ErrorCode());

        var (client, _, deviceKey) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = deviceKey;
        _host.Services.Pairing.Start();
        await RefusedOutsideTheLogAsync(client, ErrorCodes.PairBusy); // already signed in
        Audit.Flush(all: true);
        Assert.Equal(2, AuditCount.Of(Requests(), "pair.request", ErrorCodes.PairNoActiveSession));
        Assert.Equal(2, AuditCount.Of(Requests(), "pair.request", ErrorCodes.PairBusy));
    }

    [Fact]
    public async Task A_successful_sign_in_is_an_action_and_repeated_ones_are_counted()
    {
        var (client, deviceId, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        for (var i = 0; i < 2; i++)
        {
            await using var again = await _host.ConnectAsync();
            Assert.True((await again.AuthenticateAsync(_host.PcId, deviceId, key, _host.Fingerprint)).IsOk());
        }
        var first = Assert.Single(Lines("auth.prove"));
        Assert.Equal(deviceId.ToString("D"), first["device"]!.GetValue<string>());
        Audit.Flush(all: true);
        Assert.Equal(3, AuditCount.Of(Lines("auth.prove")));
        Assert.Equal(0, AuditCount.Of(Requests(), "auth.prove"));
    }

    [Fact]
    public async Task An_interrupted_command_without_a_begin_is_still_recorded()
    {
        await using var tray = await _host.ConnectTrayAsync();
        var (client, deviceId, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        _host.Services.Devices.SetPermissions(deviceId, Permission.Screen | Permission.Apps);
        using var socket = WebSocket.CreateFromStream(Stream.Null, new WebSocketCreationOptions());
        var session = new ConnectionSession(socket, _host.Services, "192.168.1.9");
        session.MarkAuthenticated(deviceId);
        async Task InterruptedAsync(string type)
        {
            var request = new JsonObject
            {
                ["v"] = 1,
                ["kind"] = "request",
                ["id"] = Guid.NewGuid().ToString("D"),
                ["ts"] = _time.GetUtcNow().UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", CultureInfo.InvariantCulture),
                ["type"] = type,
                ["payload"] = new JsonObject(),
            };
            await Assert.ThrowsAnyAsync<OperationCanceledException>(
                () => _host.Services.Dispatcher.HandleAsync(request.ToJsonString(), session, new CancellationToken(canceled: true)));
        }

        await InterruptedAsync("screen.stop"); // stops something: an action without a "begin"
        await InterruptedAsync("apps.list"); // reads state

        var stopped = Assert.Single(Lines("screen.stop"));
        Assert.Equal("cancelled", stopped["error"]!.GetValue<string>());
        Assert.Equal(deviceId.ToString("D"), stopped["device"]!.GetValue<string>());
        var read = Assert.Single(Requests(), l => l["type"]!.GetValue<string>() == "apps.list");
        Assert.Equal("cancelled", read["error"]!.GetValue<string>());
        Assert.Empty(Lines("apps.list"));
    }

    [Fact]
    public async Task Stopping_counts_equal_interrupted_commands_before_the_last_flush()
    {
        await using var tray = await _host.ConnectTrayAsync();
        var (client, deviceId, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        await using var second = await _host.ConnectAsync();
        Assert.True((await second.AuthenticateAsync(_host.PcId, deviceId, key, _host.Fingerprint)).IsOk());
        await SpendBudgetAsync(client);
        int Begins()
        {
            // The agent may be writing: on Windows ReadAllLines would get in its way.
            using var file = new FileStream(Audit.FilePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            using var reader = new StreamReader(file);
            return reader.ReadToEnd().Split('\n').Count(l => l.Contains("\"power.lock\"", StringComparison.Ordinal) && l.Contains("\"begin\"", StringComparison.Ordinal));
        }
        using var hold = new ManualResetEventSlim();
        tray.Desktop.LockEntered.Reset();
        tray.Desktop.HoldLock = hold;
        var one = SendAsync(client, "power.lock");
        Assert.True(await Task.Run(() => tray.Desktop.LockEntered.Wait(TimeSpan.FromSeconds(10))));
        _time.Shift(TimeSpan.FromSeconds(61)); // the second one writes a "begin", the sign that it has arrived
        var two = SendAsync(second, "power.lock");
        await AgentIntegrationTests.WaitUntil(() => Begins() == 2); // the tray runs them one by one, so its calls do not tell
        await StopAsync();
        hold.Set();
        await Assert.ThrowsAnyAsync<Exception>(() => one);
        await Assert.ThrowsAnyAsync<Exception>(() => two);

        // The second has no line of its own: it is here only if the server stopped before AuditLoop.
        Assert.Equal(2, AuditCount.Of(Lines("power.lock"), error: "cancelled"));
        Assert.Equal(1, Lines("power.lock").Single(l => l["repeated"] is not null)["repeated"]!.GetValue<int>());
    }

    [Fact]
    public async Task Stopping_the_service_writes_the_counters_and_what_it_interrupted()
    {
        await using var tray = await _host.ConnectTrayAsync();
        var (client, _, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        await SpendBudgetAsync(client);
        for (var i = 0; i < 3; i++)
        {
            Assert.True((await SendAsync(client, "pc.status")).IsOk());
            Assert.True((await SendAsync(client, "power.lock")).IsOk());
        }
        using var hold = new ManualResetEventSlim();
        tray.Desktop.LockEntered.Reset();
        tray.Desktop.HoldLock = hold;
        var interrupted = SendAsync(client, "power.lock");
        Assert.True(await Task.Run(() => tray.Desktop.LockEntered.Wait(TimeSpan.FromSeconds(10))));
        await StopAsync();
        hold.Set();
        await Assert.ThrowsAnyAsync<Exception>(() => interrupted);

        Assert.Equal(3, AuditCount.Of(Requests(), "pc.status"));
        Assert.Equal(1, Lines("power.lock").Count(l => l["phase"] is not null));
        Assert.Equal(4, AuditCount.Of(Lines("power.lock")));
        Assert.Equal(1, AuditCount.Of(Lines("power.lock"), error: "cancelled"));
    }
}
