using Nexus.Core.Entitlements;

namespace Nexus.Tests;

internal sealed class FakeEntitlementClock(long unixSeconds) : IEntitlementClock
{
    public long Wall { get; set; } = unixSeconds;
    public TimeSpan Mono { get; set; }

    public DateTimeOffset UtcNow => DateTimeOffset.FromUnixTimeSeconds(Wall);
    public TimeSpan Monotonic => Mono;

    /// <summary>Real time passes: wall and monotonic together.</summary>
    public void Pass(long seconds)
    {
        Wall += seconds;
        Mono += TimeSpan.FromSeconds(seconds);
    }
}

internal sealed class MemoryEntitlementStore : IEntitlementStore
{
    public EntitlementRecord? Saved { get; set; }
    public int Saves { get; private set; }

    /// <summary>Every call of Save, failed ones included.</summary>
    public int Attempts { get; private set; }

    /// <summary>While set, every Save throws it (see <see cref="Error"/>).</summary>
    public Exception? Failure { get; set; }

    /// <summary>What the file store throws: disk full, file held by an antivirus. Like the real one, the message has the path.</summary>
    public static Exception Error(Type type) => (Exception)Activator.CreateInstance(type, @"C:\ProgramData\NexusPC\entitlement.json.tmp")!;

    public EntitlementRecord? Load() => Saved;

    public void Save(EntitlementRecord record)
    {
        Attempts++;
        if (Failure is not null)
        {
            throw Failure;
        }
        Saved = record;
        Saves++;
    }

    public int Deletes { get; private set; }

    /// <summary>While set, every Delete throws it.</summary>
    public Exception? DeleteFailure { get; set; }

    public void Delete()
    {
        Deletes++;
        if (DeleteFailure is not null)
        {
            throw DeleteFailure;
        }
        Saved = null;
    }
}

/// <summary>E5: clock rollback, stale tokens, revocation, grace budget.</summary>
public class EntitlementTrackerTests
{
    private static (EntitlementTracker Tracker, FakeEntitlementClock Clock, MemoryEntitlementStore Store, Guid PcId, System.Text.Json.JsonDocument Doc) Create(long? now = null, MemoryEntitlementStore? store = null)
    {
        var doc = EntitlementVerifierTests.Fixture();
        var clock = new FakeEntitlementClock(now ?? EntitlementVerifierTests.Now(doc));
        store ??= new MemoryEntitlementStore();
        var pcId = EntitlementVerifierTests.PcId(doc);
        return (new EntitlementTracker(new EntitlementVerifier(EntitlementVerifierTests.TestTrust(doc)), pcId, store, clock), clock, store, pcId, doc);
    }

    private static string Token(System.Text.Json.JsonDocument doc, Guid pcId, long iat, long life = 86_400, long grace = 604_800) =>
        EntitlementVerifierTests.Sign(doc, EntitlementVerifierTests.Payload(pcId, iat, iat + life, iat + life + grace));

    [Fact]
    public void No_token_is_free_none()
    {
        var (t, _, _, _, doc) = Create();
        using var _d = doc;
        Assert.Equal(EntitlementState.None, t.Current.State);
        Assert.Equal("free", t.Current.Plan);
        Assert.Empty(t.Current.Features);
    }

    [Fact]
    public void Active_then_grace_then_expired()
    {
        var (t, clock, _, pc, doc) = Create();
        using var _d = doc;
        Assert.True(t.Accept(Token(doc, pc, clock.Wall)).Ok);
        Assert.Equal(EntitlementState.Active, t.Current.State);
        Assert.True(t.Current.Has(PlanPolicy.Automations));
        clock.Pass(86_401);
        Assert.Equal(EntitlementState.Grace, t.Current.State);
        Assert.True(t.Current.Has(PlanPolicy.Automations));
        clock.Pass(604_800);
        Assert.Equal(EntitlementState.Expired, t.Current.State);
        Assert.Equal("free", t.Current.Plan);
        Assert.False(t.Current.Has(PlanPolicy.Automations));
    }

    [Fact]
    public void Clock_set_back_forfeits_grace_until_a_newer_token()
    {
        var (t, clock, store, pc, doc) = Create();
        using var _d = doc;
        var iat = clock.Wall;
        Assert.True(t.Accept(Token(doc, pc, iat)).Ok);
        clock.Pass(86_400 + 3600); // in grace
        Assert.Equal(EntitlementState.Grace, t.Current.State);
        clock.Wall -= 86_400; // set back a day: wall says "active" again
        Assert.Equal(EntitlementState.Expired, t.Current.State);
        Assert.True(store.Saved!.ClockRolledBack); // saved at once

        // Restart keeps it.
        var again = new EntitlementTracker(new EntitlementVerifier(EntitlementVerifierTests.TestTrust(doc)), pc, store, clock);
        Assert.Equal(EntitlementState.Expired, again.Current.State);

        // A token with the same iat does not lift it; a newer one does.
        clock.Wall += 86_400;
        Assert.True(again.Accept(Token(doc, pc, clock.Wall)).Ok);
        Assert.Equal(EntitlementState.Active, again.Current.State);
    }

    [Fact]
    public void Clock_held_back_does_not_extend_the_term_uptime_budget()
    {
        var (t, clock, _, pc, doc) = Create();
        using var _d = doc;
        Assert.True(t.Accept(Token(doc, pc, clock.Wall, grace: 0)).Ok);
        // The service runs 25 h, but the wall clock is kept still (moved back a little every few minutes).
        clock.Mono += TimeSpan.FromHours(25);
        Assert.Equal(EntitlementState.Expired, t.Current.State);
    }

    [Fact]
    public void Clock_moved_forward_ends_grace_early()
    {
        var (t, clock, _, pc, doc) = Create();
        using var _d = doc;
        Assert.True(t.Accept(Token(doc, pc, clock.Wall)).Ok);
        clock.Wall += 9 * 86_400;
        Assert.Equal(EntitlementState.Expired, t.Current.State);
        clock.Wall -= 9 * 86_400; // back again: still not active (latest seen time and rollback)
        Assert.Equal(EntitlementState.Expired, t.Current.State);
    }

    [Fact]
    public void Older_signed_token_is_refused_and_changes_nothing()
    {
        var (t, clock, store, pc, doc) = Create();
        using var _d = doc;
        var old = Token(doc, pc, clock.Wall - 3600);
        var fresh = Token(doc, pc, clock.Wall);
        Assert.True(t.Accept(fresh).Ok);
        var before = store.Saved;
        Assert.Equal(EntitlementTracker.StaleReason, t.Accept(old).Reason);
        Assert.Equal(before!.MaxIat, t.Record.MaxIat);
        Assert.Equal(fresh, t.Record.Token);
    }

    [Fact]
    public void Rejected_token_does_not_touch_max_iat_or_last_seen()
    {
        var (t, clock, _, pc, doc) = Create();
        using var _d = doc;
        var before = t.Record;
        var wrongPc = EntitlementVerifierTests.Sign(doc, EntitlementVerifierTests.Payload(Guid.NewGuid(), clock.Wall + 100, clock.Wall + 200, clock.Wall + 300));
        Assert.Equal(EntitlementReason.PcId, t.Accept(wrongPc).Reason);
        Assert.Equal(before.MaxIat, t.Record.MaxIat);
        Assert.Equal(before.LastSeen, t.Record.LastSeen);
        Assert.Equal(EntitlementState.None, t.Current.State);
        _ = pc;
    }

    [Fact]
    public void Revoked_is_free_at_once_without_grace_until_a_newer_token()
    {
        var (t, clock, store, pc, doc) = Create();
        using var _d = doc;
        var token = Token(doc, pc, clock.Wall);
        Assert.True(t.Accept(token).Ok);
        t.MarkRevoked();
        Assert.Equal(EntitlementState.Revoked, t.Current.State);
        Assert.Null(t.Current.ValidUntil);
        Assert.False(t.Current.Has(PlanPolicy.Automations));
        Assert.Equal(EntitlementTracker.StaleReason, t.Accept(token).Reason); // same iat: no
        var restarted = new EntitlementTracker(new EntitlementVerifier(EntitlementVerifierTests.TestTrust(doc)), pc, store, clock);
        Assert.Equal(EntitlementState.Revoked, restarted.Current.State);
        clock.Pass(60);
        Assert.True(restarted.Accept(Token(doc, pc, clock.Wall)).Ok);
        Assert.Equal(EntitlementState.Active, restarted.Current.State);
    }

    [Fact]
    public void Stored_token_is_reverified_on_load_and_dropped_if_it_fails()
    {
        var (t, clock, store, pc, doc) = Create();
        using var _d = doc;
        Assert.True(t.Accept(Token(doc, pc, clock.Wall)).Ok);
        var empty = new EntitlementTrust([], [], "nexus-test-issuer");
        var reloaded = new EntitlementTracker(new EntitlementVerifier(empty), pc, store, clock);
        Assert.Equal(EntitlementState.None, reloaded.Current.State);
    }

    [Fact]
    public void Last_seen_is_saved_periodically_not_on_every_tick()
    {
        var (t, clock, store, _, doc) = Create();
        using var _d = doc;
        var saves = store.Saves;
        clock.Pass(60);
        t.Tick();
        Assert.Equal(saves, store.Saves);
        clock.Pass((long)EntitlementTracker.SaveInterval.TotalSeconds);
        t.Tick();
        Assert.True(store.Saves > saves);
        Assert.Equal(clock.Wall, store.Saved!.LastSeen);
    }

    [Fact]
    public void File_bytes_are_counted_and_never_refused_without_a_limit()
    {
        var (t, _, _, _, doc) = Create();
        using var _d = doc;
        Assert.True(t.TryUseFileBytes(1_000_000, PlanPolicy.FreeFileBytesPerDay, out _));
        Assert.Equal(1_000_000, t.Record.FileBytes);
        Assert.False(t.TryUseFileBytes(10, 1_000_005, out var limit));
        Assert.Equal(1_000_005, limit);
    }

    private const long FreeLimit = 524_288_000;

    [Fact]
    public void Free_file_limit_is_500_MiB_for_both_directions()
    {
        Assert.Equal(FreeLimit, PlanPolicy.FreeFileBytesPerDay);
        Assert.True(PlanPolicy.IsFileTransfer("files.upload.chunk"));
        Assert.True(PlanPolicy.IsFileTransfer("files.read"));
    }

    [Fact]
    public void Free_file_limit_allows_exactly_500_MiB_and_refuses_one_byte_more()
    {
        var (t, _, _, _, doc) = Create();
        using var _d = doc;
        Assert.True(t.TryUseFileBytes(FreeLimit - 1, PlanPolicy.FreeFileBytesPerDay, out _));
        Assert.True(t.TryUseFileBytes(1, PlanPolicy.FreeFileBytesPerDay, out _));
        Assert.Equal(FreeLimit, t.Record.FileBytes);
        Assert.False(t.TryUseFileBytes(1, PlanPolicy.FreeFileBytesPerDay, out var limit));
        Assert.Equal(FreeLimit, limit);
        Assert.Equal(FreeLimit, t.Record.FileBytes); // a refused request is not counted
    }

    [Fact]
    public void Pro_with_files_unlimited_has_no_file_limit()
    {
        var (t, clock, _, pc, doc) = Create();
        using var _d = doc;
        var token = EntitlementVerifierTests.Sign(doc, EntitlementVerifierTests.Payload(pc, clock.Wall, clock.Wall + 86_400, clock.Wall + 90_000, features: "\"files.unlimited\""));
        Assert.True(t.Accept(token).Ok);
        Assert.True(t.TryUseFileBytes(FreeLimit, PlanPolicy.FreeFileBytesPerDay, out _));
        Assert.True(t.TryUseFileBytes(FreeLimit * 4, PlanPolicy.FreeFileBytesPerDay, out _));
    }

    [Fact]
    public void Token_without_files_unlimited_keeps_the_free_file_limit()
    {
        var (t, clock, _, pc, doc) = Create();
        using var _d = doc;
        Assert.True(t.Accept(Token(doc, pc, clock.Wall)).Ok);
        Assert.False(t.TryUseFileBytes(FreeLimit + 1, PlanPolicy.FreeFileBytesPerDay, out _));
    }

    [Fact]
    public void Free_file_limit_resets_on_the_next_utc_day()
    {
        var (t, clock, _, _, doc) = Create();
        using var _d = doc;
        clock.Wall = (clock.Wall / 86_400 * 86_400) + 86_399; // last second of a UTC day
        Assert.True(t.TryUseFileBytes(FreeLimit, PlanPolicy.FreeFileBytesPerDay, out _));
        Assert.False(t.TryUseFileBytes(1, PlanPolicy.FreeFileBytesPerDay, out _));
        clock.Pass(1); // 00:00:00 UTC
        Assert.True(t.TryUseFileBytes(FreeLimit, PlanPolicy.FreeFileBytesPerDay, out _));
        Assert.Equal(FreeLimit, t.Record.FileBytes);
    }

    // ---- ENT-SAVE-1: entitlement.json cannot be written ----

    [Theory]
    [InlineData(typeof(IOException))]
    [InlineData(typeof(UnauthorizedAccessException))]
    public void Failing_saves_do_not_break_the_plan_checks(Type error)
    {
        var (t, clock, store, pc, doc) = Create();
        using var _d = doc;
        Assert.True(t.Accept(Token(doc, pc, clock.Wall)).Ok);
        Assert.Null(t.SaveError);
        store.Failure = MemoryEntitlementStore.Error(error);
        var attempts = store.Attempts;

        // Each call comes when a save is due, so each one meets the failure itself.
        clock.Pass((long)EntitlementTracker.SaveInterval.TotalSeconds);
        t.Tick();
        Assert.Equal(++attempts, store.Attempts);
        Assert.Equal(error.Name, t.SaveError);

        clock.Pass(60);
        var status = t.Current;
        Assert.Equal(++attempts, store.Attempts);
        Assert.Equal((EntitlementState.Active, "pro"), (status.State, status.Plan));

        clock.Pass(60);
        Assert.True(t.TryUseFileBytes(1000, PlanPolicy.FreeFileBytesPerDay, out _));
        Assert.Equal(++attempts, store.Attempts);
        Assert.Equal(1000, t.Record.FileBytes);

        t.Flush();
        Assert.Equal(++attempts, store.Attempts);
        Assert.Equal(error.Name, t.SaveError);
        Assert.Equal((EntitlementState.Active, "pro"), (t.Current.State, t.Current.Plan));
    }

    [Fact]
    public void Failed_save_is_tried_again_once_a_minute_and_after_success_every_10_minutes()
    {
        var (t, clock, store, pc, doc) = Create();
        using var _d = doc;
        Assert.True(t.Accept(Token(doc, pc, clock.Wall)).Ok);
        store.Failure = MemoryEntitlementStore.Error(typeof(IOException));
        clock.Pass(600);
        t.Tick();
        Assert.NotNull(t.SaveError);
        var attempts = store.Attempts;

        for (var second = 1; second <= 59; second++)
        {
            clock.Pass(1);
            _ = t.Current;
            _ = t.Current;
        }
        Assert.Equal(attempts, store.Attempts);
        clock.Pass(1); // 60 s after the failed try
        for (var i = 0; i < 100; i++)
        {
            _ = t.Current;
        }
        Assert.Equal(attempts + 1, store.Attempts);

        Assert.True(t.TryUseFileBytes(5000, PlanPolicy.FreeFileBytesPerDay, out _));
        store.Failure = null;
        clock.Pass(60);
        t.Tick();
        Assert.Null(t.SaveError);
        Assert.Equal(attempts + 2, store.Attempts);
        Assert.Equal((clock.Wall, 720_000L, 5000L), (store.Saved!.LastSeen, store.Saved.UptimeMs, store.Saved.FileBytes)); // nothing was lost

        clock.Pass(599);
        _ = t.Current;
        Assert.Equal(attempts + 2, store.Attempts);
        clock.Pass(1);
        _ = t.Current;
        Assert.Equal(attempts + 3, store.Attempts);
    }

    [Theory]
    [InlineData(typeof(IOException))]
    [InlineData(typeof(UnauthorizedAccessException))]
    public void Revocation_counts_at_once_and_reaches_the_file_when_saving_works_again(Type error)
    {
        var (t, clock, store, pc, doc) = Create();
        using var _d = doc;
        var token = Token(doc, pc, clock.Wall);
        Assert.True(t.Accept(token).Ok);
        store.Failure = store.DeleteFailure = MemoryEntitlementStore.Error(error); // the old file cannot be removed either
        t.MarkRevoked();
        Assert.Equal(1, store.Deletes);
        Assert.Equal((EntitlementState.Revoked, "free"), (t.Current.State, t.Current.Plan));
        Assert.Equal(EntitlementTracker.StaleReason, t.Accept(token).Reason);
        Assert.False(store.Saved!.Revoked);

        store.Failure = null;
        clock.Mono += EntitlementTracker.SaveRetryInterval; // nothing else changed: the failed save itself is repeated
        t.Tick();
        Assert.Null(t.SaveError);
        Assert.True(store.Saved!.Revoked);
        Assert.Null(store.Saved.Token);
        Assert.Equal(EntitlementTracker.StaleReason, t.Accept(token).Reason);
    }

    [Theory]
    [InlineData(typeof(IOException))]
    [InlineData(typeof(UnauthorizedAccessException))]
    public void Clock_rollback_counts_at_once_and_reaches_the_file_when_saving_works_again(Type error)
    {
        var (t, clock, store, pc, doc) = Create();
        using var _d = doc;
        Assert.True(t.Accept(Token(doc, pc, clock.Wall)).Ok);
        clock.Pass(86_400 + 3600);
        Assert.Equal(EntitlementState.Grace, t.Current.State);
        store.Failure = MemoryEntitlementStore.Error(error);
        clock.Wall -= 86_400;
        Assert.Equal(EntitlementState.Expired, t.Current.State);
        clock.Wall += 86_400; // the right time again does not bring the grace back
        Assert.Equal(EntitlementState.Expired, t.Current.State);
        Assert.False(store.Saved!.ClockRolledBack);
        Assert.Equal(0, store.Deletes); // only a revocation removes the file

        store.Failure = null;
        clock.Pass(60);
        t.Tick();
        Assert.Null(t.SaveError);
        Assert.True(store.Saved!.ClockRolledBack);
        Assert.Equal(EntitlementState.Expired, t.Current.State);
    }

    [Theory]
    [InlineData(typeof(IOException))]
    [InlineData(typeof(UnauthorizedAccessException))]
    public void New_token_counts_at_once_and_reaches_the_file_when_saving_works_again(Type error)
    {
        var (t, clock, store, pc, doc) = Create();
        using var _d = doc;
        var old = Token(doc, pc, clock.Wall);
        Assert.True(t.Accept(old).Ok);
        store.Failure = MemoryEntitlementStore.Error(error);
        clock.Pass(3600);
        var iat = clock.Wall;
        var fresh = Token(doc, pc, iat);
        Assert.True(t.Accept(fresh).Ok);
        Assert.Equal((EntitlementState.Active, DateTimeOffset.FromUnixTimeSeconds(iat + 86_400)), (t.Current.State, t.Current.ValidUntil));
        Assert.Equal(EntitlementTracker.StaleReason, t.Accept(old).Reason);
        Assert.Equal(old, store.Saved!.Token);

        store.Failure = null;
        clock.Pass(60);
        t.Tick();
        Assert.Null(t.SaveError);
        Assert.Equal((fresh, iat), (store.Saved!.Token, store.Saved.MaxIat));
    }

    [Theory]
    [InlineData(typeof(IOException))]
    [InlineData(typeof(UnauthorizedAccessException))]
    public void Failed_save_in_the_constructor_does_not_throw_and_the_rollback_mark_counts(Type error)
    {
        var (t, clock, store, pc, doc) = Create();
        using var _d = doc;
        Assert.True(t.Accept(Token(doc, pc, clock.Wall)).Ok);
        clock.Pass(86_400 + 3600);
        Assert.Equal(EntitlementState.Grace, t.Current.State); // LastSeen saved
        clock.Wall -= 7200;
        store.Failure = MemoryEntitlementStore.Error(error);

        var restarted = new EntitlementTracker(new EntitlementVerifier(EntitlementVerifierTests.TestTrust(doc)), pc, store, clock);
        Assert.Equal(error.Name, restarted.SaveError);
        Assert.Equal(EntitlementState.Expired, restarted.Current.State);

        store.Failure = null;
        clock.Pass(60);
        restarted.Tick();
        Assert.Null(restarted.SaveError);
        Assert.True(store.Saved!.ClockRolledBack);
    }

    // ---- REF-2 ----

    [Fact]
    public void Revocation_that_cannot_be_saved_removes_the_file_so_a_restart_is_free()
    {
        var dir = Directory.CreateTempSubdirectory("nexus-ent-").FullName;
        AgentTestHost.TrustTestAccount(); // on Windows the file is SYSTEM-only; in tests the test account too
        using var doc = EntitlementVerifierTests.Fixture();
        try
        {
            var clock = new FakeEntitlementClock(EntitlementVerifierTests.Now(doc));
            var pc = EntitlementVerifierTests.PcId(doc);
            var store = new Nexus.Agent.Storage.EntitlementFileStore(dir);
            EntitlementTracker Start() => new(new EntitlementVerifier(EntitlementVerifierTests.TestTrust(doc)), pc, store, clock);
            var t = Start();
            Assert.True(t.Accept(Token(doc, pc, clock.Wall)).Ok);
            Assert.True(File.Exists(store.FilePath));
            var blocker = Directory.CreateDirectory(store.FilePath + ".tmp"); // every save fails

            t.MarkRevoked();
            Assert.NotNull(t.SaveError);
            Assert.False(File.Exists(store.FilePath));
            Assert.Equal((EntitlementState.None, "free"), (Start().Current.State, Start().Current.Plan));
            Assert.Equal(EntitlementState.Revoked, t.Current.State);

            blocker.Delete();
            clock.Pass(60);
            t.Tick();
            Assert.Null(t.SaveError);
            Assert.True(store.Load()!.Revoked);
            Assert.Equal(EntitlementState.Revoked, Start().Current.State);
        }
        finally
        {
            Directory.Delete(dir, recursive: true);
        }
    }

    [Fact]
    public void Saved_revocation_does_not_delete_the_file()
    {
        var (t, clock, store, pc, doc) = Create();
        using var _d = doc;
        Assert.True(t.Accept(Token(doc, pc, clock.Wall)).Ok);
        t.MarkRevoked();
        Assert.Equal(0, store.Deletes);
        Assert.True(store.Saved!.Revoked);
    }

    [Fact]
    public void Issued_at_is_the_time_of_what_is_in_force()
    {
        var (t, clock, store, pc, doc) = Create();
        using var _d = doc;
        Assert.Null(t.IssuedAt);
        var iat = clock.Wall - 30;
        Assert.True(t.Accept(Token(doc, pc, iat)).Ok);
        Assert.Equal(DateTimeOffset.FromUnixTimeSeconds(iat), t.IssuedAt);
        clock.Pass(9 * 86_400); // expired: still the last answer of the server
        Assert.Equal(EntitlementState.Expired, t.Current.State);
        Assert.Equal(DateTimeOffset.FromUnixTimeSeconds(iat), t.IssuedAt);

        // A saved token this build does not trust any more is dropped: ask at once.
        var otherKeys = new EntitlementTracker(new EntitlementVerifier(new EntitlementTrust([], [], "nexus-test-issuer")), pc,
            new MemoryEntitlementStore { Saved = store.Saved }, clock);
        Assert.Null(otherKeys.IssuedAt);

        t.MarkRevoked();
        Assert.Equal(DateTimeOffset.FromUnixTimeSeconds(iat), t.IssuedAt);
        var restarted = new EntitlementTracker(new EntitlementVerifier(EntitlementVerifierTests.TestTrust(doc)), pc, store, clock);
        Assert.Equal(DateTimeOffset.FromUnixTimeSeconds(iat), restarted.IssuedAt);
    }

    [Fact]
    public void Issued_at_is_null_after_a_revocation_without_any_token()
    {
        var (t, _, _, _, doc) = Create();
        using var _d = doc;
        t.MarkRevoked();
        Assert.Equal(EntitlementState.Revoked, t.Current.State);
        Assert.Null(t.IssuedAt);
    }

    [Fact]
    public void Grace_and_expiry_run_on_while_saving_fails()
    {
        var (t, clock, store, pc, doc) = Create();
        using var _d = doc;
        Assert.True(t.Accept(Token(doc, pc, clock.Wall)).Ok);
        store.Failure = MemoryEntitlementStore.Error(typeof(IOException));
        clock.Pass(86_401);
        Assert.Equal((EntitlementState.Grace, "pro"), (t.Current.State, t.Current.Plan));
        clock.Pass(604_800);
        Assert.Equal((EntitlementState.Expired, "free"), (t.Current.State, t.Current.Plan));
        Assert.NotNull(t.SaveError);
    }
}
