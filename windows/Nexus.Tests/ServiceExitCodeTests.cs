using System.Collections.Concurrent;
using System.Net;
using System.Runtime.Versioning;
using System.ServiceProcess;
using System.Text.Json.Nodes;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Hosting.WindowsServices;
using Microsoft.Extensions.Logging;
using Nexus.Agent.Admin;
using Nexus.Agent.Hosting;

namespace Nexus.Tests;

/// <summary>
/// SVC-EXIT-1: a failed background service ends the agent with a non-zero code, set before the service reports that it
/// stopped, and with one record without the exception text. The real host, run the way Main runs it. Whether Windows
/// then restarts the service can only be seen on Windows.
/// </summary>
public sealed class ServiceExitCodeTests : IDisposable
{
    private const string Secret = "token=s3cr3t";
    private static readonly TimeSpan Limit = TimeSpan.FromSeconds(30);
    private readonly string _dir = Path.Combine(Path.GetTempPath(), "nexus-exit-" + Guid.NewGuid().ToString("N"));
    private readonly ConcurrentQueue<string> _reports = new();
    private readonly ConcurrentQueue<int> _processCodes = new();
    private readonly RecordingLogs _logs = new();

    public void Dispose()
    {
        _logs.Dispose();
        AgentTestHost.DeleteDirectory(_dir);
    }

    private (IHost Host, AgentHostOptions Options) Build(bool withKey, Action<IServiceCollection>? configure = null, Action<string>? eventLog = null)
    {
        AgentTestHost.TrustTestAccount();
        var options = new AgentHostOptions
        {
            DataDirectory = _dir,
            Port = 0,
            BindAddresses = [IPAddress.Loopback],
            Power = new FakePowerController(),
            AdminPipeName = "nexus-admin-" + Guid.NewGuid().ToString("N"),
            SessionPipeName = "nexus-session-" + Guid.NewGuid().ToString("N"),
            TrayPath = Environment.ProcessPath,
            MetricsSource = new FakeMetricsSource(),
            OpenRgbExecutable = null,
            OpenRgbPort = 1,
            EntitlementTrust = new Nexus.Core.Entitlements.EntitlementTrust([], [], Nexus.Core.Entitlements.PinnedEntitlementKeys.UnsetIssuer),
            DeviceKeyFactory = withKey ? () => FileDeviceKey.OpenOrCreate(_dir) : () => throw new IOException("no key"),
            DeviceKeyPauses = [],
            EventLog = eventLog ?? _reports.Enqueue,
            ConfigureServices = services =>
            {
                services.AddSingleton<ILoggerProvider>(_logs);
                services.AddSingleton<ILoggerProvider>(new OtherLogs(_logs)); // any other provider, such as the console
                // What the default host adds on Windows for the event log; the test provider has the same alias.
                services.Configure<LoggerFilterOptions>(o => o.Rules.Add(new LoggerFilterRule("EventLog", null, LogLevel.Warning, null)));
                configure?.Invoke(services);
            },
        };
        var host = AgentHost.Build([], options);
        if (!withKey && eventLog is null)
        {
            Assert.Contains("protection key", Assert.Single(_reports), StringComparison.Ordinal);
            _reports.Clear(); // the start-up record of this mode; from here on only records about failures
        }
        return (host, options);
    }

    private Task<int> RunAsync(IHost host, AgentHostOptions options) =>
        AgentExit.RunAgentAsync(host, options, _processCodes.Enqueue).WaitAsync(Limit);

    private static IOException DiskFull(string path) => new("No space at " + path + " " + Secret, unchecked((int)0x80070070));

    [Theory]
    [InlineData(true, true)]
    [InlineData(true, false)]
    [InlineData(false, true)]
    [InlineData(false, false)]
    public async Task BackgroundFailure_NonZeroCode_BeforeStop_OneCleanRecord(bool withKey, bool beforeFirstAwait)
    {
        var stop = new StopRecorder(_processCodes);
        var (host, options) = Build(withKey, services =>
        {
            services.AddSingleton<IHostLifetime>(stop);
            services.AddHostedService(sp => new FailingService(sp.GetRequiredService<IHostApplicationLifetime>(), beforeFirstAwait, () => DiskFull(_dir)));
        });

        Assert.Equal(AgentRunState.BackgroundFailureExitCode, await RunAsync(host, options));

        Assert.Equal(1064, AgentRunState.BackgroundFailureExitCode);
        Assert.Equal([1064], _processCodes);
        if (!beforeFirstAwait) // otherwise the failure may cancel the start, and then the host is not stopped, only disposed
        {
            Assert.Equal([1064], stop.CodesAtStop); // the lifetime is what reports SERVICE_STOPPED
        }
        AssertOneCleanRecord("FailingService: IOException/0x80070070");
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task CancellationOutsideStop_IsAFailureToo(bool withKey)
    {
        var (host, options) = Build(withKey, services => services.AddHostedService(sp =>
            new FailingService(sp.GetRequiredService<IHostApplicationLifetime>(), beforeFirstAwait: false, () => new OperationCanceledException(Secret + _dir))));

        Assert.Equal(1064, await RunAsync(host, options));

        AssertOneCleanRecord("FailingService: TaskCanceledException/0x");
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task FailureWhileStarting_CancelsTheStart_SameCodeAndRecord(bool withKey)
    {
        // The next service does not finish starting until the failure cancels the start: StartAsync throws.
        var (host, options) = Build(withKey, services =>
        {
            services.AddHostedService(sp => new FailingService(sp.GetRequiredService<IHostApplicationLifetime>(), beforeFirstAwait: true, () => DiskFull(_dir)));
            services.AddHostedService<NeverStarts>();
        });

        Assert.Equal(1064, await RunAsync(host, options));

        Assert.Equal([1064], _processCodes);
        AssertOneCleanRecord("FailingService: IOException/0x80070070");
    }

    [Theory]
    [InlineData(true, true)]
    [InlineData(true, false)]
    [InlineData(false, true)]
    [InlineData(false, false)]
    public async Task CancellationWhileStarting_IsAFailureToo(bool withKey, bool startNeverFinishes)
    {
        var (host, options) = Build(withKey, services =>
        {
            services.AddHostedService(sp => new FailingService(sp.GetRequiredService<IHostApplicationLifetime>(), beforeFirstAwait: true, () => new OperationCanceledException(Secret + _dir)));
            if (startNeverFinishes)
            {
                services.AddHostedService<NeverStarts>(); // the failure certainly comes before ApplicationStarted
            }
        });

        Assert.Equal(1064, await RunAsync(host, options));

        Assert.Equal([1064], _processCodes);
        AssertOneCleanRecord("FailingService: TaskCanceledException/0x");
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task OrdinaryStopWhileStarting_IsNotAFailure(bool withKey)
    {
        WaitingService? waiting = null;
        var (host, options) = Build(withKey, services =>
        {
            services.AddHostedService(_ => waiting = new WaitingService());
            services.AddHostedService(sp => new StopsWhileStarting(sp.GetRequiredService<IHostApplicationLifetime>(), waiting!.Running));
        });

        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => RunAsync(host, options)); // as RunAsync of the host does

        // The stop did cancel it; its task may finish a moment after the host has gone.
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => waiting!.ExecuteTask!.WaitAsync(Limit));
        Assert.Empty(_processCodes);
        Assert.Empty(_reports);
    }

    [Fact]
    public async Task AggregateException_ReportsTheInnerOne()
    {
        var (host, options) = Build(withKey: false, services => services.AddHostedService(sp =>
            new FailingService(sp.GetRequiredService<IHostApplicationLifetime>(), beforeFirstAwait: false, () => new AggregateException(Secret, [DiskFull(_dir), new InvalidOperationException()]))));

        Assert.Equal(1064, await RunAsync(host, options));

        AssertOneCleanRecord("FailingService: IOException/0x80070070");
    }

    [Fact]
    public async Task SeveralFailures_OneRecord()
    {
        // The first failure's stop is held until the second service has failed as well.
        var second = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        OtherFailingService? other = null;
        var (host, options) = Build(withKey: false, services =>
        {
            services.AddHostedService(sp =>
            {
                var lifetime = sp.GetRequiredService<IHostApplicationLifetime>();
                return new FailingService(lifetime, beforeFirstAwait: false, () =>
                {
                    // Registered just before the first failure, after the agent's own handler, so it runs before that one.
                    lifetime.ApplicationStopping.Register(() =>
                    {
                        second.TrySetResult();
                        SpinWait.SpinUntil(() => other?.ExecuteTask?.IsCompleted == true, Limit);
                    });
                    return DiskFull(_dir);
                });
            });
            services.AddHostedService(_ => other = new OtherFailingService(second.Task));
        });

        Assert.Equal(1064, await RunAsync(host, options));

        AssertOneCleanRecord("FailingService: IOException/0x80070070");
        Assert.Contains("OtherFailingService: InvalidOperationException/0x", Assert.Single(_reports), StringComparison.Ordinal);
    }

    [Fact]
    public async Task ReportFails_StillStopsWithTheCode()
    {
        var codesAtReport = new List<int[]>();
        var (host, options) = Build(withKey: true,
            services => services.AddHostedService(sp => new FailingService(sp.GetRequiredService<IHostApplicationLifetime>(), beforeFirstAwait: false, () => DiskFull(_dir))),
            eventLog: _ =>
            {
                codesAtReport.Add([.. _processCodes]);
                throw new InvalidOperationException("event log is full");
            });

        Assert.Equal(1064, await RunAsync(host, options));
        Assert.Equal([1064], Assert.Single(codesAtReport)); // the code comes before the record
        Assert.Equal([1064], _processCodes);
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task OrdinaryStop_ZeroAndNoRecord(bool withKey)
    {
        var (host, options) = Build(withKey);
        var lifetime = host.Services.GetRequiredService<IHostApplicationLifetime>();
        var run = RunAsync(host, options);
        await AgentIntegrationTests.WaitUntil(() => lifetime.ApplicationStarted.IsCancellationRequested);
        lifetime.StopApplication();

        Assert.Equal(0, await run);
        Assert.Empty(_processCodes);
        Assert.Empty(_reports);
    }

    [Fact]
    public async Task KeyRetry_KeepsItsCode_NoFailureRecord()
    {
        var stop = new StopRecorder(_processCodes);
        var (host, options) = Build(withKey: false, services => services.AddSingleton<IHostLifetime>(stop));
        var lifetime = host.Services.GetRequiredService<IHostApplicationLifetime>();
        var admin = host.Services.GetRequiredService<AdminService>();
        var run = RunAsync(host, options);
        await AgentIntegrationTests.WaitUntil(() => lifetime.ApplicationStarted.IsCancellationRequested);
        var response = await admin.HandleAsync(new JsonObject { ["op"] = "key.retry" }, new AdminConnectionState(), CancellationToken.None);
        Assert.True(response.IsOk(), response.ToJsonString());

        Assert.Equal(4, await run);
        Assert.Equal(4, AgentRunState.KeyRetryExitCode);
        Assert.Equal([4], stop.CodesAtStop);
        Assert.Empty(_reports);
    }

    /// <summary>Checks nothing outside Windows (ServiceBase does not work there): real only in CI on Windows.</summary>
    [Fact]
    public async Task OnWindows_ServiceBaseGetsTheCode_BeforeTheLifetimeStops()
    {
        if (!OperatingSystem.IsWindows())
        {
            return;
        }
        using var service = new FakeServiceLifetime();
        var (host, options) = Build(withKey: true, services =>
        {
            services.AddSingleton<IHostLifetime>(service);
            services.AddHostedService(sp => new FailingService(sp.GetRequiredService<IHostApplicationLifetime>(), beforeFirstAwait: false, () => DiskFull(_dir)));
        });
        using var real = ActivatorUtilities.CreateInstance<WindowsServiceLifetime>(host.Services);
        AgentExit.SetServiceExitCode(real, 1064); // the lifetime production uses is a ServiceBase
        Assert.Equal(1064, real.ExitCode);

        Assert.Equal(1064, await RunAsync(host, options));
        Assert.Equal(1064, service.CodeAtStop);
    }

    private void AssertOneCleanRecord(string cause)
    {
        var report = Assert.Single(_reports);
        Assert.Contains(cause, report, StringComparison.Ordinal);
        foreach (var hidden in new[] { Secret, _dir, "No space", "   at " })
        {
            Assert.DoesNotContain(hidden, report, StringComparison.Ordinal);
        }
        // The host's own two records carry the whole exception: they must not reach any log.
        Assert.True(_logs.Created.ContainsKey(AgentExit.HostLogCategory)); // the provider is really in use
        Assert.DoesNotContain(_logs.Records, r => r.Category == AgentExit.HostLogCategory);
        Assert.DoesNotContain(_logs.Records, r => r.Text.Contains(Secret, StringComparison.Ordinal));
    }

    private sealed class FailingService(IHostApplicationLifetime lifetime, bool beforeFirstAwait, Func<Exception> error) : BackgroundService
    {
        protected override async Task ExecuteAsync(CancellationToken stoppingToken)
        {
            if (beforeFirstAwait)
            {
                throw error();
            }
            await Task.Delay(Timeout.Infinite, lifetime.ApplicationStarted).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
            // Not on the thread that is still running the ApplicationStarted handlers.
            await Task.Yield();
            throw error();
        }
    }

    private sealed class OtherFailingService(Task when) : BackgroundService
    {
        protected override async Task ExecuteAsync(CancellationToken stoppingToken)
        {
            await when;
            throw new InvalidOperationException(Secret);
        }
    }

    /// <summary>A healthy service: waits until its own stopping token is cancelled.</summary>
    private sealed class WaitingService : BackgroundService
    {
        private readonly TaskCompletionSource _running = new(TaskCreationOptions.RunContinuationsAsynchronously);

        public Task Running => _running.Task;

        protected override Task ExecuteAsync(CancellationToken stoppingToken)
        {
            var wait = Task.Delay(Timeout.Infinite, stoppingToken);
            _running.SetResult();
            return wait;
        }
    }

    /// <summary>An ordinary stop (such as a Windows shutdown) while this service is still starting.</summary>
    private sealed class StopsWhileStarting(IHostApplicationLifetime lifetime, Task when) : IHostedService
    {
        public async Task StartAsync(CancellationToken cancellationToken)
        {
            await when;
            lifetime.StopApplication();
            await Task.Delay(Timeout.Infinite, cancellationToken);
        }

        public Task StopAsync(CancellationToken cancellationToken) => Task.CompletedTask;
    }

    private sealed class NeverStarts : IHostedService
    {
        public Task StartAsync(CancellationToken cancellationToken) => Task.Delay(Timeout.Infinite, cancellationToken);

        public Task StopAsync(CancellationToken cancellationToken) => Task.CompletedTask;
    }

    /// <summary>Remembers which process exit code was set when the host stops its lifetime.</summary>
    private sealed class StopRecorder(ConcurrentQueue<int> processCodes) : IHostLifetime
    {
        public int[] CodesAtStop { get; private set; } = [];

        public Task WaitForStartAsync(CancellationToken cancellationToken) => Task.CompletedTask;

        public Task StopAsync(CancellationToken cancellationToken)
        {
            CodesAtStop = [.. processCodes];
            return Task.CompletedTask;
        }
    }

    [SupportedOSPlatform("windows")]
    private sealed class FakeServiceLifetime : ServiceBase, IHostLifetime
    {
        public int CodeAtStop { get; private set; }

        public Task WaitForStartAsync(CancellationToken cancellationToken) => Task.CompletedTask;

        public Task StopAsync(CancellationToken cancellationToken)
        {
            CodeAtStop = ExitCode;
            return Task.CompletedTask;
        }
    }

    private sealed class OtherLogs(RecordingLogs target) : ILoggerProvider
    {
        public ILogger CreateLogger(string categoryName) => target.CreateLogger(categoryName);

        public void Dispose()
        {
        }
    }

    [ProviderAlias("EventLog")]
    private sealed class RecordingLogs : ILoggerProvider
    {
        public ConcurrentDictionary<string, bool> Created { get; } = new(StringComparer.Ordinal);
        public ConcurrentQueue<(string Category, string Text)> Records { get; } = new();

        public ILogger CreateLogger(string categoryName)
        {
            Created[categoryName] = true;
            return new Recorder(this, categoryName);
        }

        public void Dispose()
        {
        }

        private sealed class Recorder(RecordingLogs owner, string category) : ILogger
        {
            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;

            public bool IsEnabled(LogLevel logLevel) => true;

            public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter) =>
                owner.Records.Enqueue((category, formatter(state, exception) + exception));
        }
    }
}
