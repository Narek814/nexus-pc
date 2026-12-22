using System.Runtime.Versioning;
using System.ServiceProcess;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Nexus.Agent.Security;
using Nexus.Agent.Storage;

namespace Nexus.Agent.Hosting;

/// <summary>
/// Runs the built host and turns "a background service failed" into a non-zero exit code. The host itself stops
/// quietly and RunAsync returns normally, so the service manager's recovery ("restart") would never start the agent again.
/// </summary>
internal static class AgentExit
{
    /// <summary>The category of the host's own records about a failed background service.</summary>
    internal const string HostLogCategory = "Microsoft.Extensions.Hosting.Internal.Host";

    /// <summary>
    /// Runs the agent until it stops (the same steps as HostingAbstractionsHostExtensions.RunAsync) and returns its exit code.
    /// </summary>
    /// <param name="setProcessExitCode">Tests only: they must not change the exit code of the test process. Null = Environment.ExitCode.</param>
    public static async Task<int> RunAgentAsync(IHost host, AgentHostOptions options, Action<int>? setProcessExitCode = null)
    {
        ArgumentNullException.ThrowIfNull(host);
        ArgumentNullException.ThrowIfNull(options);
        var runState = host.Services.GetRequiredService<AgentRunState>();
        var lifetime = host.Services.GetRequiredService<IHostApplicationLifetime>();
        var gate = new Lock();
        var decided = false;

        // One handler on purpose: ApplicationStopping handlers run last-registered-first, so a second one that only
        // reads the code could run before the code is set. It runs before the hosted services and the service
        // lifetime stop, that is, before Windows is told that the service stopped.
        // StoppingHook registers it once StartAsync has linked its token to ApplicationStopping and before any service
        // starts. So it also runs before a stop during the start cancels the services' tokens, and a service found
        // cancelled here failed by itself.
        void OnStopping() => Decide(tokensMayBeCancelled: false);

        void Decide(bool tokensMayBeCancelled)
        {
            lock (gate)
            {
                if (decided)
                {
                    return;
                }
                decided = true;
                string? failures = null;
                if (runState.ExitCode == 0 && (failures = FailedServices(host.Services, countCancelled: !tokensMayBeCancelled)) is not null)
                {
                    runState.ExitCode = AgentRunState.BackgroundFailureExitCode;
                }
                if (runState.ExitCode != 0)
                {
                    (setProcessExitCode ?? (code => Environment.ExitCode = code))(runState.ExitCode);
                    if (OperatingSystem.IsWindows())
                    {
                        SetServiceExitCode(host.Services.GetRequiredService<IHostLifetime>(), runState.ExitCode);
                    }
                }
                if (failures is not null)
                {
                    Report(options, failures); // last: the codes are already set whatever happens here
                }
            }
        }

        host.Services.GetRequiredService<StoppingHook>().OnStopping = OnStopping;
        try
        {
            await host.StartAsync().ConfigureAwait(false);
            await host.WaitForShutdownAsync().ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (lifetime.ApplicationStopping.IsCancellationRequested)
        {
            // Stopped while still starting. Normally decided already; not if the stop came before the handler was
            // registered (no service had started then). The tokens are cancelled by now, so a cancelled service proves nothing.
            Decide(tokensMayBeCancelled: true);
            if (runState.ExitCode == 0)
            {
                throw;
            }
        }
        finally
        {
            if (host is IAsyncDisposable asyncHost)
            {
                await asyncHost.DisposeAsync().ConfigureAwait(false);
            }
            else
            {
                host.Dispose();
            }
        }
        return runState.ExitCode;
    }

    /// <summary>
    /// The host writes two records with the whole exception (message, stack, paths) when a background service fails;
    /// in a service they reach the Windows event log. <see cref="RunAgentAsync"/> reports the cause instead, without them.
    /// Safe to silence: failures to start or stop the host are also thrown from StartAsync/StopAsync. The only thing not
    /// reported any more is a background service that fails during an ordinary stop, when the agent is ending anyway.
    /// </summary>
    public static void SilenceHostFailureRecords(ILoggingBuilder logging)
    {
        logging.AddFilter(HostLogCategory, LogLevel.None);
        // The default Windows host has a rule for the EventLog provider (Warning and above), and a rule that names the
        // provider wins over one that does not, so the event log needs its own.
        logging.Services.Configure<LoggerFilterOptions>(o => o.Rules.Add(new LoggerFilterRule("EventLog", HostLogCategory, LogLevel.None, null)));
    }

    /// <summary>
    /// The service manager looks at the code in the "stopped" status, which .NET takes only from ServiceBase.ExitCode
    /// (not from Environment.ExitCode or Main). In a console the lifetime is not a ServiceBase: nothing to do.
    /// </summary>
    [SupportedOSPlatform("windows")]
    internal static void SetServiceExitCode(IHostLifetime lifetime, int exitCode)
    {
        if (lifetime is ServiceBase service)
        {
            service.ExitCode = exitCode;
        }
    }

    /// <summary>"Service: ExceptionType/0xHRESULT" for each failed background service; null when none failed.</summary>
    private static string? FailedServices(IServiceProvider provider, bool countCancelled)
    {
        var failed = provider.GetServices<IHostedService>().OfType<BackgroundService>()
            .Where(s => s.ExecuteTask is { } task && (task.IsFaulted || (task.IsCanceled && countCancelled)))
            .Select(s => s.GetType().Name + ": " + Cause(s.ExecuteTask!))
            .ToList();
        return failed.Count == 0 ? null : string.Join(", ", failed);
    }

    private static string Cause(Task finished)
    {
        Exception cause = finished.Exception is { } faulted ? faulted : new TaskCanceledException(finished);
        while (cause is AggregateException { InnerExceptions: [var inner, ..] })
        {
            cause = inner;
        }
        return DeviceKeyUnavailable.Code(cause);
    }

    private static void Report(AgentHostOptions options, string failures)
    {
        try
        {
            AgentHost.WriteReport(options, $"Nexus PC: a background part of the service failed ({failures}). "
                + $"The service stops with code {AgentRunState.BackgroundFailureExitCode} so that Windows can start it again.", AgentPaths.BackgroundFailureEventId);
        }
        catch (Exception ex) when (ex is not OutOfMemoryException)
        {
            // Reporting is best effort: the agent must stop with its code anyway.
        }
    }

    /// <summary>
    /// Registers the handler of <see cref="RunAgentAsync"/> at the one right moment: the host calls StartingAsync after
    /// linking its start token to ApplicationStopping and before it starts any service (see the comment there).
    /// </summary>
    internal sealed class StoppingHook(IHostApplicationLifetime lifetime) : IHostedLifecycleService
    {
        /// <summary>Null when the host is not run by RunAgentAsync (tests that start it directly).</summary>
        public Action? OnStopping { get; set; }

        public Task StartingAsync(CancellationToken cancellationToken)
        {
            if (OnStopping is { } handler)
            {
                lifetime.ApplicationStopping.Register(handler);
            }
            return Task.CompletedTask;
        }

        public Task StartAsync(CancellationToken cancellationToken) => Task.CompletedTask;

        public Task StartedAsync(CancellationToken cancellationToken) => Task.CompletedTask;

        public Task StoppingAsync(CancellationToken cancellationToken) => Task.CompletedTask;

        public Task StopAsync(CancellationToken cancellationToken) => Task.CompletedTask;

        public Task StoppedAsync(CancellationToken cancellationToken) => Task.CompletedTask;
    }
}
