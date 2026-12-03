namespace WCalendar.Api.Common;

/// <summary>
/// IANA zones and wall-clock conversion. Wall values are <see cref="DateTime"/>s of kind
/// Unspecified ("the clock shows"), instants are UTC. Matches the client's rules: times in a
/// DST gap move forward, ambiguous times use the first occurrence.
/// </summary>
public static class TimeZones
{
    public static bool IsValid(string id) => TryFind(id) != null;

    public static TimeZoneInfo Find(string id) =>
        TryFind(id) ?? throw ApiException.Invalid("timezoneId", "Unknown IANA time zone.");

    private static TimeZoneInfo? TryFind(string? id)
    {
        if (string.IsNullOrWhiteSpace(id))
        {
            return null;
        }

        if (id is "UTC" or "Etc/UTC")
        {
            return TimeZoneInfo.Utc;
        }

        try
        {
            var zone = TimeZoneInfo.FindSystemTimeZoneById(id);

            // Windows ids are accepted by .NET too; the API speaks IANA only.
            return zone.HasIanaId ? zone : null;
        }
        catch (TimeZoneNotFoundException)
        {
            return null;
        }
        catch (InvalidTimeZoneException)
        {
            return null;
        }
    }

    public static DateTime ToWall(DateTime instantUtc, TimeZoneInfo zone)
    {
        ArgumentNullException.ThrowIfNull(zone);
        var wall = TimeZoneInfo.ConvertTimeFromUtc(DateTime.SpecifyKind(instantUtc, DateTimeKind.Utc), zone);
        return DateTime.SpecifyKind(wall, DateTimeKind.Unspecified);
    }

    public static DateTime ToInstant(DateTime wall, TimeZoneInfo zone)
    {
        ArgumentNullException.ThrowIfNull(zone);
        var value = DateTime.SpecifyKind(wall, DateTimeKind.Unspecified);
        if (zone.IsInvalidTime(value))
        {
            // In a DST gap: use the offset from before the gap, which moves the time forward
            // by the gap length (02:30 → 03:30 in Europe/Berlin), like the client.
            var before = zone.GetUtcOffset(value.AddHours(-12));
            return DateTime.SpecifyKind(value - before, DateTimeKind.Utc);
        }

        if (zone.IsAmbiguousTime(value))
        {
            var offsets = zone.GetAmbiguousTimeOffsets(value);
            var first = offsets.Max();
            return DateTime.SpecifyKind(value - first, DateTimeKind.Utc);
        }

        return TimeZoneInfo.ConvertTimeToUtc(value, zone);
    }
}
