using Microsoft.Extensions.Logging;
using Nexus.Agent.Server;
using Nexus.Core.Entitlements;

namespace Nexus.Tests;

/// <summary>ENT-SAVE-1: the minute loop outlives a failing entitlement.json and logs it once per series of failures.</summary>
public class EntitlementLoopTests
{
    private sealed class LoopLogger : ILogger<EntitlementLoop>
    {
        public List<(LogLevel Level, string Text)> Lines { get; } = [];

        public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;

        public bool IsEnabled(LogLevel logLevel) => true;

        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter) =>
            Lines.Add((logLevel, formatter(state, exception) + exception));
    }

    private static (EntitlementLoop Loop, EntitlementTracker Tracker, FakeEntitlementClock Clock, MemoryEntitlementStore Store, LoopLogger Log) Create()
    {
        using var doc = EntitlementVerifierTests.Fixture();
        var clock = new FakeEntitlementClock(EntitlementVerifierTests.Now(doc));
        var store = new MemoryEntitlementStore();
        var tracker = new EntitlementTracker(new EntitlementVerifier(EntitlementVerifierTests.TestTrust(doc)), EntitlementVerifierTests.PcId(doc), store, clock);
        var log = new LoopLogger();
        return (new EntitlementLoop(tracker, log), tracker, clock, store, log);
    }

    [Fact]
    public void A_series_of_failed_saves_is_one_warning_and_its_end_one_information()
    {
        var (loop, _, clock, store, log) = Create();
        using var _l = loop;
        store.Failure = MemoryEntitlementStore.Error(typeof(UnauthorizedAccessException));
        clock.Pass(600);
        for (var step = 1; step <= 5; step++)
        {
            loop.Tick();
            Assert.Equal(step, store.Attempts); // every step tried and failed
            clock.Pass(60);
        }
        var warning = Assert.Single(log.Lines);
        Assert.Equal(LogLevel.Warning, warning.Level);
        Assert.Contains(nameof(UnauthorizedAccessException), warning.Text, StringComparison.Ordinal);
        Assert.DoesNotContain("entitlement.json", warning.Text, StringComparison.Ordinal); // no path, no exception message

        store.Failure = null;
        loop.Tick();
        clock.Pass(60);
        loop.Tick();
        Assert.Equal([LogLevel.Warning, LogLevel.Information], log.Lines.Select(l => l.Level));

        store.Failure = MemoryEntitlementStore.Error(typeof(IOException)); // a new series
        clock.Pass(600);
        loop.Tick();
        clock.Pass(60);
        loop.Tick();
        Assert.Equal([LogLevel.Warning, LogLevel.Information, LogLevel.Warning], log.Lines.Select(l => l.Level));
        Assert.Contains(nameof(IOException), log.Lines[^1].Text, StringComparison.Ordinal);
    }

    [Theory]
    [InlineData(typeof(IOException))]
    [InlineData(typeof(UnauthorizedAccessException))]
    public async Task Stopping_does_not_throw_when_the_last_save_fails(Type error)
    {
        var (loop, tracker, _, store, _) = Create();
        using var _l = loop;
        await loop.StartAsync(CancellationToken.None);
        store.Failure = MemoryEntitlementStore.Error(error);
        await loop.StopAsync(CancellationToken.None);
        Assert.Equal(1, store.Attempts);
        Assert.Equal(error.Name, tracker.SaveError);
    }
}
