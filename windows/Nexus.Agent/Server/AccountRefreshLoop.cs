using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Nexus.Agent.Account;
using Nexus.Core.Entitlements;

namespace Nexus.Agent.Server;

/// <summary>
/// Keeps the token of rights fresh without a phone: once a minute asks <see cref="RefreshSchedule"/> whether a request
/// is due. Without it Pro would end 8 days after the last account.refresh.
/// </summary>
/// <param name="account">Read when the loop starts: the client is created after the host is built. Null = no account server.</param>
internal sealed partial class AccountRefreshLoop(Func<AccountClient?> account, EntitlementTracker tracker, TimeProvider time,
    RefreshSchedule schedule, ILogger<AccountRefreshLoop> logger) : BackgroundService
{
    public static readonly TimeSpan Interval = TimeSpan.FromMinutes(1);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        if (account() is not { } client)
        {
            return;
        }
        using var timer = new PeriodicTimer(Interval, time);
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken).ConfigureAwait(false))
            {
                await TickAsync(client, stoppingToken).ConfigureAwait(false);
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
        {
        }
    }

    /// <summary>One step. Throws only when the service is stopping: anything else would stop the whole agent.</summary>
    internal async Task TickAsync(AccountClient client, CancellationToken stoppingToken)
    {
        try
        {
            if (client.LoginActive || !schedule.IsDue(time.GetUtcNow(), tracker.IssuedAt))
            {
                return;
            }
            var before = tracker.Current;
            var result = await client.RefreshAsync(stoppingToken).ConfigureAwait(false);
            schedule.Report(time.GetUtcNow(), result, before, tracker.Current);
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
        {
            throw;
        }
#pragma warning disable CA1031 // A failed refresh must never stop the agent.
        catch (Exception ex)
#pragma warning restore CA1031
        {
            LogRefreshFailed(logger, ex.GetType().Name);
            var plan = tracker.Current;
            schedule.Report(time.GetUtcNow(), new RefreshResult(RefreshOutcome.Offline), plan, plan);
        }
    }

    /// <summary>
    /// Waits for a pc-token request already sent, by this loop or for a phone: its answer holds the only copy of the new
    /// refresh token. No request starts after that.
    /// </summary>
    public override async Task StopAsync(CancellationToken cancellationToken)
    {
        var drained = account()?.StopRefreshingAsync(cancellationToken) ?? Task.CompletedTask;
        await base.StopAsync(cancellationToken).ConfigureAwait(false);
        await drained.ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing); // cancelled = the stop time ran out
    }

    // Only the exception type name: a message may contain a path.
    [LoggerMessage(Level = LogLevel.Warning, Message = "Scheduled plan refresh failed ({Error}); it is tried again later")]
    private static partial void LogRefreshFailed(ILogger logger, string error);
}
