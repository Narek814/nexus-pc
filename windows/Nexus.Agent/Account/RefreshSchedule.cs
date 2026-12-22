using Nexus.Core.Entitlements;

namespace Nexus.Agent.Account;

/// <summary>
/// When the service asks the account server for a new token of rights by itself. No clock and no I/O: the time and the
/// random numbers come from outside. A request is due when the pause after the previous one is over and the token in
/// force is old, missing or from the future (the clock was set back), or a vanished Pro has to be checked again.
/// </summary>
internal sealed class RefreshSchedule
{
    public static readonly TimeSpan MinPeriod = TimeSpan.FromHours(10);
    public static readonly TimeSpan MaxPeriod = TimeSpan.FromHours(14);
    public static readonly TimeSpan MinStartPause = TimeSpan.FromMinutes(1);
    public static readonly TimeSpan MaxStartPause = TimeSpan.FromMinutes(3);
    public static readonly TimeSpan SignedOutPause = TimeSpan.FromHours(1);
    public static readonly TimeSpan ClockSetBack = TimeSpan.FromMinutes(5);
    public static readonly TimeSpan MinRateLimitPause = TimeSpan.FromSeconds(60);
    public static readonly TimeSpan MaxRateLimitExtra = TimeSpan.FromMinutes(10);
    public static readonly TimeSpan MissingProPause = TimeSpan.FromMinutes(60);
    public const int MaxMissingProChecks = 3;
    private const double Spread = 0.2;

    private static readonly TimeSpan[] OfflinePauses =
        [TimeSpan.FromMinutes(1), TimeSpan.FromMinutes(5), TimeSpan.FromMinutes(15), TimeSpan.FromMinutes(60)];

    private readonly Func<double> _random;
    private DateTimeOffset _pauseFrom;
    private DateTimeOffset _pauseUntil;
    private TimeSpan _period;
    private int _failures;
    private int _missingProChecks; // checks of a vanished Pro scheduled in a row
    private bool _checkMissingPro;

    /// <param name="random">Uniform in [0, 1).</param>
    public RefreshSchedule(DateTimeOffset now, Func<double>? random = null)
    {
        _random = random ?? Random.Shared.NextDouble;
        _period = NextPeriod();
        Pause(now, Between(MinStartPause, MaxStartPause));
    }

    /// <param name="issuedAt"><see cref="EntitlementTracker.IssuedAt"/>.</param>
    public bool IsDue(DateTimeOffset now, DateTimeOffset? issuedAt)
    {
        // Before the start of the pause: the clock was set back, its end says nothing any more.
        if (now >= _pauseFrom && now < _pauseUntil)
        {
            return false;
        }
        return _checkMissingPro || issuedAt is not { } issued || now < issued - ClockSetBack || now >= issued + _period;
    }

    /// <summary>The request ended at <paramref name="now"/>; the plan before it and after it.</summary>
    public void Report(DateTimeOffset now, RefreshResult result, EntitlementStatus before, EntitlementStatus after)
    {
        ArgumentNullException.ThrowIfNull(before);
        ArgumentNullException.ThrowIfNull(after);
        if (result.Outcome == RefreshOutcome.Offline)
        {
            Pause(now, Spreaded(OfflinePauses[Math.Min(_failures, OfflinePauses.Length - 1)]));
            _failures++;
            return; // no answer: the period and a pending check of a vanished Pro stay
        }
        _failures = 0;
        if (result.Outcome == RefreshOutcome.RateLimited)
        {
            var asked = TimeSpan.FromSeconds(result.RetryAfter);
            Pause(now, (asked > MinRateLimitPause ? asked : MinRateLimitPause) + Between(TimeSpan.Zero, MaxRateLimitExtra));
            _period = NextPeriod();
            return;
        }
        _checkMissingPro = result.Outcome == RefreshOutcome.Updated && IsProMissing(before, after);
        _missingProChecks = _checkMissingPro ? _missingProChecks + 1 : 0;
        _period = NextPeriod();
        Pause(now, result.Outcome switch
        {
            RefreshOutcome.NotSignedIn or RefreshOutcome.Revoked => SignedOutPause,
            _ when _checkMissingPro => Spreaded(MissingProPause),
            // Also when the tracker did not take the token: its age alone would ask again every minute.
            _ => _period,
        });
    }

    /// <summary>
    /// Pro turned into Free without a revocation: the subscription was probably renewed and the store's message has not
    /// reached the server yet. Checked again a few times, then the usual period.
    /// </summary>
    private bool IsProMissing(EntitlementStatus before, EntitlementStatus after) =>
        after.Plan != "pro" && after.State != EntitlementState.Revoked
        && (before.Plan == "pro" || _missingProChecks > 0) && _missingProChecks < MaxMissingProChecks;

    private void Pause(DateTimeOffset now, TimeSpan length)
    {
        _pauseFrom = now;
        _pauseUntil = now + length;
    }

    private TimeSpan NextPeriod() => Between(MinPeriod, MaxPeriod);

    private TimeSpan Spreaded(TimeSpan value) => Between(value * (1 - Spread), value * (1 + Spread));

    private TimeSpan Between(TimeSpan from, TimeSpan to) => from + ((to - from) * _random());
}
