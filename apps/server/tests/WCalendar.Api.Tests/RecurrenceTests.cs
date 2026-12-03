using WCalendar.Api.Events;
using WCalendar.Infrastructure.Persistence;

namespace WCalendar.Api.Tests;

public sealed class RecurrenceTests
{
    private static CalendarEvent Timed(string start, string rule, string zone = "Europe/Berlin") => new()
    {
        Title = "t",
        TimezoneId = zone,
        StartAtUtc = DateTime.Parse(start, null, System.Globalization.DateTimeStyles.AdjustToUniversal | System.Globalization.DateTimeStyles.AssumeUniversal),
        EndAtUtc = DateTime.Parse(start, null, System.Globalization.DateTimeStyles.AdjustToUniversal | System.Globalization.DateTimeStyles.AssumeUniversal).AddHours(1),
        RecurrenceRule = rule,
    };

    [Fact]
    public void Weekly_keeps_wall_time_across_daylight_saving()
    {
        // 09:00 in Berlin: UTC+1 in March before the 29th, UTC+2 after.
        var keys = Instances.Of(Timed("2026-03-23T08:00:00Z", "FREQ=WEEKLY;COUNT=2")).Select(i => i.Key).ToList();
        Assert.Equal(["2026-03-23T08:00:00.000Z", "2026-03-30T07:00:00.000Z"], keys);
    }

    [Fact]
    public void A_wall_time_in_the_spring_gap_moves_forward()
    {
        // 02:30 does not exist in Berlin on 2026-03-29; it becomes 03:30 CEST (01:30Z).
        var keys = Instances.Of(Timed("2026-03-28T01:30:00Z", "FREQ=DAILY;COUNT=3")).Select(i => i.Key).ToList();
        Assert.Equal(["2026-03-28T01:30:00.000Z", "2026-03-29T01:30:00.000Z", "2026-03-30T00:30:00.000Z"], keys);
    }

    [Fact]
    public void An_ambiguous_autumn_wall_time_uses_the_first_occurrence()
    {
        // 02:30 happens twice in Berlin on 2026-10-25: the earlier one (CEST, 00:30Z) is used.
        var keys = Instances.Of(Timed("2026-10-24T00:30:00Z", "FREQ=DAILY;COUNT=3")).Select(i => i.Key).ToList();
        Assert.Equal(["2026-10-24T00:30:00.000Z", "2026-10-25T00:30:00.000Z", "2026-10-26T01:30:00.000Z"], keys);
    }

    [Fact]
    public void Southern_hemisphere_and_american_transitions_keep_wall_time()
    {
        // Sydney moves to UTC+11 on 2026-10-04: 08:00 local is 22:00Z, then 21:00Z.
        var sydney = Instances.Of(Timed("2026-10-02T22:00:00Z", "FREQ=DAILY;COUNT=3", "Australia/Sydney")).Select(i => i.Key);
        Assert.Equal(["2026-10-02T22:00:00.000Z", "2026-10-03T21:00:00.000Z", "2026-10-04T21:00:00.000Z"], sydney);

        // New York leaves DST on 2026-11-01: Mondays and Fridays at 18:00 local.
        var ny = Instances.Of(Timed("2026-10-26T22:00:00Z", "FREQ=WEEKLY;BYDAY=MO,FR;COUNT=4", "America/New_York")).Select(i => i.Key);
        Assert.Equal(["2026-10-26T22:00:00.000Z", "2026-10-30T22:00:00.000Z", "2026-11-02T23:00:00.000Z", "2026-11-06T23:00:00.000Z"], ny);
    }

    [Fact]
    public void Zones_without_daylight_saving_keep_the_same_instant_offset()
    {
        var keys = Instances.Of(Timed("2026-03-27T06:00:00Z", "FREQ=DAILY;COUNT=4", "Europe/Moscow")).Select(i => i.Key);
        Assert.Equal(["2026-03-27T06:00:00.000Z", "2026-03-28T06:00:00.000Z", "2026-03-29T06:00:00.000Z", "2026-03-30T06:00:00.000Z"], keys);
    }

    [Fact]
    public void Yearly_on_february_29th_happens_only_in_leap_years()
    {
        var keys = Instances.Of(Timed("2028-02-29T09:00:00Z", "FREQ=YEARLY;COUNT=2", "UTC")).Select(i => i.Key);
        Assert.Equal(["2028-02-29T09:00:00.000Z", "2032-02-29T09:00:00.000Z"], keys);
    }

    [Fact]
    public void Monthly_on_the_31st_skips_short_months_and_until_is_inclusive()
    {
        var keys = Instances.Of(Timed("2026-01-31T10:00:00Z", "FREQ=MONTHLY;UNTIL=20260531T100000Z", "UTC")).Select(i => i.Key).ToList();
        Assert.Equal(["2026-01-31T10:00:00.000Z", "2026-03-31T10:00:00.000Z", "2026-05-31T10:00:00.000Z"], keys);
    }

    [Fact]
    public void All_day_series_use_date_keys()
    {
        var master = new CalendarEvent
        {
            Title = "t",
            TimezoneId = "UTC",
            IsAllDay = true,
            StartDate = new DateOnly(2026, 12, 24),
            EndDateExclusive = new DateOnly(2026, 12, 25),
            RecurrenceRule = "FREQ=YEARLY;COUNT=2",
        };
        Assert.Equal(["2026-12-24", "2027-12-24"], Instances.Of(master).Select(i => i.Key));
        Assert.Equal(1, Instances.Find(master, "2027-12-24")!.Value.Index);
        Assert.Null(Instances.Find(master, "2027-12-25"));
    }

    [Theory]
    [InlineData("FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE")]
    [InlineData("FREQ=DAILY;COUNT=10")]
    [InlineData("FREQ=MONTHLY;UNTIL=20271231")]
    public void Rules_round_trip(string rule) =>
        Assert.Equal(rule, RecurrenceRule.Parse(rule).ToString());

    [Theory]
    [InlineData("FREQ=HOURLY")]
    [InlineData("FREQ=DAILY;COUNT=2;UNTIL=20270101")]
    [InlineData("COUNT=2")]
    [InlineData("FREQ=MONTHLY;BYDAY=MO")]
    public void Unsupported_rules_are_rejected(string rule) =>
        Assert.ThrowsAny<FormatException>(() => RecurrenceRule.Parse(rule));
}
