using Nexus.Agent.Account;
using Nexus.Core.Entitlements;

namespace Nexus.Tests;

/// <summary>REF-2: when the service asks the account server by itself. Pure calculation, no clock and no waiting.</summary>
public class RefreshScheduleTests
{
    private static readonly DateTimeOffset T0 = new(2026, 12, 22, 9, 0, 0, TimeSpan.Zero);
    private static readonly EntitlementStatus Pro = new(EntitlementState.Active, "pro", ["automations"], null);
    private static readonly EntitlementStatus Free = new(EntitlementState.Active, "free", [], null);
    private static readonly EntitlementStatus Revoked = new(EntitlementState.Revoked, "free", [], null);

    private double _random = 0.5;

    private RefreshSchedule Create() => new(T0, () => _random);

    private static TimeSpan Min(double minutes) => TimeSpan.FromMinutes(minutes);

    private static TimeSpan Hours(double hours) => TimeSpan.FromHours(hours);

    /// <summary>The first moment after <paramref name="from"/> a request is due (to a second).</summary>
    private static TimeSpan Wait(RefreshSchedule schedule, DateTimeOffset from, DateTimeOffset? issuedAt)
    {
        for (var s = 0; s <= 48 * 3600; s++)
        {
            if (schedule.IsDue(from.AddSeconds(s), issuedAt))
            {
                return TimeSpan.FromSeconds(s);
            }
        }
        return TimeSpan.MaxValue;
    }

    private static void Report(RefreshSchedule schedule, DateTimeOffset now, RefreshOutcome outcome, int retryAfter = 0,
        EntitlementStatus? before = null, EntitlementStatus? after = null) =>
        schedule.Report(now, new RefreshResult(outcome, retryAfter), before ?? Pro, after ?? Pro);

    [Theory]
    [InlineData(0.0, 1)]
    [InlineData(0.5, 2)]
    [InlineData(1.0, 3)]
    public void First_request_comes_1_to_3_minutes_after_start_when_it_is_time(double random, int minutes)
    {
        _random = random;
        Assert.Equal(Min(minutes), Wait(Create(), T0, issuedAt: null));
        Assert.Equal(Min(minutes), Wait(Create(), T0, issuedAt: T0.AddDays(-1)));
    }

    [Fact]
    public void Start_with_a_fresh_token_asks_nothing_until_its_period_ends()
    {
        Assert.Equal(Hours(11), Wait(Create(), T0, issuedAt: T0.AddHours(-1))); // period 12 h
    }

    [Theory]
    [InlineData(0.0, 10)]
    [InlineData(1.0, 14)]
    public void Period_is_10_to_14_hours(double random, int hours)
    {
        _random = random;
        var schedule = Create();
        Assert.Equal(Hours(hours), Wait(schedule, T0, issuedAt: T0));
        Report(schedule, T0, RefreshOutcome.Updated);
        Assert.Equal(Hours(hours), Wait(schedule, T0, issuedAt: T0));
    }

    [Fact]
    public void Period_is_chosen_again_after_every_answer()
    {
        _random = 0;
        var schedule = Create();
        Report(schedule, T0, RefreshOutcome.Updated);
        Assert.Equal(Hours(10), Wait(schedule, T0, T0));
        _random = 1;
        Report(schedule, T0, RefreshOutcome.Updated);
        Assert.Equal(Hours(14), Wait(schedule, T0, T0));
    }

    [Fact]
    public void Default_random_stays_inside_the_limits()
    {
        for (var i = 0; i < 200; i++)
        {
            var schedule = new RefreshSchedule(T0);
            Assert.False(schedule.IsDue(T0.AddMinutes(1).AddTicks(-1), null));
            Assert.True(schedule.IsDue(T0.AddMinutes(3), null));
            Assert.False(schedule.IsDue(T0.AddHours(10).AddTicks(-1), T0));
            Assert.True(schedule.IsDue(T0.AddHours(14), T0));
        }
    }

    [Fact]
    public void Fresh_token_taken_for_a_phone_moves_the_term()
    {
        var schedule = Create();
        Report(schedule, T0, RefreshOutcome.Updated);
        Assert.True(schedule.IsDue(T0.AddHours(12), issuedAt: T0));
        Assert.False(schedule.IsDue(T0.AddHours(12), issuedAt: T0.AddHours(6)));
        Assert.True(schedule.IsDue(T0.AddHours(18), issuedAt: T0.AddHours(6)));
    }

    [Fact]
    public void After_three_days_of_sleep_the_request_is_due_at_once()
    {
        var schedule = Create();
        Report(schedule, T0, RefreshOutcome.Updated);
        Assert.True(schedule.IsDue(T0.AddDays(3), issuedAt: T0));
    }

    [Fact]
    public void Clock_set_back_ends_the_pause_and_asks_when_the_token_is_from_the_future()
    {
        var schedule = Create();
        Report(schedule, T0, RefreshOutcome.Updated);
        Assert.False(schedule.IsDue(T0.AddMinutes(-5), issuedAt: T0)); // within the tolerance
        Assert.True(schedule.IsDue(T0.AddMinutes(-5).AddSeconds(-1), issuedAt: T0));
        Assert.True(schedule.IsDue(T0.AddYears(-1), issuedAt: T0));

        // The new pause counts from the new time: no request every minute.
        var back = T0.AddDays(-1);
        Report(schedule, back, RefreshOutcome.Offline);
        Assert.False(schedule.IsDue(back.AddSeconds(59), issuedAt: T0));
        Assert.True(schedule.IsDue(back.AddMinutes(1), issuedAt: T0));
    }

    [Fact]
    public void Offline_pauses_grow_to_an_hour_and_any_other_result_resets_them()
    {
        var schedule = Create();
        var now = T0;
        foreach (var minutes in new[] { 1, 5, 15, 60, 60, 60 })
        {
            Report(schedule, now, RefreshOutcome.Offline);
            Assert.Equal(Min(minutes), Wait(schedule, now, issuedAt: null));
            now += Min(minutes);
        }
        foreach (var other in new[] { RefreshOutcome.Updated, RefreshOutcome.Rejected, RefreshOutcome.RateLimited, RefreshOutcome.NotSignedIn, RefreshOutcome.Revoked })
        {
            Report(schedule, now, other);
            Report(schedule, now, RefreshOutcome.Offline);
            Assert.Equal(Min(1), Wait(schedule, now, issuedAt: null));
            Report(schedule, now, RefreshOutcome.Offline);
        }
    }

    [Theory]
    [InlineData(0.0, 48)]
    [InlineData(1.0, 72)]
    public void Offline_pause_is_spread_by_20_percent(double random, int seconds)
    {
        _random = random;
        var schedule = Create();
        Report(schedule, T0, RefreshOutcome.Offline);
        Assert.Equal(TimeSpan.FromSeconds(seconds), Wait(schedule, T0, issuedAt: null));
    }

    [Theory]
    [InlineData(3600, 0.0, 3600)]
    [InlineData(3600, 1.0, 4200)]
    [InlineData(1, 0.0, 60)]
    [InlineData(1, 1.0, 660)]
    public void Rate_limit_is_kept_with_a_random_addition(int retryAfter, double random, int seconds)
    {
        _random = random;
        var schedule = Create();
        Report(schedule, T0, RefreshOutcome.RateLimited, retryAfter);
        Assert.Equal(TimeSpan.FromSeconds(seconds), Wait(schedule, T0, issuedAt: null));
    }

    [Theory]
    [InlineData(RefreshOutcome.NotSignedIn)]
    [InlineData(RefreshOutcome.Revoked)]
    public void Without_a_sign_in_it_looks_once_an_hour(object outcome)
    {
        var schedule = Create();
        Report(schedule, T0, (RefreshOutcome)outcome);
        Assert.Equal(Hours(1), Wait(schedule, T0, issuedAt: null));
    }

    [Theory]
    [InlineData(RefreshOutcome.Rejected)]
    [InlineData(RefreshOutcome.Updated)] // the server answered, but the tracker did not take the token
    public void An_answer_that_leaves_the_old_token_waits_a_whole_period(object outcome)
    {
        var schedule = Create();
        Report(schedule, T0, (RefreshOutcome)outcome);
        Assert.Equal(Hours(12), Wait(schedule, T0, issuedAt: T0.AddDays(-2)));
        Assert.Equal(Hours(12), Wait(schedule, T0, issuedAt: null));
    }

    [Fact]
    public void Vanished_pro_is_checked_three_times_then_the_usual_period()
    {
        var schedule = Create();
        var now = T0;
        Report(schedule, now, RefreshOutcome.Updated, before: Pro, after: Free);
        for (var check = 1; check <= 3; check++)
        {
            Assert.Equal(Min(60), Wait(schedule, now, issuedAt: now)); // also with a fresh token
            now += Min(60);
            Report(schedule, now, RefreshOutcome.Updated, before: Free, after: Free);
        }
        Assert.Equal(Hours(12), Wait(schedule, now, issuedAt: now));
        now += Hours(12);
        Report(schedule, now, RefreshOutcome.Updated, before: Free, after: Free);
        Assert.Equal(Hours(12), Wait(schedule, now, issuedAt: now));

        // Pro came back and vanished again: a new series.
        Report(schedule, now, RefreshOutcome.Updated, before: Free, after: Pro);
        Assert.Equal(Hours(12), Wait(schedule, now, issuedAt: now));
        Report(schedule, now, RefreshOutcome.Updated, before: Pro, after: Free);
        Assert.Equal(Min(60), Wait(schedule, now, issuedAt: now));
    }

    [Theory]
    [InlineData(0.0, 48)]
    [InlineData(1.0, 72)]
    public void Check_of_a_vanished_pro_is_spread_and_survives_a_failure(double random, int minutes)
    {
        _random = random;
        var schedule = Create();
        Report(schedule, T0, RefreshOutcome.Updated, before: Pro, after: Free);
        Assert.Equal(Min(minutes), Wait(schedule, T0, issuedAt: T0));
        var later = T0 + Min(minutes);
        Report(schedule, later, RefreshOutcome.Offline, before: Free, after: Free);
        Assert.Equal(Min(random == 0 ? 0.8 : 1.2), Wait(schedule, later, issuedAt: T0));
    }

    [Fact]
    public void Revocation_and_a_plan_that_was_free_before_are_not_checked_again()
    {
        var schedule = Create();
        Report(schedule, T0, RefreshOutcome.Updated, before: Pro, after: Revoked);
        Assert.Equal(Hours(12), Wait(schedule, T0, issuedAt: T0));
        Report(schedule, T0, RefreshOutcome.Updated, before: Free, after: Free);
        Assert.Equal(Hours(12), Wait(schedule, T0, issuedAt: T0));

        // A revocation in the middle of a series ends it.
        Report(schedule, T0, RefreshOutcome.Updated, before: Pro, after: Free);
        Report(schedule, T0, RefreshOutcome.Updated, before: Free, after: Revoked);
        Assert.Equal(Hours(12), Wait(schedule, T0, issuedAt: T0));
    }
}
