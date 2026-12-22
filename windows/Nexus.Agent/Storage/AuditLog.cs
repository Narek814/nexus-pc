using System.Text.Json;
using Nexus.Core.Files;
using Nexus.Core.Protocol;

namespace Nexus.Agent.Storage;

/// <summary>
/// Append-only JSON-lines log of every request (SECURITY.md §3.10). Records who, what and the
/// result, never payload contents. Rotates at 5 MB, keeping one previous file.
/// </summary>
/// <remarks>
/// AUDIT-FULL-1: no public member throws on a disk error; each reports whether the line was written.
/// When audit.log cannot be written, lines go over audit.log.reserve, a file of line feeds whose space was
/// allocated in advance. The next successful write to audit.log moves them there, in order, together with
/// one "audit.missed" line for whatever could not be written anywhere. A crash between the two steps can
/// repeat lines, never lose them.
/// </remarks>
internal sealed class AuditLog
{
    public const int ReserveBytes = 1024 * 1024;

    // Causes written to "audit.missed" and to the Windows event log: never paths or exception texts.
    public const string NoSpace = "audit.noSpace";
    public const string Busy = "audit.busy";
    public const string AccessDenied = "audit.accessDenied";
    public const string IoError = "audit.ioError";

    public const string MissedType = "audit.missed";
    /// <summary>The key in the "types" of "audit.missed" for requests refused by the validator.</summary>
    public const string RefusedKey = "refused";
    public const string TriggeredType = "automation.triggered";
    public const string AssignType = "automations.assign";

    internal const long MaxBytes = 5 * 1024 * 1024;
    /// <summary>How far audit.log may grow while it cannot be rotated.</summary>
    internal const long HardMaxBytes = 10 * 1024 * 1024;
    private static readonly TimeSpan ReportInterval = TimeSpan.FromMinutes(10);
    private static readonly TimeSpan ReserveRetry = TimeSpan.FromMinutes(1);
    private const byte Filler = (byte)'\n';

    /// <summary>
    /// Types the agent writes itself: like the catalog, counted in "audit.missed" under their own name; any other type
    /// is counted as "?". A request the validator refused is counted as <see cref="RefusedKey"/>, whatever type it claimed.
    /// </summary>
    private static readonly HashSet<string> InternalTypes = new(StringComparer.Ordinal)
    {
        "power.shutdown.deferred", "power.restart.deferred", "power.sleep.deferred", TriggeredType, AssignType,
        "device.key", "device.keyUnavailable", "device.keyRetry", "pcId.migrated", "pcId.keyReplaced",
        "entitlement.file", "account.file", "account.login.start", "account.login", "account.unlink", "account.token",
    };

    private readonly string _path;
    private readonly string _reservePath;
    private readonly TimeProvider _time;
    private readonly IAuditFiles _files;
    private readonly Action<string>? _report;
    private readonly Lock _lock = new();

    // All below under _lock.
    private readonly List<byte> _pending = []; // the lines now in the reserve
    private bool _reserveLoaded;
    private bool _reserveReady;
    private int _used;      // the reserve holds lines in [0, _used)
    private int _garbageTo; // [_used, _garbageTo) must be filled again before the reserve is used
    private DateTimeOffset? _reserveTried;
    private string? _fault; // why audit.log cannot be written; null outside a series of failures
    private bool _reported;
    private DateTimeOffset? _lastReport;
    private int _missed;
    private DateTimeOffset _missedFrom;
    private DateTimeOffset _missedTo;
    private string _missedCause = IoError;
    private readonly SortedDictionary<string, int> _missedTypes = new(StringComparer.Ordinal);

    /// <param name="dataDirectory">The agent's data folder.</param>
    /// <param name="time">Clock for the lines.</param>
    /// <param name="files">Replaced only by tests; null = the real files.</param>
    /// <param name="report">Called once per series of failures, outside the lock; null = nowhere.</param>
    public AuditLog(string dataDirectory, TimeProvider time, IAuditFiles? files = null, Action<string>? report = null)
    {
        _path = Path.Combine(dataDirectory, "audit.log");
        _reservePath = _path + ".reserve";
        _time = time;
        _files = files ?? new AuditFiles();
        _report = report;
        string? toReport = null;
        lock (_lock)
        {
            PrepareReserve();
            if (_pending.Count > 0 && TryMain([]) is { } cause)
            {
                toReport = Failed(cause); // the lines of the previous run stay in the reserve
            }
        }
        Report(toReport);
    }

    public string FilePath => _path;

    /// <summary>audit.log cannot be written now because the disk is full.</summary>
    public bool IsOutOfSpace
    {
        get
        {
            lock (_lock)
            {
                return _fault == NoSpace;
            }
        }
    }

    /// <summary>The line that must exist before an action runs. False: not written, so the action must not run.</summary>
    public bool TryBegin(string? deviceId, string type, Guid? requestId, string? remote, bool useReserve = true)
    {
        var line = new Dictionary<string, object?>
        {
            ["ts"] = _time.GetUtcNow(),
            ["device"] = deviceId,
            ["type"] = Cap(type),
            ["phase"] = "begin",
        };
        AddId(line, requestId);
        line["remote"] = remote;
        return Append(line, type, useReserve);
    }

    /// <param name="refused">The validator refused the request: if the line is missed, the type the client claimed is not counted.</param>
    public bool Record(string? deviceId, string type, bool ok, string? error, string? remote, Guid? requestId = null, bool useReserve = true, bool refused = false)
    {
        // `type` may come from an unauthenticated client: cap it so the log cannot be bloated.
        var line = Result(deviceId, Cap(type), ok, error, remote);
        AddId(line, requestId);
        return Append(line, refused ? RefusedKey : type, useReserve);
    }

    /// <summary>An administrator giving an ownerless automation to a device: also which rule and whose it was.</summary>
    public bool RecordAutomationAssign(string deviceId, string automationId, string? formerOwner, bool ok, string? error, Guid? requestId = null)
    {
        var line = Result(deviceId, AssignType, ok, error, "admin");
        line["automationId"] = Cap(automationId);
        line["formerOwner"] = formerOwner is null ? null : Cap(formerOwner);
        AddId(line, requestId);
        return Append(line, AssignType, useReserve: true);
    }

    /// <summary>A trigger (not a phone) started a rule. <paramref name="reason"/> is one of the fixed trigger names.</summary>
    public bool RecordAutomationTriggered(string? deviceId, string automationId, string reason)
    {
        var line = Result(deviceId, TriggeredType, ok: true, error: null, remote: null);
        line["automationId"] = Cap(automationId);
        line["reason"] = reason;
        return Append(line, TriggeredType, useReserve: true);
    }

    private Dictionary<string, object?> Result(string? deviceId, string type, bool ok, string? error, string? remote) => new()
    {
        ["ts"] = _time.GetUtcNow(),
        ["device"] = deviceId,
        ["type"] = type,
        ["ok"] = ok,
        ["error"] = error,
        ["remote"] = remote,
    };

    private static void AddId(Dictionary<string, object?> line, Guid? requestId)
    {
        if (requestId is { } id)
        {
            line["id"] = id;
        }
    }

    private static string Cap(string text) => text.Length > 64 ? text[..64] : text;

    private static byte[] ToLine(Dictionary<string, object?> fields) => [.. JsonSerializer.SerializeToUtf8Bytes(fields), Filler];

    /// <param name="countAs">The type (or <see cref="RefusedKey"/>) under which a missed line is counted.</param>
    private bool Append(Dictionary<string, object?> fields, string countAs, bool useReserve)
    {
        var line = ToLine(fields);
        string? toReport = null;
        bool written;
        lock (_lock)
        {
            if (TryMain(line) is { } cause)
            {
                toReport = Failed(cause);
                written = useReserve && TryReserve(line);
                if (!written)
                {
                    Missed(countAs, cause);
                }
            }
            else
            {
                written = true;
                RestoreReserve();
            }
        }
        Report(toReport);
        return written;
    }

    /// <summary>
    /// Writes to audit.log in one block: what waits in the reserve, then "audit.missed", then <paramref name="line"/>.
    /// </summary>
    /// <returns>Null when written, otherwise the cause.</returns>
    private string? TryMain(byte[] line)
    {
        try
        {
            byte[] block = [.. _pending, .. _missed > 0 ? MissedLine() : [], .. line];
            Rotate(block.Length);
            // On the disk before the reserve is cleared.
            AppendBlock(block, durable: _pending.Count > 0);
        }
        catch (Exception ex) when (IsFileError(ex))
        {
            return CauseOf(ex);
        }

        _missed = 0;
        _missedTypes.Clear();
        _pending.Clear();
        _garbageTo = Math.Max(_garbageTo, _used);
        _used = 0;
        CleanReserve();
        if (_fault is not null)
        {
            _fault = null;
            _reported = false;
            _reserveTried = null; // the disk works again: the reserve is worth another try
        }
        return null;
    }

    private void Rotate(long blockLength)
    {
        var length = _files.Length(_path);
        if (length <= MaxBytes)
        {
            return;
        }
        try
        {
            _files.Move(_path, _path + ".1");
        }
        catch (Exception ex) when (IsFileError(ex) && length + blockLength < HardMaxBytes)
        {
            // Keep writing to the current file; it is rotated once that is possible again.
        }
    }

    private void AppendBlock(byte[] block, bool durable)
    {
        using var stream = _files.Open(_path);
        var before = stream.Length;
        if (before > 0)
        {
            stream.Position = before - 1;
            if (stream.ReadByte() != Filler)
            {
                block = [Filler, .. block]; // a line cut by a power loss stays a line of its own
            }
        }
        stream.Position = before;
        try
        {
            stream.Write(block);
            if (durable)
            {
                stream.Flush(flushToDisk: true);
            }
        }
        catch (Exception ex) when (IsFileError(ex))
        {
            try
            {
                stream.SetLength(before);
            }
            catch (Exception again) when (IsFileError(again))
            {
                // The next write starts on a new line.
            }
            throw;
        }
    }

    /// <summary>Overwrites line feeds of the reserve, never growing the file.</summary>
    private bool TryReserve(byte[] line)
    {
        if (!_reserveReady || _used + line.Length > ReserveBytes || !CleanReserve())
        {
            return false;
        }
        try
        {
            using var stream = _files.Open(_reservePath);
            if (stream.Length != ReserveBytes)
            {
                _reserveReady = false; // changed from outside: its space is no longer ours
                return false;
            }
            _garbageTo = _used + line.Length; // until the whole line is known to be there
            stream.Position = _used;
            stream.Write(line);
            stream.Flush(flushToDisk: true);
        }
        catch (Exception ex) when (IsFileError(ex))
        {
            CleanReserve();
            return false;
        }
        _pending.AddRange(line);
        _used += line.Length;
        return true;
    }

    /// <summary>Fills [_used, _garbageTo) with line feeds again. On failure it stays marked and is tried later.</summary>
    private bool CleanReserve()
    {
        if (_garbageTo <= _used)
        {
            return true;
        }
        try
        {
            using var stream = _files.Open(_reservePath);
            var to = (int)Math.Min(_garbageTo, stream.Length);
            if (to > _used)
            {
                stream.Position = _used;
                stream.Write(Fill(to - _used));
            }
            _garbageTo = 0;
            return true;
        }
        catch (Exception ex) when (IsFileError(ex))
        {
            return false;
        }
    }

    /// <summary>After a successful write: creates the reserve that could not be created before.</summary>
    private void RestoreReserve()
    {
        var now = _time.GetUtcNow();
        if (_reserveReady || (_reserveTried is { } tried && now >= tried && now - tried < ReserveRetry))
        {
            return;
        }
        _reserveTried = now;
        PrepareReserve();
        if (_pending.Count > 0)
        {
            // Lines of a previous run in a reserve that could not be read at start. If this fails they stay there.
            _ = TryMain([]);
        }
    }

    /// <summary>
    /// Reads what a previous run left in the reserve (once) and makes the file exactly <see cref="ReserveBytes"/>
    /// of real data. A failure is not an error by itself: it is tried again after a successful write to audit.log.
    /// </summary>
    private void PrepareReserve()
    {
        try
        {
            using var stream = _files.Open(_reservePath);
            var length = stream.Length;
            if (!_reserveLoaded)
            {
                var data = new byte[Math.Min(length, ReserveBytes)];
                stream.ReadExactly(data);
                Load(data);
                _reserveLoaded = true;
            }
            if (length > ReserveBytes)
            {
                stream.SetLength(ReserveBytes);
            }
            else if (length < ReserveBytes)
            {
                try
                {
                    // Real bytes, not SetLength: the space must belong to the file.
                    stream.Position = length;
                    stream.Write(Fill(ReserveBytes - (int)length));
                    stream.Flush(flushToDisk: true);
                }
                catch (Exception ex) when (IsFileError(ex))
                {
                    stream.SetLength(length); // give the last free bytes back
                    throw;
                }
            }
            _reserveReady = true;
        }
        catch (Exception ex) when (IsFileError(ex))
        {
        }
    }

    private void Load(byte[] data)
    {
        var start = 0;
        for (var i = 0; i <= data.Length; i++)
        {
            if (i < data.Length && data[i] != Filler)
            {
                continue;
            }
            if (i > start)
            {
                _pending.AddRange(data[start..i]);
                _pending.Add(Filler);
                _used = Math.Min(i + 1, ReserveBytes);
            }
            start = i + 1;
        }
    }

    private static byte[] Fill(int length)
    {
        var fill = new byte[length];
        Array.Fill(fill, Filler);
        return fill;
    }

    private void Missed(string countAs, string cause)
    {
        var now = _time.GetUtcNow();
        if (_missed++ == 0)
        {
            _missedFrom = now;
            _missedCause = cause;
        }
        _missedTo = now;
        var known = countAs == RefusedKey || CommandCatalog.V1.TryGet(countAs, out _) || InternalTypes.Contains(countAs) ? countAs : "?";
        _missedTypes[known] = _missedTypes.GetValueOrDefault(known) + 1;
    }

    private byte[] MissedLine() => ToLine(new Dictionary<string, object?>
    {
        ["ts"] = _time.GetUtcNow(),
        ["type"] = MissedType,
        ["ok"] = false,
        ["count"] = _missed,
        ["from"] = _missedFrom,
        ["to"] = _missedTo,
        ["error"] = _missedCause,
        ["types"] = _missedTypes,
    });

    /// <returns>The text for the event log if this series still has to be reported.</returns>
    private string? Failed(string cause)
    {
        _fault = cause;
        var now = _time.GetUtcNow();
        if (_reported || (_lastReport is { } last && now >= last && now - last < ReportInterval))
        {
            return null;
        }
        _reported = true;
        _lastReport = now;
        var (why, advice) = cause switch
        {
            NoSpace => ("the disk is full", "Free up space on the disk that holds the Nexus PC data folder."),
            Busy => ("another program keeps the file open", "Close the program that has audit.log open."),
            AccessDenied => ("access to the file was denied", "Check the data folder: \"Nexus.Agent.exe datadir check\" in a command prompt run as administrator."),
            _ => ("the disk reported an error", "Check the disk that holds the Nexus PC data folder."),
        };
        return $"Nexus PC: the action log audit.log cannot be written: {why} ({cause}). "
            + "Actions from phones keep working while the space reserved for the log lasts, then they are refused; "
            + "viewing the PC state and cancelling a shutdown keep working. "
            + advice + " Nexus PC continues by itself once the log can be written.";
    }

    private void Report(string? text)
    {
        if (text is null || _report is null)
        {
            return;
        }
        try
        {
            _report(text);
        }
#pragma warning disable CA1031 // A failing event log must not break a command.
        catch (Exception)
#pragma warning restore CA1031
        {
        }
    }

    private static bool IsFileError(Exception ex) => ex is IOException or UnauthorizedAccessException;

    internal static string CauseOf(Exception ex) => ex switch
    {
        UnauthorizedAccessException => AccessDenied,
        _ when DiskErrors.IsNoSpace(ex) => NoSpace,
        { HResult: unchecked((int)0x80070020) or unchecked((int)0x80070021) } => Busy, // sharing or lock violation
        _ => IoError,
    };
}

/// <summary>The file operations of <see cref="AuditLog"/>; tests replace them to fail like a full disk.</summary>
internal interface IAuditFiles
{
    /// <summary>0 if there is no such file.</summary>
    long Length(string path);

    /// <summary>Opens for reading and writing, unbuffered, creating the file if needed. The log never keeps it open.</summary>
    FileStream Open(string path);

    void Move(string from, string to);
}

internal sealed class AuditFiles : IAuditFiles
{
    public long Length(string path) => new FileInfo(path) is { Exists: true } info ? info.Length : 0;

    public FileStream Open(string path) => new(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.Read, bufferSize: 0);

    public void Move(string from, string to) => File.Move(from, to, overwrite: true);
}
