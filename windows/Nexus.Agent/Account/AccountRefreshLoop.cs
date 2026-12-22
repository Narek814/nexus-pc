using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Nexus.Core.Entitlements;

namespace Nexus.Agent.Account;

/// <summary>
/// Keeps the plan of a signed-in PC up to date without a phone: asks the account server for a new token of rights about
/// twice a day (a token lives 24 h), so a purchase, a renewal or a refund reaches the PC within ~12 h. It does not look
/// at the plan: Free and Pro are refreshed alike. Pauses are compared with the wall clock on every tick instead of one
/// long delay, because the PC may sleep; a pause that starts in the future (the clock was set back) does not hold.
/// It does not go through AccountRefreshLimiter, so the phone's account.refresh is never refused because of it.
/// After a request with an unknown outcome (the loop's or the phone's) it repeats every ~5 minutes while the server
/// still accepts the old refresh token, whatever the plan state is. An answer lost just before the service stopped is
/// not remembered, so a signed-in PC also refreshes once 1-5 minutes after every start, even with a fresh token.
/// </summary>
internal sealed partial class AccountRefreshLoop : BackgroundService
{
    public static readonly TimeSpan Interval = TimeSpan.FromMinutes(1);
    /// <summary>An active token is renewed when this much of its 24 h is left (11 h after it was issued).</summary>
    public static readonly TimeSpan RenewBefore = TimeSpan.FromHours(13);
    private static readonly TimeSpan[] FailurePauses = [TimeSpan.FromMinutes(5), TimeSpan.FromMinutes(15), TimeSpan.FromMinutes(60)];

    private readonly Func<AccountClient?> _client;
    private readonly EntitlementTracker _entitlements;
    private readonly TimeProvider _time;
    private readonly ILogger _log;
    private readonly Func<double> _random;
    private readonly DateTimeOffset _startedAt;
    private DateTimeOffset _pausedAt;
    private TimeSpan _pause;
    private int _failures;
    /// <summary>The current pause already leads to the repeat of a request whose outcome is unknown.</summary>
    private bool _repeatPlanned;

    /// <param name="client">Read on every tick: the client is created after the host is built; null = accounts are off.</param>
    /// <param name="random">0 (inclusive) to 1 (exclusive); spreads the PCs over time, nothing secret depends on it.</param>
    public AccountRefreshLoop(Func<AccountClient?> client, EntitlementTracker entitlements, TimeProvider time, ILogger log, Func<double>? random = null)
    {
        _client = client;
        _entitlements = entitlements;
        _time = time;
        _log = log;
        _random = random ?? Random.Shared.NextDouble;
        _startedAt = time.GetUtcNow();
        Pause(TimeSpan.FromMinutes(1 + (4 * _random()))); // not all PCs at once after a power cut or an update
    }

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        using var timer = new PeriodicTimer(Interval);
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken).ConfigureAwait(false))
            {
                await TickAsync(stoppingToken).ConfigureAwait(false);
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
        {
        }
    }

    /// <summary>One step; never throws: an exception from a hosted service would stop the whole agent.</summary>
    internal async Task TickAsync(CancellationToken cancellationToken)
    {
        try
        {
            if (_client() is not { } client)
            {
                return;
            }
            await client.SettleFileAsync(cancellationToken).ConfigureAwait(false); // whatever the pause is
            var repeat = client.RepeatExpected;
            if (repeat && !_repeatPlanned)
            {
                Pause(NextRepeatPause()); // the answer was lost outside this loop (the phone's account.refresh)
            }
            _repeatPlanned = repeat;
            if (IsPaused())
            {
                return;
            }
            if (!repeat && client.Answered && !IsDue())
            {
                _failures = 0; // the token is fresh again (sign-in or the phone's account.refresh)
                return;
            }
            var result = await client.RefreshAsync(cancellationToken).ConfigureAwait(false);
            if (client.RepeatExpected)
            {
                _repeatPlanned = true;
                Pause(NextRepeatPause());
                return;
            }
            if (result.Outcome != RefreshOutcome.Offline)
            {
                _failures = 0;
            }
            Pause(result.Outcome switch
            {
                RefreshOutcome.Updated or RefreshOutcome.Rejected => TimeSpan.FromHours(11 + _random()),
                RefreshOutcome.RateLimited when !client.Answered && NextStartPause() is { } soon => soon,
                RefreshOutcome.RateLimited => TimeSpan.FromSeconds(Math.Max(result.RetryAfter, 300)) + TimeSpan.FromMinutes(10 * _random()),
                RefreshOutcome.Offline => NextFailurePause(),
                _ => TimeSpan.FromMinutes(60), // Revoked, SignedOut, NotSignedIn: nothing is sent until the next sign-in
            });
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            // The service is stopping; AccountClient finishes the exchange on its own.
        }
#pragma warning disable CA1031 // A failed refresh must never stop the agent.
        catch (Exception ex)
#pragma warning restore CA1031
        {
            LogRefreshFailed(_log, ex.GetType().Name);
            _repeatPlanned = false; // the next tick shortens this pause if a repeat is due
            Pause(NextFailurePause());
        }
    }

    private bool IsDue()
    {
        var current = _entitlements.Current;
        return current.State != EntitlementState.Active || current.ValidUntil - _time.GetUtcNow() <= RenewBefore;
    }

    private bool IsPaused()
    {
        var now = _time.GetUtcNow();
        return now >= _pausedAt && now - _pausedAt < _pause;
    }

    private void Pause(TimeSpan pause)
    {
        _pausedAt = _time.GetUtcNow();
        _pause = pause;
    }

    /// <summary>5, 15, 60, 60… minutes ±20 %.</summary>
    private TimeSpan NextFailurePause()
    {
        var pause = FailurePauses[Math.Min(_failures, FailurePauses.Length - 1)];
        _failures = Math.Min(_failures + 1, FailurePauses.Length);
        return Spread(pause);
    }

    /// <summary>5 minutes ±20 %: up to three repeats fit into the server's window (<see cref="AccountClient.RepeatWindow"/>).</summary>
    private TimeSpan NextRepeatPause() => Spread(FailurePauses[0]);

    /// <summary>
    /// The first refresh after a start was rate limited: an answer lost before the start may still be repeated, so again
    /// in ~5 minutes; null once that would be later than the server's window counted from the start.
    /// </summary>
    private TimeSpan? NextStartPause()
    {
        var pause = NextRepeatPause();
        var running = _time.GetUtcNow() - _startedAt;
        return running >= TimeSpan.Zero && running + pause <= AccountClient.RepeatWindow ? pause : null;
    }

    private TimeSpan Spread(TimeSpan pause) => pause * (0.8 + (0.4 * _random()));

    // The exception type only: a message may carry a path or a URL.
    [LoggerMessage(Level = LogLevel.Warning, Message = "Scheduled account refresh failed ({Error})")]
    private static partial void LogRefreshFailed(ILogger logger, string error);
}
