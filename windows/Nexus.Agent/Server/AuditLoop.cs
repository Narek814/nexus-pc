using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Nexus.Agent.Storage;

namespace Nexus.Agent.Server;

/// <summary>
/// Once a minute writes the finished summaries of the audit logs and what waits in the reserve; on stop, all of them.
/// Registered before the other local services, so it stops after them.
/// </summary>
/// <param name="audit">The logs.</param>
/// <param name="logger">Told about a failure the logs did not expect.</param>
/// <param name="interval">Shorter only in tests; null = <see cref="Interval"/>.</param>
internal sealed partial class AuditLoop(AuditLog audit, ILogger<AuditLoop> logger, TimeSpan? interval = null) : BackgroundService
{
    public static readonly TimeSpan Interval = TimeSpan.FromMinutes(1);

    private bool _failing; // one warning for a series of failures

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        using var timer = new PeriodicTimer(interval ?? Interval);
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken).ConfigureAwait(false))
            {
                Flush(all: false);
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
        {
        }
    }

    public override async Task StopAsync(CancellationToken cancellationToken)
    {
        await base.StopAsync(cancellationToken).ConfigureAwait(false);
        Flush(all: true);
    }

    /// <summary><see cref="AuditLog.Flush"/> that never throws: an exception here would stop the whole service.</summary>
    internal void Flush(bool all)
    {
        try
        {
            audit.Flush(all);
            _failing = false;
        }
#pragma warning disable CA1031 // The counters of a log must never stop the agent.
        catch (Exception ex)
#pragma warning restore CA1031
        {
            if (!_failing)
            {
                _failing = true;
                // Only the kind of the failure: the text of an exception may contain paths.
                LogFlushFailed(logger, ex.GetType().Name);
            }
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "Audit summaries were not written: {ErrorType}")]
    private static partial void LogFlushFailed(ILogger logger, string errorType);
}
