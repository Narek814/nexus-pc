using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Nexus.Core.Entitlements;

namespace Nexus.Agent.Server;

/// <summary>Advances the entitlement clock once a minute (uptime budget, rollback detection, periodic save) and saves on stop.</summary>
internal sealed partial class EntitlementLoop(EntitlementTracker tracker, ILogger<EntitlementLoop> logger) : BackgroundService
{
    public static readonly TimeSpan Interval = TimeSpan.FromMinutes(1);
    private bool _saveFailing;

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        using var timer = new PeriodicTimer(Interval);
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken).ConfigureAwait(false))
            {
                Tick();
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
        {
        }
    }

    /// <summary>One step. A series of failed saves is logged once, and once more when saving works again.</summary>
    internal void Tick()
    {
        tracker.Tick();
        if (tracker.SaveError is { } error)
        {
            if (!_saveFailing)
            {
                _saveFailing = true;
                LogSaveFailed(logger, error);
            }
        }
        else if (_saveFailing)
        {
            _saveFailing = false;
            LogSaveRestored(logger);
        }
    }

    public override async Task StopAsync(CancellationToken cancellationToken)
    {
        await base.StopAsync(cancellationToken).ConfigureAwait(false);
        tracker.Flush(); // does not throw: if the data folder is unavailable, the last successful save stands
    }

    // Only the exception type name: its message contains the path.
    [LoggerMessage(Level = LogLevel.Warning, Message = "Plan state could not be saved ({Error}); it stays in force in memory, saving is tried again")]
    private static partial void LogSaveFailed(ILogger logger, string error);

    [LoggerMessage(Level = LogLevel.Information, Message = "Plan state is saved again")]
    private static partial void LogSaveRestored(ILogger logger);
}
