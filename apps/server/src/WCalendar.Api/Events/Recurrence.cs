using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;
using WCalendar.Api.Common;
using WCalendar.Infrastructure.Persistence;

namespace WCalendar.Api.Events;

public enum Frequency
{
    Daily,
    Weekly,
    Monthly,
    Yearly,
}

/// <summary>
/// The RRULE subset WCalendar supports, identical to the client
/// (apps/client/lib/features/events/domain/recurrence.dart): FREQ DAILY/WEEKLY/MONTHLY/YEARLY,
/// INTERVAL, BYDAY (weekly only, plain weekdays) and COUNT or UNTIL. Monthly/yearly rules skip
/// months without the start day. The series start is always the first instance.
/// </summary>
public sealed partial record RecurrenceRule(
    Frequency Frequency,
    int Interval,
    IReadOnlyList<int> Weekdays,
    int? Count,
    DateTime? Until,
    bool UntilIsDate)
{
    private static readonly string[] DayCodes = ["MO", "TU", "WE", "TH", "FR", "SA", "SU"];
    private const int MaxSteps = 200_000;

    public static RecurrenceRule Parse(string value)
    {
        ArgumentNullException.ThrowIfNull(value);
        var text = value.Trim();
        if (text.StartsWith("RRULE:", StringComparison.OrdinalIgnoreCase))
        {
            text = text[6..];
        }

        Frequency? frequency = null;
        var interval = 1;
        var weekdays = new SortedSet<int>();
        int? count = null;
        DateTime? until = null;
        var untilIsDate = false;
        foreach (var part in text.Split(';', StringSplitOptions.RemoveEmptyEntries))
        {
            var eq = part.IndexOf('=', StringComparison.Ordinal);
            if (eq <= 0)
            {
                throw new FormatException($"Invalid RRULE part '{part}'.");
            }

            var key = part[..eq].ToUpperInvariant();
            var val = part[(eq + 1)..].ToUpperInvariant();
            switch (key)
            {
                case "FREQ":
                    frequency = val switch
                    {
                        "DAILY" => Frequency.Daily,
                        "WEEKLY" => Frequency.Weekly,
                        "MONTHLY" => Frequency.Monthly,
                        "YEARLY" => Frequency.Yearly,
                        _ => throw new FormatException($"Unsupported FREQ '{val}'."),
                    };
                    break;
                case "INTERVAL":
                    interval = PositiveInt(val, "INTERVAL");
                    break;
                case "BYDAY":
                    foreach (var code in val.Split(','))
                    {
                        var index = Array.IndexOf(DayCodes, code);
                        if (index < 0)
                        {
                            throw new FormatException($"Unsupported BYDAY '{code}'.");
                        }

                        weekdays.Add(index + 1);
                    }

                    break;
                case "COUNT":
                    count = PositiveInt(val, "COUNT");
                    break;
                case "UNTIL":
                    (until, untilIsDate) = ParseUntil(val);
                    break;
                case "WKST":
                    if (val != "MO")
                    {
                        throw new FormatException("Unsupported WKST.");
                    }

                    break;
                default:
                    throw new FormatException($"Unsupported RRULE part '{key}'.");
            }
        }

        if (frequency == null)
        {
            throw new FormatException("FREQ is required.");
        }

        if (weekdays.Count > 0 && frequency != Frequency.Weekly)
        {
            throw new FormatException("BYDAY is only supported for WEEKLY.");
        }

        if (count != null && until != null)
        {
            throw new FormatException("COUNT and UNTIL are exclusive.");
        }

        return new RecurrenceRule(frequency.Value, interval, [.. weekdays], count, until, untilIsDate);
    }

    public override string ToString()
    {
        var sb = new StringBuilder("FREQ=").Append(Frequency.ToString().ToUpperInvariant());
        if (Interval != 1)
        {
            sb.Append(";INTERVAL=").Append(Interval.ToString(CultureInfo.InvariantCulture));
        }

        if (Frequency == Frequency.Weekly && Weekdays.Count > 0)
        {
            sb.Append(";BYDAY=").Append(string.Join(',', Weekdays.Order().Select(d => DayCodes[d - 1])));
        }

        if (Count != null)
        {
            sb.Append(";COUNT=").Append(Count.Value.ToString(CultureInfo.InvariantCulture));
        }

        if (Until != null)
        {
            sb.Append(";UNTIL=").Append(UntilIsDate
                ? Until.Value.ToString("yyyyMMdd", CultureInfo.InvariantCulture)
                : Until.Value.ToString("yyyyMMdd'T'HHmmss'Z'", CultureInfo.InvariantCulture));
        }

        return sb.ToString();
    }

    /// <summary>Instance starts as wall values, ascending, honoring COUNT (UNTIL is checked by the caller).</summary>
    public IEnumerable<DateTime> WallStarts(DateTime start)
    {
        var emitted = 0;
        bool More() => Count == null || emitted < Count;
        DateTime At(DateTime day) => day.Date + start.TimeOfDay;

        switch (Frequency)
        {
            case Frequency.Daily:
                for (var k = 0; k < MaxSteps && More(); k++)
                {
                    emitted++;
                    yield return At(start.Date.AddDays((long)k * Interval));
                }

                break;

            case Frequency.Weekly:
                var days = Weekdays.Count == 0 ? [IsoDay(start)] : Weekdays.Order().ToList();
                var weekStart = start.Date.AddDays(1 - IsoDay(start));
                if (!days.Contains(IsoDay(start)))
                {
                    emitted++;
                    yield return start;
                }

                for (var w = 0; w < MaxSteps && More(); w++)
                {
                    foreach (var day in days)
                    {
                        var candidate = At(weekStart.AddDays((long)w * 7 * Interval + (day - 1)));
                        if (candidate < start)
                        {
                            continue;
                        }

                        if (!More())
                        {
                            yield break;
                        }

                        emitted++;
                        yield return candidate;
                    }
                }

                break;

            case Frequency.Monthly:
                for (var k = 0; k < MaxSteps && More(); k++)
                {
                    var month = new DateTime(start.Year, start.Month, 1).AddMonths(k * Interval);
                    if (start.Day > DateTime.DaysInMonth(month.Year, month.Month))
                    {
                        continue;
                    }

                    emitted++;
                    yield return At(new DateTime(month.Year, month.Month, start.Day));
                }

                break;

            case Frequency.Yearly:
                for (var k = 0; k < MaxSteps && More(); k++)
                {
                    var year = start.Year + k * Interval;
                    if (year > 9999)
                    {
                        yield break;
                    }

                    if (start.Day > DateTime.DaysInMonth(year, start.Month))
                    {
                        continue;
                    }

                    emitted++;
                    yield return At(new DateTime(year, start.Month, start.Day));
                }

                break;

            default:
                yield break;
        }
    }

    private static int IsoDay(DateTime d) => d.DayOfWeek == DayOfWeek.Sunday ? 7 : (int)d.DayOfWeek;

    private static int PositiveInt(string value, string name) =>
        int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out var n) && n >= 1
            ? n
            : throw new FormatException($"Invalid {name}.");

    private static (DateTime, bool) ParseUntil(string val)
    {
        var m = UntilPattern().Match(val);
        if (!m.Success)
        {
            throw new FormatException("Unsupported UNTIL.");
        }

        int G(int i) => int.Parse(m.Groups[i].Value, CultureInfo.InvariantCulture);
        return m.Groups[4].Success
            ? (new DateTime(G(1), G(2), G(3), G(4), G(5), G(6), DateTimeKind.Utc), false)
            : (new DateTime(G(1), G(2), G(3), 0, 0, 0, DateTimeKind.Unspecified), true);
    }

    [GeneratedRegex(@"^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})Z)?$")]
    private static partial Regex UntilPattern();
}

/// <summary>One instance of a series: its key and its original timing.</summary>
public sealed record Instance(string Key, DateTime? StartUtc, DateTime? EndUtc, DateOnly? StartDate, DateOnly? EndDateExclusive);

public static class Instances
{
    public static string KeyOf(DateTime instantUtc) =>
        instantUtc.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", CultureInfo.InvariantCulture);

    public static string KeyOf(DateOnly date) => date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

    /// <summary>Instances of a series master in order (lazy; bounded by COUNT, UNTIL or the step limit).</summary>
    public static IEnumerable<Instance> Of(CalendarEvent master)
    {
        ArgumentNullException.ThrowIfNull(master);
        var rule = RecurrenceRule.Parse(master.RecurrenceRule ?? throw new InvalidOperationException("Not a series."));
        if (master.IsAllDay)
        {
            var start = master.StartDate!.Value;
            var days = master.EndDateExclusive!.Value.DayNumber - start.DayNumber;
            foreach (var wall in rule.WallStarts(start.ToDateTime(TimeOnly.MinValue)))
            {
                var date = DateOnly.FromDateTime(wall);
                if (rule.Until != null && wall.Date > rule.Until.Value.Date)
                {
                    yield break;
                }

                yield return new Instance(KeyOf(date), null, null, date, date.AddDays(days));
            }

            yield break;
        }

        var zone = TimeZones.Find(master.TimezoneId);
        var duration = master.EndAtUtc!.Value - master.StartAtUtc!.Value;
        foreach (var wall in rule.WallStarts(TimeZones.ToWall(master.StartAtUtc.Value, zone)))
        {
            var instant = TimeZones.ToInstant(wall, zone);
            if (rule.Until != null && instant > rule.Until.Value)
            {
                yield break;
            }

            yield return new Instance(KeyOf(instant), instant, instant + duration, null, null);
        }
    }

    /// <summary>The instance with <paramref name="key"/> and how many instances come before it, or null.</summary>
    public static (Instance Instance, int Index)? Find(CalendarEvent master, string key)
    {
        var index = 0;
        foreach (var instance in Of(master))
        {
            var cmp = string.CompareOrdinal(instance.Key, key);
            if (cmp == 0)
            {
                return (instance, index);
            }

            if (cmp > 0)
            {
                return null;
            }

            index++;
        }

        return null;
    }
}
