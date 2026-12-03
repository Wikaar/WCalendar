using Microsoft.EntityFrameworkCore;
using WCalendar.Infrastructure.Persistence;

namespace WCalendar.Api.Common;

/// <summary>
/// Calendar authorization. The membership table is the only source (docs/DATA_MODEL.md):
/// no live membership → 404 (the calendar is invisible), too low a role → 403.
/// </summary>
public sealed class Access(WCalendarDbContext db)
{
    public static int Rank(string role) => role switch
    {
        Roles.Owner => 2,
        Roles.Editor => 1,
        _ => 0,
    };

    /// <summary>Live memberships of <paramref name="userId"/> in calendars that are not deleted.</summary>
    public IQueryable<CalendarMember> Memberships(Guid userId) =>
        db.CalendarMembers.Where(m => m.UserId == userId && m.DeletedAt == null
            && db.Calendars.Any(c => c.Id == m.CalendarId && c.DeletedAt == null));

    public async Task<string?> RoleAsync(Guid userId, Guid calendarId, CancellationToken ct) =>
        await Memberships(userId)
            .Where(m => m.CalendarId == calendarId)
            .Select(m => m.Role)
            .FirstOrDefaultAsync(ct).ConfigureAwait(false);

    /// <summary>The calendar (tracked) if the user holds at least <paramref name="minRole"/>.</summary>
    public async Task<(Calendar Calendar, string Role)> RequireAsync(Guid userId, Guid calendarId, string minRole, CancellationToken ct)
    {
        var role = await RoleAsync(userId, calendarId, ct).ConfigureAwait(false) ?? throw ApiException.NotFound();
        if (Rank(role) < Rank(minRole))
        {
            throw ApiException.Forbidden(minRole == Roles.Owner
                ? "Only the owner can do this."
                : "You can only view this calendar.");
        }

        var calendar = await db.Calendars.FirstAsync(c => c.Id == calendarId, ct).ConfigureAwait(false);
        return (calendar, role);
    }

    /// <summary>For writes to events: editor or owner, and the calendar is not archived.</summary>
    public async Task<Calendar> RequireWritableAsync(Guid userId, Guid calendarId, CancellationToken ct)
    {
        var (calendar, _) = await RequireAsync(userId, calendarId, Roles.Editor, ct).ConfigureAwait(false);
        return calendar.IsArchived
            ? throw new ApiException(StatusCodes.Status422UnprocessableEntity, "CALENDAR_ARCHIVED",
                "The calendar is archived. Restore it to make changes.")
            : calendar;
    }
}
