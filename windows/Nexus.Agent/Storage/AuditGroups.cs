namespace Nexus.Agent.Storage;

/// <summary>Events with the same key are one group: the first is a line of its own, the others are only counted.</summary>
internal readonly record struct AuditKey(string? Device, string? Remote, string Type, bool Ok, string? Error, string? AutomationId = null);

/// <summary>
/// AUDIT-ROT-1: counts repeated events so that no stream of requests can push older lines out of a log. The memory is
/// bounded: beyond the limit of keys events are counted in "*" lines, which keep the device and the result and lose the
/// type and the address; when those places are taken too, the device and the error are lost as well.
/// Not thread-safe: <see cref="AuditLog"/> calls it under its lock.
/// </summary>
internal sealed class AuditGroups(int limit, int perDevice = int.MaxValue)
{
    public static readonly TimeSpan Window = TimeSpan.FromMinutes(10);
    public const string OverflowType = "*";

    /// <summary>Places for "*" lines, one for each device and result; beyond them only ok is told apart.</summary>
    internal const int MaxOverflow = 64;

    private readonly Dictionary<AuditKey, Group> _groups = [];
    private readonly Dictionary<AuditKey, Group> _overflow = [];
    private DateTimeOffset? _start;

    public int Count => _groups.Count + _overflow.Count;

    /// <summary>The window runs from the first event for all keys together. A clock set back ends it.</summary>
    public bool IsExpired(DateTimeOffset now) => _start is { } start && (now < start || now - start >= Window);

    /// <param name="key">Which events are the same.</param>
    /// <param name="fields">The line of this event; repeated in the summary.</param>
    /// <param name="now">The time of the event.</param>
    /// <returns>The new group if this event needs a line of its own; null if it was counted.</returns>
    public Group? Add(AuditKey key, Dictionary<string, object?> fields, DateTimeOffset now)
    {
        _start ??= now;
        if (_groups.TryGetValue(key, out var group))
        {
            group.CountEvent(now);
            return null;
        }
        if (_groups.Count < limit && (perDevice == int.MaxValue || _groups.Keys.Count(k => k.Device == key.Device) < perDevice))
        {
            return _groups[key] = new Group(fields);
        }
        var rest = new AuditKey(key.Device, null, OverflowType, key.Ok, key.Error);
        if (!_overflow.TryGetValue(rest, out var overflow))
        {
            if (_overflow.Count >= MaxOverflow - 2) // two places are left for "*" itself
            {
                rest = rest with { Device = null, Error = OverflowType };
            }
            if (!_overflow.TryGetValue(rest, out overflow))
            {
                overflow = _overflow[rest] = new Group(AuditLog.Result(now, rest.Device, OverflowType, rest.Ok, rest.Error, null));
            }
        }
        overflow.CountEvent(now);
        return null;
    }

    /// <summary>One summary line for each group with events that have no line of their own.</summary>
    public IEnumerable<byte[]> Summaries(DateTimeOffset now) =>
        _groups.Values.Concat(_overflow.Values).Where(g => g.Repeated > 0).Select(g => g.Summary(now));

    /// <summary>Only after the summaries were really written.</summary>
    public void Clear()
    {
        _groups.Clear();
        _overflow.Clear();
        _start = null;
    }

    internal sealed class Group(Dictionary<string, object?> fields)
    {
        private DateTimeOffset _from;
        private DateTimeOffset _to;

        /// <summary>Events without a line of their own.</summary>
        public long Repeated { get; private set; }

        public void CountEvent(DateTimeOffset now)
        {
            _from = Repeated == 0 || now < _from ? now : _from;
            _to = Repeated == 0 || now > _to ? now : _to;
            Repeated++;
        }

        public byte[] Summary(DateTimeOffset now)
        {
            var line = new Dictionary<string, object?>();
            foreach (var (name, value) in fields)
            {
                if (name != "id") // it belongs to the first event only
                {
                    line[name] = name == "ts" ? now : value;
                }
            }
            line["repeated"] = Repeated;
            line["from"] = _from;
            line["to"] = _to;
            return AuditLog.ToLine(line);
        }
    }
}
