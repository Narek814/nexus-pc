using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Nexus.Agent.Hosting;
using Nexus.Agent.Server;
using Nexus.Agent.Storage;
using Nexus.Core.Input;
using Nexus.Core.Protocol;
using Nexus.Core.Security;
using Nexus.DevClient;

namespace Nexus.Tests;

/// <summary>A FileStream that writes the first half of a block and then fails when the test says so.</summary>
internal sealed class FaultyStream(string path, FileMode mode, FileAccess access, Func<long, long, string, Exception?> fault)
    : FileStream(path, mode, access, FileShare.Read, bufferSize: 0)
{
    /// <summary>Also refuses to cut the half-written block off.</summary>
    public bool NoTruncate { get; init; }

    // A derived FileStream sends the span overload here too.
    public override void Write(byte[] buffer, int offset, int count)
    {
        if (fault(Position, Length, Encoding.UTF8.GetString(buffer, offset, count)) is { } error)
        {
            base.Write(buffer, offset, count / 2);
            throw error;
        }
        base.Write(buffer, offset, count);
    }

    public override void SetLength(long value)
    {
        if (NoTruncate)
        {
            throw new IOException("cannot truncate");
        }
        base.SetLength(value);
    }
}

/// <summary>The real files of the audit log with a disk that can be full, a locked file or a broken reserve.</summary>
internal sealed class FaultyAuditFiles : IAuditFiles
{
    private readonly AuditFiles _real = new();

    /// <summary>No file can grow; bytes already allocated can be overwritten.</summary>
    public volatile bool Full;
    /// <summary>The reserve cannot be opened.</summary>
    public volatile bool ReserveBroken;
    public volatile bool NoTruncate;
    /// <summary>Opening audit.log fails with this.</summary>
    public volatile Exception? OpenError;
    public volatile Exception? MoveError;
    /// <summary>Any write containing this text fails, whichever the file.</summary>
    public volatile string? FailText;
    /// <summary>Opening audit.requests.log fails with this.</summary>
    public volatile Exception? RequestsError;
    /// <summary>How many times audit.log was opened (or tried).</summary>
    public int MainOpens;

    public static IOException NoSpace() => new("disk full", unchecked((int)0x80070070));

    public void Break()
    {
        ReserveBroken = true;
        Full = true;
    }

    public void Repair()
    {
        Full = false;
        ReserveBroken = false;
        OpenError = null;
    }

    public long Length(string path) => _real.Length(path);

    public FileStream Open(string path)
    {
        var reserve = path.EndsWith(".reserve", StringComparison.Ordinal);
        if (reserve && ReserveBroken)
        {
            throw new UnauthorizedAccessException();
        }
        if (path.EndsWith("audit.requests.log", StringComparison.Ordinal) && RequestsError is { } requests)
        {
            throw requests;
        }
        if (path.EndsWith("audit.log", StringComparison.Ordinal))
        {
            Interlocked.Increment(ref MainOpens);
        }
        if (!reserve && OpenError is { } error)
        {
            throw error;
        }
        return new FaultyStream(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, (position, length, text) =>
            (Full && position + Encoding.UTF8.GetByteCount(text) > length) || (FailText is { } fail && text.Contains(fail, StringComparison.Ordinal)) ? NoSpace() : null)
        { NoTruncate = NoTruncate };
    }

    public void Move(string from, string to)
    {
        if (MoveError is { } error)
        {
            throw error;
        }
        _real.Move(from, to);
    }
}

/// <summary>The real clock, moved by the test.</summary>
internal sealed class ShiftedTimeProvider : TimeProvider
{
    private long _shift;

    public void Shift(TimeSpan by) => Interlocked.Add(ref _shift, by.Ticks);

    public override DateTimeOffset GetUtcNow() => base.GetUtcNow() + TimeSpan.FromTicks(Interlocked.Read(ref _shift));
}

public sealed class AuditPolicyTests
{
    private static readonly string[] Free =
    [
        "system.hello", "auth.begin", "auth.prove", "account.refresh", "pc.status", "metrics.snapshot", "metrics.history",
        "rgb.status", "apps.list", "profiles.list", "automations.list", "history.list",
        "power.cancel", "screen.stop", "files.upload.cancel", "automations.stop",
    ];

    private static readonly string[] Recorded =
    [
        "pair.request", "rgb.apply", "rgb.profiles.upsert", "rgb.profiles.delete", "rgb.profiles.apply",
        "power.shutdown", "power.restart", "power.sleep", "power.lock", "apps.launch", "apps.close",
        "profiles.run", "profiles.upsert", "profiles.delete",
        "input.move", "input.moveTo", "input.button", "input.scroll", "input.text", "input.key", "input.media",
        "files.list", "files.upload.begin", "files.upload.chunk", "files.upload.finish", "files.read", "files.hash",
        "clipboard.get", "clipboard.set", "screen.start", "screen.frame", "screen.video",
        "automations.upsert", "automations.delete", "automations.run",
    ];

    [Fact]
    public void Every_command_has_a_class()
    {
        // A new command fails here until someone decides whether it may run without a record.
        Assert.Equal(CommandCatalog.V1.All.Select(c => c.Type).Order(StringComparer.Ordinal), Free.Concat(Recorded).Order(StringComparer.Ordinal));
        Assert.All(Free, t => Assert.False(AuditPolicy.RequiresRecord(t, null), t));
        Assert.All(Recorded, t => Assert.True(AuditPolicy.RequiresRecord(t, null), t));
        Assert.True(AuditPolicy.RequiresRecord("something.new", null));
    }

    [Theory]
    [InlineData("up", false)]
    [InlineData("down", true)]
    [InlineData("click", true)]
    [InlineData("double", true)]
    public void Only_releasing_a_button_needs_no_record(string action, bool required)
    {
        Assert.True(CommandCatalog.V1.TryGet("input.button", out var spec));
        var parsed = spec.ParsePayload(JsonElement.Parse($$"""{"button":"left","action":"{{action}}"}"""));
        Assert.Null(parsed.Error);
        Assert.IsType<InputButtonPayload>(parsed.Value);
        Assert.Equal(required, AuditPolicy.RequiresRecord("input.button", parsed.Value));
    }
}

public sealed class AuditLogTests : IDisposable
{
    private readonly string _dir = Directory.CreateTempSubdirectory("nexus-audit-").FullName;
    private readonly FixedTimeProvider _time = new(new DateTimeOffset(2026, 12, 22, 10, 0, 0, TimeSpan.Zero));
    private readonly FaultyAuditFiles _files = new();
    private readonly List<string> _events = [];

    public void Dispose() => Directory.Delete(_dir, recursive: true);

    private string LogPath => Path.Combine(_dir, "audit.log");

    private string ReservePath => LogPath + ".reserve";

    private AuditLog New() => new(_dir, _time, _files, _events.Add);

    private static List<JsonNode> Parse(string path) =>
        [.. File.ReadAllText(path).Split('\n', StringSplitOptions.RemoveEmptyEntries).Select(l => JsonNode.Parse(l)!)];

    private List<JsonNode> Lines() => Parse(LogPath);

    private List<string> Types() => [.. Lines().Select(l => l["type"]!.GetValue<string>())];

    private void AssertReserveClean()
    {
        var bytes = File.ReadAllBytes(ReservePath);
        Assert.Equal(AuditLog.ReserveBytes, bytes.Length);
        Assert.True(bytes.All(b => b == '\n'));
    }

    [Fact]
    public void Lines_keep_their_fields_and_order()
    {
        var log = New();
        var id = Guid.Parse("6f3c3f0e-3d0e-4c4e-9a43-6f0f2b1c9d11");
        Assert.True(log.TryBegin("d1", "power.sleep", id, "1.2.3.4"));
        Assert.True(log.Record("d1", "power.sleep", ok: true, null, "1.2.3.4", id));
        Assert.True(log.Record(null, "device.key", ok: true, null, "x"));
        Assert.Equal(
        [
            """{"ts":"2026-12-22T10:00:00+00:00","device":"d1","type":"power.sleep","phase":"begin","id":"6f3c3f0e-3d0e-4c4e-9a43-6f0f2b1c9d11","remote":"1.2.3.4"}""",
            """{"ts":"2026-12-22T10:00:00+00:00","device":"d1","type":"power.sleep","ok":true,"error":null,"remote":"1.2.3.4","id":"6f3c3f0e-3d0e-4c4e-9a43-6f0f2b1c9d11"}""",
            """{"ts":"2026-12-22T10:00:00+00:00","device":null,"type":"device.key","ok":true,"error":null,"remote":"x"}""",
        ], File.ReadAllLines(LogPath));
        AssertReserveClean();
    }

    [Fact]
    public void Full_disk_uses_the_reserve_and_moves_it_back_in_order()
    {
        var log = New();
        Assert.True(log.Record("d", "pc.status", true, null, null));
        _files.Full = true;
        Assert.True(log.TryBegin("d", "power.sleep", Guid.NewGuid(), null));
        Assert.True(log.Record("d", "power.sleep", true, null, null));
        Assert.True(log.IsOutOfSpace);
        Assert.False(log.Record("d", "metrics.snapshot", true, null, null, useReserve: false));
        Assert.Equal(["pc.status"], Types());
        Assert.Equal(AuditLog.ReserveBytes, new FileInfo(ReservePath).Length); // not a byte more
        Assert.Equal(2, Parse(ReservePath).Count);

        _files.Full = false;
        Assert.True(log.Record("d", "power.lock", true, null, null));
        Assert.Equal(["pc.status", "power.sleep", "power.sleep", AuditLog.MissedType, "power.lock"], Types());
        Assert.Equal("begin", Lines()[1]["phase"]!.GetValue<string>());
        Assert.False(log.IsOutOfSpace);
        AssertReserveClean();
        Assert.True(log.Record("d", "power.lock", true, null, null));
        Assert.Equal(6, Lines().Count); // nothing is moved twice
    }

    [Fact]
    public void Missed_lines_are_counted_by_known_types_and_the_count_starts_again()
    {
        var log = New();
        _files.Break();
        Assert.False(log.TryBegin("d", "power.shutdown", Guid.NewGuid(), null));
        _time.Now += TimeSpan.FromSeconds(5);
        Assert.False(log.Record("d", "pc.status", true, null, null));
        Assert.False(log.Record("d", "pc.status", true, null, null));
        Assert.False(log.Record(null, "<sent by a stranger>", false, "x", null));
        _time.Now += TimeSpan.FromSeconds(5);
        Assert.False(log.Record(null, "power.sleep.deferred", false, "x", null));
        _files.Repair();
        Assert.True(log.Record("d", "pc.status", true, null, null));
        Assert.True(log.Record("d", "pc.status", true, null, null));

        Assert.Equal([AuditLog.MissedType, "pc.status", "pc.status"], Types());
        var missed = Lines()[0];
        Assert.False(missed["ok"]!.GetValue<bool>());
        Assert.Equal(5, missed["count"]!.GetValue<int>());
        Assert.Equal(AuditLog.NoSpace, missed["error"]!.GetValue<string>());
        Assert.Equal(TimeSpan.FromSeconds(10), missed["to"]!.GetValue<DateTimeOffset>() - missed["from"]!.GetValue<DateTimeOffset>());
        Assert.Equal("""{"?":1,"pc.status":2,"power.shutdown":1,"power.sleep.deferred":1}""", missed["types"]!.ToJsonString());
    }

    [Fact]
    public void Missed_refusals_are_counted_apart_from_commands()
    {
        var log = New();
        _files.Break();
        for (var i = 0; i < 3; i++)
        {
            log.RecordRequest(null, "power.shutdown", false, ErrorCodes.AuthRequired, null);
        }
        log.RecordRequest(null, "<sent by a stranger>", false, ErrorCodes.UnknownCommand, null);
        Assert.False(log.TryBegin("d", "power.shutdown", Guid.NewGuid(), null));
        _files.Repair();
        _time.Now += TimeSpan.FromSeconds(1);
        log.RecordRequest(null, "power.lock", false, ErrorCodes.AuthRequired, null);
        Assert.Equal("""{"ts":"2026-12-22T10:00:01+00:00","device":null,"type":"power.lock","ok":false,"error":"auth.required","remote":null}""",
            Assert.Single(File.ReadAllLines(log.RequestsFilePath))); // a written line is the same as ever
        log.Flush(all: true);
        Assert.Equal("""{"power.shutdown":1}""", Assert.Single(Lines())["types"]!.ToJsonString());
        var requests = Parse(log.RequestsFilePath);
        Assert.Equal(3, AuditCount.Of(requests, "power.shutdown", ErrorCodes.AuthRequired));
        Assert.Equal(1, AuditCount.Of(requests, "?", ErrorCodes.UnknownCommand));
        Assert.Equal(1, AuditCount.Of(requests, "power.lock", ErrorCodes.AuthRequired));
        Assert.Equal(3, requests.Count);
    }

    [Fact]
    public void Event_is_reported_outside_the_lock()
    {
        AuditLog? log = null;
        var calls = 0;
        var free = false;
        log = new AuditLog(_dir, _time, _files, _ =>
        {
            calls++;
            // Another thread: the lock is reentrant for this one.
            free = Task.Run(() => log!.IsOutOfSpace).Wait(TimeSpan.FromSeconds(5));
        });
        _files.Break();
        Assert.False(log.Record("d", "pc.status", true, null, null));
        Assert.Equal(1, calls);
        Assert.True(free);
    }

    [Fact]
    public async Task Parallel_writes_with_a_failing_disk_lose_nothing()
    {
        const int Threads = 4;
        const int PerThread = 200;
        var log = New();
        var accepted = new System.Collections.Concurrent.ConcurrentBag<Guid>();
        var done = 0;
        _files.Break();
        var writers = Enumerable.Range(0, Threads).Select(_ => Task.Factory.StartNew(() =>
        {
            for (var i = 0; i < PerThread; i++)
            {
                var id = Guid.NewGuid();
                if (log.TryBegin("d", "power.lock", id, null))
                {
                    accepted.Add(id);
                }
                // The disk changes after every 20 writes, not by a timer, so each state is really met on any machine.
                switch (Interlocked.Increment(ref done) % 60)
                {
                    case 0:
                        _files.Break();
                        break;
                    case 20:
                        _files.Repair();
                        _files.Full = true;
                        break;
                    case 40:
                        _files.Repair();
                        break;
                }
            }
        }, CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default)).ToArray();
        await Task.WhenAll(writers).WaitAsync(TimeSpan.FromSeconds(60));
        _files.Repair();
        Assert.True(log.Record("d", "pc.status", true, null, null));

        var lines = Lines();
        var written = lines.Where(l => l["type"]!.GetValue<string>() == "power.lock").Select(l => l["id"]!.GetValue<Guid>()).ToList();
        var missed = lines.Where(l => l["type"]!.GetValue<string>() == AuditLog.MissedType).Sum(l => l["count"]!.GetValue<int>());
        Assert.NotEmpty(accepted);
        Assert.True(missed > 0);
        Assert.Equal(accepted.Order(), written.Order()); // each once
        Assert.Equal((Threads * PerThread) - accepted.Count, missed);
        AssertReserveClean();
    }

    [Theory]
    [InlineData(unchecked((int)0x80070070), "the disk is full")]
    [InlineData(unchecked((int)0x80070020), "disk error")]
    public void Failed_save_of_automations_has_a_fixed_text(int hresult, string text)
    {
        Assert.Equal("could not save automations.json: " + text, AutomationService.SaveError(new IOException("C:\\secret", hresult)));
        Assert.Equal("could not save automations.json: access denied", AutomationService.SaveError(new UnauthorizedAccessException("C:\\secret")));
    }

    [Fact]
    public void Exhausted_reserve_refuses_and_keeps_every_line_it_took()
    {
        var log = New();
        _files.Full = true;
        var taken = 0;
        var remote = new string('x', 10_000); // long lines fill it with fewer writes
        while (log.TryBegin("d", "power.shutdown", Guid.NewGuid(), remote))
        {
            taken++;
        }
        Assert.InRange(taken, 100, 104);
        Assert.Equal(AuditLog.ReserveBytes, new FileInfo(ReservePath).Length);
        _files.Full = false;
        Assert.True(log.Record("d", "pc.status", true, null, null));
        Assert.Equal(taken + 2, Lines().Count);
        Assert.Equal(1, Lines()[taken]["count"]!.GetValue<int>());
        AssertReserveClean();
    }

    [Fact]
    public void Lines_left_in_the_reserve_by_a_stopped_service_are_moved_at_start()
    {
        File.WriteAllText(LogPath, """{"type":"old"}""" + "\n");
        var log = New();
        _files.Full = true;
        log.Record("d", "power.sleep", true, null, null);
        log.Record("d", "power.lock", true, null, null);

        var second = New(); // still full: nothing is lost, and new lines go after the old ones
        Assert.Single(Lines());
        Assert.True(second.Record("d", "apps.launch", true, null, null));

        _files.Full = false;
        New();
        Assert.Equal(["old", "power.sleep", "power.lock", "apps.launch"], Types());
        AssertReserveClean();
        New();
        Assert.Equal(4, Lines().Count);
    }

    [Fact]
    public void Lines_in_a_reserve_that_could_not_be_read_at_start_are_moved_later()
    {
        var first = New();
        _files.Full = true;
        first.Record("d", "power.sleep", true, null, null);
        _files.Full = false;
        _files.ReserveBroken = true;
        var log = New();
        log.Record("d", "pc.status", true, null, null);
        _files.ReserveBroken = false;
        _time.Now += TimeSpan.FromMinutes(1);
        log.Record("d", "pc.status", true, null, null);
        Assert.Equal(["pc.status", "pc.status", "power.sleep"], Types());
        AssertReserveClean();
    }

    [Fact]
    public void A_reserve_that_could_not_be_cleaned_is_not_moved_twice()
    {
        var log = New();
        _files.Full = true;
        Assert.True(log.Record("d", "power.sleep", true, null, null));
        _files.Full = false;
        _files.ReserveBroken = true;
        Assert.True(log.Record("d", "pc.status", true, null, null));
        Assert.True(log.Record("d", "pc.status", true, null, null));
        _files.Full = true;
        Assert.False(log.Record("d", "power.lock", true, null, null)); // the reserve still holds moved lines
        _files.Repair();
        Assert.True(log.Record("d", "pc.status", true, null, null));
        Assert.Equal(["power.sleep", "pc.status", "pc.status", AuditLog.MissedType, "pc.status"], Types());
        AssertReserveClean();
    }

    [Fact]
    public void Reserve_is_created_after_the_first_write_when_it_could_not_be_at_start()
    {
        _files.Full = true;
        var log = New();
        Assert.Equal(0, new FileInfo(ReservePath).Length); // the free bytes are given back
        Assert.Empty(_events);
        Assert.False(log.Record("d", "power.sleep", true, null, null));
        _files.Full = false;
        _time.Now += TimeSpan.FromSeconds(1); // without a reserve a failing log is tried once a second
        Assert.True(log.Record("d", "power.sleep", true, null, null));
        AssertReserveClean();
        _files.Full = true;
        Assert.True(log.Record("d", "power.sleep", true, null, null));
    }

    [Fact]
    public void A_cut_last_line_stays_alone_and_a_partial_write_is_undone()
    {
        File.WriteAllText(LogPath, """{"type":"whole"}""" + "\n" + """{"type":"cu""");
        var log = New();
        var before = File.ReadAllText(LogPath);
        _files.Break();
        Assert.False(log.Record("d", "power.sleep", true, null, null));
        Assert.Equal(before, File.ReadAllText(LogPath));
        _files.Repair();
        Assert.True(log.Record("d", "power.sleep", true, null, null));
        var lines = File.ReadAllLines(LogPath);
        Assert.Equal("""{"type":"whole"}""", lines[0]);
        Assert.Equal("""{"type":"cu""", lines[1]);
        Assert.Equal(4, lines.Length); // + audit.missed + the new one
        Assert.NotNull(JsonNode.Parse(lines[2]));
        Assert.NotNull(JsonNode.Parse(lines[3]));
    }

    [Fact]
    public void A_partial_write_that_cannot_be_undone_does_not_spoil_the_next_line()
    {
        var log = New();
        log.Record("d", "pc.status", true, null, null);
        _files.NoTruncate = true;
        _files.Break();
        Assert.False(log.Record("d", "power.sleep", true, null, null));
        _files.NoTruncate = false;
        _files.Repair();
        Assert.True(log.Record("d", "power.lock", true, null, null));
        Assert.Contains("\"power.lock\"", JsonNode.Parse(File.ReadAllLines(LogPath)[^1])!.ToJsonString(), StringComparison.Ordinal);
    }

    [Fact]
    public void A_failed_write_to_the_reserve_leaves_no_trace()
    {
        var log = New();
        _files.Full = true;
        _files.FailText = "power.shutdown";
        Assert.False(log.TryBegin("d", "power.shutdown", Guid.NewGuid(), null));
        AssertReserveClean();
        Assert.True(log.TryBegin("d", "power.lock", Guid.NewGuid(), null));
        Assert.Equal("power.lock", Assert.Single(Parse(ReservePath))["type"]!.GetValue<string>());
    }

    private void FillLog(long bytes) => AuditCount.Fill(LogPath, bytes);

    [Fact]
    public void Rotation_keeps_one_previous_file()
    {
        FillLog(AuditLog.MaxBytes + 1);
        var log = New();
        Assert.True(log.Record("d", "pc.status", true, null, null));
        Assert.Equal(["pc.status"], Types());
        Assert.Equal(AuditLog.MaxBytes + 1, new FileInfo(LogPath + ".1").Length);
    }

    [Fact]
    public void Without_rotation_the_file_grows_to_a_limit_and_then_counts_as_unavailable()
    {
        FillLog(AuditLog.MaxBytes + 1);
        _files.MoveError = new IOException("in use", unchecked((int)0x80070020));
        var log = New();
        Assert.True(log.Record("d", "pc.status", true, null, null));
        Assert.True(new FileInfo(LogPath).Length > AuditLog.MaxBytes + 1);
        FillLog(AuditLog.HardMaxBytes - 10);
        Assert.False(log.Record("d", "pc.status", true, null, null, useReserve: false));
        Assert.Equal(AuditLog.HardMaxBytes - 10, new FileInfo(LogPath).Length);
        Assert.Contains(AuditLog.Busy, Assert.Single(_events), StringComparison.Ordinal);
        Assert.True(log.Record("d", "power.lock", true, null, null)); // the reserve still works
        _files.MoveError = null;
        Assert.True(log.Record("d", "pc.status", true, null, null));
        Assert.Equal(["power.lock", AuditLog.MissedType, "pc.status"], Types());
    }

    [Fact]
    public void A_new_file_that_cannot_be_written_after_rotation_leaves_the_line_in_the_reserve()
    {
        FillLog(AuditLog.MaxBytes + 1);
        var log = New();
        _files.Full = true;
        Assert.True(log.Record("d", "power.lock", true, null, null));
        Assert.Single(Parse(ReservePath));
        Assert.Equal(AuditLog.MaxBytes + 1, new FileInfo(LogPath + ".1").Length);
        _files.Full = false;
        Assert.True(log.Record("d", "pc.status", true, null, null));
        Assert.Equal(["power.lock", "pc.status"], Types());
        Assert.Equal(AuditLog.MaxBytes + 1, new FileInfo(LogPath + ".1").Length);
    }

    [Fact]
    public void Event_log_gets_one_entry_per_series_and_not_more_than_one_in_ten_minutes()
    {
        var log = New();
        void Fail() => log.Record("d", "pc.status", true, null, null);
        _files.Full = true;
        Fail();
        Fail();
        _time.Now += TimeSpan.FromHours(1);
        Fail();
        var text = Assert.Single(_events);
        Assert.Contains(AuditLog.NoSpace, text, StringComparison.Ordinal);
        Assert.DoesNotContain(_dir, text, StringComparison.Ordinal);
        Assert.DoesNotContain("disk full\"", text, StringComparison.Ordinal);

        _files.Full = false;
        Fail(); // works: the series is over
        _files.OpenError = new IOException("sharing", unchecked((int)0x80070020));
        Fail();
        Assert.Equal(2, _events.Count); // an hour after the first entry
        Assert.Contains(AuditLog.Busy, _events[1], StringComparison.Ordinal);

        _files.OpenError = null;
        Fail();
        _files.OpenError = new UnauthorizedAccessException();
        Fail();
        Assert.Equal(2, _events.Count); // a new series, too early
        _time.Now += TimeSpan.FromMinutes(10);
        Fail();
        Fail();
        Assert.Equal(3, _events.Count);
        Assert.Contains(AuditLog.AccessDenied, _events[2], StringComparison.Ordinal);
    }

    [Fact]
    public void Data_folder_repair_knows_the_audit_files()
    {
        var root = TestPaths.Root;
        var fs = new FakeDataFileSystem();
        fs.AddDirectory(Path.GetDirectoryName(root)!);
        fs.AddDirectory(root).Protected = true;
        fs.AddFile(Path.Combine(root, "audit.log.reserve"), "\n");
        fs.AddFile(Path.Combine(root, "audit.requests.log"), "\n");
        fs.AddFile(Path.Combine(root, "audit.requests.log.1"), "\n");
        fs.AddFile(Path.Combine(root, "stranger.txt"), "?");
        var scan = Nexus.Core.Storage.DataDirectoryScanner.Scan(fs, root, Nexus.Core.Storage.DataDirectoryPolicy.TrustedSids);
        Assert.Equal(["stranger.txt"], Nexus.Core.Storage.DataDirectoryRepair.UnknownObjects(scan));
    }

    [Fact]
    public void A_failing_event_log_does_not_break_a_command()
    {
        _files.Break();
        var log = new AuditLog(_dir, _time, _files, _ => throw new InvalidOperationException());
        Assert.False(log.Record("d", "pc.status", true, null, null));
    }

    [Theory]
    [InlineData(unchecked((int)0x80070070), AuditLog.NoSpace)]
    [InlineData(unchecked((int)0x80070027), AuditLog.NoSpace)]
    [InlineData(unchecked((int)0x8007050F), AuditLog.NoSpace)]
    [InlineData(unchecked((int)0x80070020), AuditLog.Busy)]
    [InlineData(unchecked((int)0x80070021), AuditLog.Busy)]
    [InlineData(unchecked((int)0x80070017), AuditLog.IoError)]
    public void Causes(int hresult, string cause) => Assert.Equal(cause, AuditLog.CauseOf(new IOException("x", hresult)));

    [Fact]
    public void Real_full_device_is_recognised()
    {
        Assert.Equal(AuditLog.AccessDenied, AuditLog.CauseOf(new UnauthorizedAccessException()));
        if (!OperatingSystem.IsLinux())
        {
            return; // /dev/full is a Linux device
        }
        using var full = new FileStream("/dev/full", FileMode.Open, FileAccess.Write, FileShare.ReadWrite, bufferSize: 0);
        Assert.Equal(AuditLog.NoSpace, AuditLog.CauseOf(Assert.ThrowsAny<IOException>(() => full.Write([1]))));
    }

    [Fact]
    public void A_file_locked_by_another_program_uses_the_reserve()
    {
        if (!OperatingSystem.IsWindows())
        {
            return; // other systems do not enforce file locks between handles like this
        }
        var log = new AuditLog(_dir, _time, files: null, _events.Add);
        Assert.True(log.Record("d", "pc.status", true, null, null));
        using (new FileStream(LogPath, FileMode.Open, FileAccess.Read, FileShare.None))
        {
            Assert.True(log.Record("d", "power.lock", true, null, null));
        }
        Assert.Contains(AuditLog.Busy, Assert.Single(_events), StringComparison.Ordinal);
        Assert.True(log.Record("d", "pc.status", true, null, null));
        Assert.Equal(["pc.status", "power.lock", "pc.status"], Types());
    }

    [Fact]
    public void History_without_access_does_not_throw()
    {
        Directory.CreateDirectory(Path.Combine(_dir, "history.log")); // a folder: UnauthorizedAccessException
        Assert.Throws<UnauthorizedAccessException>(() => File.AppendAllText(Path.Combine(_dir, "history.log"), "x"));
        new HistoryStore(_dir, _time).Record("command", "x");
    }

    [Fact]
    public void Begin_of_a_frequent_command_lasts_a_minute_and_not_across_a_clock_set_back()
    {
        var begun = new BeginAuditThrottle(_time);
        Assert.True(begun.NeedsRecord("d", "input.move"));
        Assert.True(begun.NeedsRecord("d", "input.move")); // asking is not recording
        begun.Recorded("d", "input.move");
        Assert.False(begun.NeedsRecord("d", "input.move"));
        Assert.True(begun.NeedsRecord("d", "input.key"));
        Assert.True(begun.NeedsRecord("e", "input.move"));
        _time.Now -= TimeSpan.FromSeconds(1);
        Assert.True(begun.NeedsRecord("d", "input.move"));
        _time.Now += TimeSpan.FromSeconds(61);
        Assert.True(begun.NeedsRecord("d", "input.move"));
    }
}

/// <summary>AUDIT-FULL-1 through the real agent: phone, tray, power, admin.</summary>
public sealed class AuditProtocolTests : IAsyncLifetime
{
    private const Permission All = Permission.Power | Permission.Apps | Permission.Monitoring | Permission.Input | Permission.Screen
        | Permission.Files | Permission.Clipboard | Permission.Rgb | Permission.Automation;

    private readonly FaultyAuditFiles _files = new();
    private readonly ShiftedTimeProvider _time = new();
    private AgentTestHost _host = null!;

    public async Task InitializeAsync() => _host = await AgentTestHost.StartAsync(auditFiles: _files, eventLog: _ => { }, time: _time);

    public async Task DisposeAsync()
    {
        await _host.DisposeAsync();
        AgentTestHost.DeleteDirectory(_host.DataDirectory);
    }

    private async Task<(NexusClient Client, Guid DeviceId, ECDsa Key)> ClientAsync()
    {
        var paired = await _host.PairedClientAsync();
        _host.Services.Devices.SetPermissions(paired.DeviceId, All);
        return paired;
    }

    private List<JsonNode> Lines(string? type = null) =>
        [.. File.ReadAllLines(_host.Services.Audit.FilePath).Where(l => l.Length > 0).Select(l => JsonNode.Parse(l)!)
            .Where(l => type is null || l["type"]!.GetValue<string>() == type)];

    private List<JsonNode> Requests() => AuditCount.Read(_host.Services.Audit.RequestsFilePath);

    private static JsonObject Rule(string json) => new() { ["automation"] = JsonNode.Parse(json) };

    private static JsonObject Move() => new() { ["dx"] = 1, ["dy"] = 1 };

    private Task<JsonObject> AdminAsync(JsonObject request) =>
        _host.Admin.HandleAsync(request, new Nexus.Agent.Admin.AdminConnectionState(), CancellationToken.None);

    [Fact]
    public async Task Nothing_is_done_or_read_without_a_record_and_the_connection_stays()
    {
        await using var tray = await _host.ConnectTrayAsync();
        var notices = 0;
        tray.Handler.ActionPerformed += (_, _) => Interlocked.Increment(ref notices);
        tray.Desktop.Clipboard = "secret";
        var (client, _, key) = await ClientAsync();
        await using var _ = client;
        using var __ = key;
        Assert.True((await client.RequestAsync("screen.start")).IsOk());
        var captures = tray.Desktop.Captures;
        notices = 0;

        _files.Break();
        (string Type, JsonObject Payload)[] requests =
        [
            ("power.shutdown", new JsonObject { ["delaySeconds"] = 60 }),
            ("clipboard.get", []),
            ("files.list", []),
            ("files.read", new JsonObject { ["name"] = "a.txt", ["offset"] = 0, ["length"] = 10 }),
            ("screen.frame", new JsonObject { ["maxWidth"] = 1280, ["quality"] = 60 }),
            ("input.text", new JsonObject { ["text"] = "hi" }),
        ];
        foreach (var (type, payload) in requests)
        {
            var response = await client.RequestAsync(type, payload, confirmed: true);
            Assert.Equal(ErrorCodes.Internal, response.ErrorCode());
            Assert.Contains("нет места для журнала", response["error"]!["message"]!.GetValue<string>(), StringComparison.Ordinal);
            Assert.True((await client.RequestAsync("pc.status")).IsOk());
        }
        Assert.Empty(_host.Power!.Calls);
        Assert.Empty(tray.Desktop.Calls);
        Assert.Empty(tray.Desktop.Input);
        Assert.Equal(captures, tray.Desktop.Captures);
        Assert.Equal(0, notices);

        _files.Full = false;
        _files.OpenError = new UnauthorizedAccessException();
        var denied = await client.RequestAsync("power.lock");
        Assert.Equal(ErrorCodes.Internal, denied.ErrorCode());
        Assert.Contains("не может записать", denied["error"]!["message"]!.GetValue<string>(), StringComparison.Ordinal);

        // Recovery: the action runs and what was missed is listed, once.
        _files.Repair();
        Assert.True((await client.RequestAsync("power.lock")).IsOk());
        Assert.Contains("lock", tray.Desktop.Calls);
        var missed = Assert.Single(Lines(AuditLog.MissedType));
        Assert.Equal(7, missed["count"]!.GetValue<int>());
        Assert.Null(missed["types"]!["pc.status"]);
        Assert.Equal(1, missed["types"]!["power.shutdown"]!.GetValue<int>());
        Assert.Equal(2, Lines("power.lock").Count);
        _host.Services.Audit.Flush(all: true);
        Assert.Equal(6, AuditCount.Of(Requests(), "pc.status"));
    }

    [Fact]
    public async Task Signing_in_state_and_stopping_work_without_a_record()
    {
        await using var tray = await _host.ConnectTrayAsync();
        var (client, deviceId, key) = await ClientAsync();
        await using var _ = client;
        using var __ = key;
        Assert.True((await client.RequestAsync("screen.start")).IsOk());
        var begin = await client.RequestAsync("files.upload.begin", new JsonObject { ["name"] = "a.bin", ["size"] = 10, ["sha256"] = new string('a', 64) });
        Assert.True((await client.RequestAsync("automations.upsert", Rule("""{"id":"slow","name":"Slow","trigger":{"type":"pcStarted"},"actions":[{"type":"wait","seconds":3600},{"type":"lock"}]}"""))).IsOk());
        Assert.True((await client.RequestAsync("automations.run", new JsonObject { ["automationId"] = "slow" })).IsOk());
        Assert.True((await client.RequestAsync("input.button", new JsonObject { ["button"] = "left", ["action"] = "down" })).IsOk());
        _time.Shift(TimeSpan.FromSeconds(61)); // the minute of the "down" record is over

        _files.Break();
        await using var second = await _host.ConnectAsync();
        Assert.True((await second.RequestAsync("system.hello")).IsOk());
        Assert.True((await second.AuthenticateAsync(_host.PcId, deviceId, key, _host.Fingerprint)).IsOk());
        Assert.True((await second.RequestAsync("metrics.snapshot")).IsOk());
        Assert.True((await second.RequestAsync("power.cancel")).IsOk());
        Assert.Contains("Cancel", _host.Power!.Calls);
        Assert.True((await second.RequestAsync("screen.stop")).IsOk());
        Assert.True((await second.RequestAsync("files.upload.cancel", new JsonObject { ["uploadId"] = begin["payload"]!["uploadId"]!.GetValue<string>() })).IsOk());
        Assert.True((await second.RequestAsync("automations.stop", new JsonObject { ["automationId"] = "slow" }))["payload"]!["stopped"]!.GetValue<bool>());
        Assert.Equal(ErrorCodes.Internal, (await second.RequestAsync("input.button", new JsonObject { ["button"] = "left", ["action"] = "down" })).ErrorCode());
        Assert.True((await second.RequestAsync("input.button", new JsonObject { ["button"] = "left", ["action"] = "up" })).IsOk());
        Assert.Equal(2, tray.Desktop.Input.Count); // down before, up after
    }

    [Fact]
    public async Task Full_disk_with_a_reserve_still_acts_and_only_actions_use_it()
    {
        var (client, _, key) = await ClientAsync();
        await using var _ = client;
        using var __ = key;
        var reserve = _host.Services.Audit.FilePath + ".reserve";
        List<string> InReserve() => [.. File.ReadAllLines(reserve).Where(l => l.Length > 0)];

        _host.Services.Pairing.Start();
        _files.Full = true;
        Assert.True((await client.RequestAsync("power.shutdown", new JsonObject { ["delaySeconds"] = 600 }, confirmed: true)).IsOk());
        Assert.Single(_host.Power!.Calls);
        Assert.Empty(Lines("power.shutdown"));
        Assert.Equal(2, InReserve().Count);

        // Strangers, refused commands and pairing never take space from it.
        await using (var stranger = await _host.ConnectAsync())
        {
            Assert.False((await stranger.RequestAsync("power.shutdown", new JsonObject { ["delaySeconds"] = 0 })).IsOk());
            using var newKey = ECDsa.Create(ECCurve.NamedCurves.nistP256);
            Assert.Equal(ErrorCodes.Internal, (await stranger.PairAsync("12345678", "New", newKey)).ErrorCode());
        }
        Assert.Equal(ErrorCodes.ConfirmationRequired, (await client.RequestAsync("power.shutdown", new JsonObject { ["delaySeconds"] = 600 })).ErrorCode());
        Assert.True((await client.RequestAsync("pc.status")).IsOk());
        Assert.Equal(2, InReserve().Count);

        _files.Full = false;
        _host.Services.Audit.Flush(all: false);
        var lines = Lines("power.shutdown");
        Assert.Equal("begin", lines[0]["phase"]!.GetValue<string>());
        Assert.True(lines[1]["ok"]!.GetValue<bool>());
        Assert.Equal(lines[0]["id"]!.GetValue<string>(), lines[1]["id"]!.GetValue<string>());
        Assert.Empty(InReserve());
        Assert.Equal(AuditLog.ReserveBytes, new FileInfo(reserve).Length);
    }

    [Fact]
    public async Task A_failed_result_record_does_not_change_the_answer()
    {
        var (client, _, key) = await ClientAsync();
        await using var _ = client;
        using var __ = key;
        _files.FailText = "\"type\":\"power.shutdown\",\"ok\"";
        Assert.True((await client.RequestAsync("power.shutdown", new JsonObject { ["delaySeconds"] = 600 }, confirmed: true)).IsOk());
        Assert.Single(_host.Power!.Calls);
        Assert.True((await client.RequestAsync("pc.status")).IsOk());
        _host.Services.Audit.Flush(all: false);
        Assert.Equal("begin", Assert.Single(Lines("power.shutdown"))["phase"]!.GetValue<string>());
        Assert.Equal(1, Assert.Single(Lines(AuditLog.MissedType))["types"]!["power.shutdown"]!.GetValue<int>());
    }

    [Fact]
    public async Task A_failed_record_after_a_delayed_action_does_not_break_the_connection()
    {
        var (client, _, key) = await ClientAsync();
        await using var _ = client;
        using var __ = key;
        _files.FailText = ".deferred\",\"ok"; // the line itself, not its mention in audit.missed
        _host.Power!.Next = new Nexus.Core.Power.PowerOutcome(false, ErrorCodes.PowerFailed, "no");
        Assert.True((await client.RequestAsync("power.sleep")).IsOk()); // the PC acts a second after the answer
        Assert.True((await client.RequestAsync("pc.status")).IsOk());
        Assert.Contains("Sleep", _host.Power.Calls);
        _host.Services.Audit.Flush(all: false);
        Assert.Equal(1, Assert.Single(Lines(AuditLog.MissedType))["types"]!["power.sleep.deferred"]!.GetValue<int>());
    }

    [Fact]
    public async Task Frequent_commands_run_to_the_end_of_the_recorded_minute()
    {
        await using var tray = await _host.ConnectTrayAsync();
        var (client, _, key) = await ClientAsync();
        await using var _ = client;
        using var __ = key;
        for (var i = 0; i < 5; i++)
        {
            Assert.True((await client.RequestAsync("input.move", Move())).IsOk());
        }
        Assert.Single(Lines("input.move"), l => l["phase"] is not null);
        Assert.Single(Lines("input.move"), l => l["ok"]?.GetValue<bool>() == true);

        _files.Break();
        Assert.True((await client.RequestAsync("input.move", Move())).IsOk());
        Assert.Equal(6, tray.Desktop.Input.Count);
        _time.Shift(TimeSpan.FromSeconds(61));
        Assert.Equal(ErrorCodes.Internal, (await client.RequestAsync("input.move", Move())).ErrorCode());
        Assert.Equal(ErrorCodes.Internal, (await client.RequestAsync("input.move", Move())).ErrorCode()); // a failed begin leaves no mark
        Assert.Equal(6, tray.Desktop.Input.Count);
        _files.Repair();
        Assert.True((await client.RequestAsync("input.move", Move())).IsOk());
        Assert.Equal(2, Lines("input.move").Count(l => l["phase"] is not null));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Scheduled_rule_is_recorded_and_runs_even_if_it_cannot_be(bool broken)
    {
        await using var tray = await _host.ConnectTrayAsync();
        var (client, deviceId, key) = await ClientAsync();
        await using var _ = client;
        using var __ = key;
        // The rule is for this minute of today: near midnight the test starts the next day first.
        var untilMidnight = TimeSpan.FromDays(1) - TimeZoneInfo.ConvertTime(_time.GetUtcNow(), TimeZoneInfo.Local).TimeOfDay;
        if (untilMidnight < TimeSpan.FromMinutes(2))
        {
            _time.Shift(untilMidnight + TimeSpan.FromSeconds(5));
        }
        var now = TimeZoneInfo.ConvertTime(_time.GetUtcNow(), TimeZoneInfo.Local).ToString("HH:mm", System.Globalization.CultureInfo.InvariantCulture);
        if (broken)
        {
            _files.FailText = AuditLog.TriggeredType + "\",\"ok"; // the rule itself can still be saved
        }
        Assert.True((await client.RequestAsync("automations.upsert", Rule($$"""{"id":"night","name":"Secret name","trigger":{"type":"time","time":"{{now}}"},"actions":[{"type":"lock"}]}"""))).IsOk());
        _host.Services.Automations!.Tick();
        await AgentIntegrationTests.WaitUntil(() => tray.Desktop.Calls.Contains("lock"));
        await _host.Services.Automations.IdleAsync().WaitAsync(TimeSpan.FromSeconds(10));
        _host.Services.Audit.Flush(all: false);
        if (broken)
        {
            Assert.Empty(Lines(AuditLog.TriggeredType));
            Assert.Equal(1, Assert.Single(Lines(AuditLog.MissedType))["types"]![AuditLog.TriggeredType]!.GetValue<int>());
            return;
        }
        var line = Assert.Single(Lines(AuditLog.TriggeredType));
        Assert.Equal(deviceId.ToString("D"), line["device"]!.GetValue<string>());
        Assert.Equal("night", line["automationId"]!.GetValue<string>());
        Assert.Equal("time", line["reason"]!.GetValue<string>());
        Assert.DoesNotContain("Secret", line.ToJsonString(), StringComparison.Ordinal);
    }

    private string Raw(string type, string payload) =>
        $$"""{"v":1,"id":"{{Guid.NewGuid():D}}","kind":"request","type":"{{type}}","ts":"{{_time.GetUtcNow():yyyy-MM-ddTHH:mm:ss.fffZ}}","payload":{{payload}}}""";

    [Fact]
    public async Task Invalid_text_before_signing_in_is_answered_and_recorded()
    {
        await using var client = await _host.ConnectAsync();
        (string Json, string Code, string Type)[] messages =
        [
            ("""{"type":"\ud800"}""", ErrorCodes.Malformed, "?"),
            ("""{"\ud800":1}""", ErrorCodes.Malformed, "?"),
            (Raw("""\ud800""", "{}"), ErrorCodes.Malformed, "?"),
            (Raw("pair.request", """{"code":"\ud800","deviceName":"x","publicKey":"AAAA"}"""), ErrorCodes.InvalidPayload, "pair.request"),
            (Raw("auth.begin", """{"\ud800":"x"}"""), ErrorCodes.InvalidPayload, "auth.begin"),
        ];
        foreach (var (json, code, type) in messages)
        {
            var response = await client.SendRawAsync(json);
            Assert.False(response.IsOk());
            Assert.Equal(code, response.ErrorCode());
            Assert.True((await client.RequestAsync("system.hello")).IsOk());
        }
        _host.Services.Audit.Flush(all: true);
        foreach (var same in messages.GroupBy(m => (m.Type, m.Code)))
        {
            Assert.Equal(same.Count(), AuditCount.Of(Requests().Where(l => !l["ok"]!.GetValue<bool>()), same.Key.Type, same.Key.Code));
        }
        Assert.Equal(messages.Length, AuditCount.Of(Requests().Where(l => !l["ok"]!.GetValue<bool>())));
    }

    [Fact]
    public async Task Invalid_text_in_a_command_does_nothing_and_keeps_the_connection()
    {
        await using var tray = await _host.ConnectTrayAsync();
        var (client, _, key) = await ClientAsync();
        await using var _ = client;
        using var __ = key;
        Assert.Equal(ErrorCodes.InvalidPayload, (await client.SendRawAsync(Raw("apps.launch", """{"appId":"\ud800"}"""))).ErrorCode());
        Assert.Empty(tray.Desktop.Calls);
        Assert.Equal(ErrorCodes.InvalidPayload, Assert.Single(Requests(), l => l["type"]!.GetValue<string>() == "apps.launch")["error"]!.GetValue<string>());
        Assert.True((await client.RequestAsync("pc.status")).IsOk());
    }

    [Fact]
    public async Task Missed_refusal_of_a_stranger_is_not_counted_as_the_command()
    {
        var (client, _, key) = await ClientAsync();
        await using var _ = client;
        using var __ = key;
        await using var stranger = await _host.ConnectAsync();
        _files.Break();
        Assert.Equal(ErrorCodes.AuthRequired, (await stranger.RequestAsync("power.shutdown", new JsonObject { ["delaySeconds"] = 0 })).ErrorCode());
        Assert.Equal(ErrorCodes.Internal, (await client.RequestAsync("power.lock")).ErrorCode());
        _files.Repair();
        _host.Services.Audit.Flush(all: true);
        Assert.Equal(1, AuditCount.Of(Requests(), "power.shutdown", ErrorCodes.AuthRequired));
        Assert.Equal("""{"power.lock":1}""", Assert.Single(Lines(AuditLog.MissedType))["types"]!.ToJsonString());
    }

    [Fact]
    public async Task Failures_of_frequent_commands_do_not_use_the_reserve()
    {
        await using var tray = await _host.ConnectTrayAsync();
        var (client, _, key) = await ClientAsync();
        await using var _ = client;
        using var __ = key;
        Task<JsonObject> Chunk() => client.RequestAsync("files.upload.chunk",
            new JsonObject { ["uploadId"] = Guid.NewGuid().ToString("D"), ["offset"] = 0, ["data"] = "AAAA" });

        _files.Full = true;
        for (var i = 0; i < 5; i++)
        {
            Assert.Equal(ErrorCodes.FilesUploadNotFound, (await Chunk()).ErrorCode());
        }
        var line = JsonNode.Parse(Assert.Single(File.ReadAllLines(_host.Services.Audit.FilePath + ".reserve"), l => l.Length > 0))!;
        Assert.Equal("files.upload.chunk", line["type"]!.GetValue<string>());
        Assert.Equal("begin", line["phase"]!.GetValue<string>());

        _files.Break();
        _time.Shift(TimeSpan.FromSeconds(61));
        Assert.Equal(ErrorCodes.Internal, (await Chunk()).ErrorCode());
    }

    [Fact]
    public async Task Failed_save_of_an_assigned_owner_leaves_no_path_in_the_log()
    {
        var (client, former, key) = await ClientAsync();
        await using var _ = client;
        using var __ = key;
        Assert.True((await client.RequestAsync("automations.upsert", Rule("""{"id":"night","name":"Night","trigger":{"type":"time","time":"23:00"},"actions":[{"type":"lock"}]}"""))).IsOk());
        Assert.True((await AdminAsync(new JsonObject { ["op"] = "devices.revoke", ["deviceId"] = former.ToString("D") })).IsOk());
        var (heir, heirId, heirKey) = await ClientAsync();
        await using var ___ = heir;
        using var ____ = heirKey;

        Directory.CreateDirectory(Path.Combine(_host.DataDirectory, "automations.json.tmp")); // a folder where the new file is written
        var refused = await AdminAsync(new JsonObject
        {
            ["op"] = "automations.assign", ["automationId"] = "night", ["deviceId"] = heirId.ToString("D"),
            ["fingerprint"] = DeviceCrypto.DeviceKeyFingerprint(heirKey.ExportSubjectPublicKeyInfo()),
        });
        Assert.False(refused.IsOk());
        Assert.Contains("could not save automations.json: access denied", refused["error"]!.GetValue<string>(), StringComparison.Ordinal);
        Assert.DoesNotContain(".tmp", refused.ToJsonString(), StringComparison.Ordinal);
        Assert.Equal("could not save automations.json: access denied",
            Assert.Single(Lines(AuditLog.AssignType), l => l["phase"] is null)["error"]!.GetValue<string>());
        Assert.Equal(former, Guid.Parse(_host.Services.Automations!.Find("night")!.CreatedBy!));
    }

    [Fact]
    public async Task Owner_is_not_assigned_without_a_record()
    {
        var (client, former, key) = await ClientAsync();
        await using var _ = client;
        using var __ = key;
        Assert.True((await client.RequestAsync("automations.upsert", Rule("""{"id":"night","name":"Night","trigger":{"type":"time","time":"23:00"},"actions":[{"type":"lock"}]}"""))).IsOk());
        Assert.True((await AdminAsync(new JsonObject { ["op"] = "devices.revoke", ["deviceId"] = former.ToString("D") })).IsOk());
        var (heir, heirId, heirKey) = await ClientAsync();
        await using var ___ = heir;
        using var ____ = heirKey;
        var assign = new JsonObject
        {
            ["op"] = "automations.assign", ["automationId"] = "night", ["deviceId"] = heirId.ToString("D"),
            ["fingerprint"] = DeviceCrypto.DeviceKeyFingerprint(heirKey.ExportSubjectPublicKeyInfo()),
        };

        _files.Break();
        var refused = await AdminAsync(assign.DeepClone().AsObject());
        Assert.False(refused.IsOk());
        Assert.Contains("the audit log cannot be written", refused["error"]!.GetValue<string>(), StringComparison.Ordinal);
        Assert.Equal(former, Guid.Parse(_host.Services.Automations!.Find("night")!.CreatedBy!));

        _files.Repair();
        _files.FailText = "\"formerOwner\""; // only the result line
        Assert.True((await AdminAsync(assign)).IsOk());
        Assert.Equal(heirId, Guid.Parse(_host.Services.Automations.Find("night")!.CreatedBy!));
    }
}

/// <summary>The service starts when neither audit.log nor its reserve can be opened (folders are in their place).</summary>
public sealed class AuditStartTests : IDisposable
{
    private readonly string _dir = Path.Combine(Path.GetTempPath(), "nexus-auditstart-" + Guid.NewGuid().ToString("N"));
    private readonly List<string> _events = [];

    public AuditStartTests()
    {
        AgentTestHost.CreateDataDirectory(_dir);
        Directory.CreateDirectory(Path.Combine(_dir, "audit.log"));
        Directory.CreateDirectory(Path.Combine(_dir, "audit.log.reserve"));
    }

    public void Dispose() => AgentTestHost.DeleteDirectory(_dir);

    [Fact]
    public async Task Normal_mode()
    {
        await using var host = await AgentTestHost.StartAsync(_dir, eventLog: _events.Add);
        await using var client = await host.ConnectAsync();
        Assert.True((await client.RequestAsync("system.hello")).IsOk());
        Assert.Contains(AuditLog.AccessDenied, Assert.Single(_events), StringComparison.Ordinal);
        // Pairing is an action: refused, and the connection stays.
        host.Services.Pairing.Start();
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        Assert.Equal(ErrorCodes.Internal, (await client.PairAsync("12345678", "New", key)).ErrorCode());
        Assert.True((await client.RequestAsync("system.hello")).IsOk());
    }

    [Fact]
    public async Task Without_the_pc_key()
    {
        var host = AgentHost.Build([], new AgentHostOptions
        {
            DataDirectory = _dir,
            Port = 0,
            BindAddresses = [IPAddress.Loopback],
            Power = new FakePowerController(),
            EnableAdminPipe = false,
            EnableSessionPipe = false,
            MetricsSource = new FakeMetricsSource(),
            OpenRgbExecutable = null,
            OpenRgbPort = 1,
            DeviceKeyFactory = () => throw new IOException("no key"),
            DeviceKeyPauses = [],
            EventLog = _events.Add,
        });
        await host.StartAsync();
        try
        {
            Assert.NotNull(host.Services.GetService<LocalServices>());
            // Services stop in the reverse order: AuditLoop must be older than whatever still writes while stopping.
            var hosted = host.Services.GetServices<IHostedService>().ToList();
            var loop = hosted.FindIndex(s => s is AuditLoop);
            Assert.InRange(loop, 0, hosted.FindIndex(s => s is AutomationService) - 1);
            Assert.Equal(2, _events.Count);
            Assert.Contains(_events, e => e.Contains(AuditLog.AccessDenied, StringComparison.Ordinal));
            Assert.Contains(_events, e => e.Contains("protection key", StringComparison.Ordinal));
        }
        finally
        {
            await host.StopAsync();
            await AgentTestHost.DisposeHostAsync(host);
        }
    }
}
