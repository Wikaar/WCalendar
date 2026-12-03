using System.Security.Claims;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using WCalendar.Api.Common;
using WCalendar.Infrastructure.Persistence;

namespace WCalendar.Api.Calendars;

public sealed record CalendarDto(
    Guid Id,
    string Name,
    string? Description,
    string ColorHex,
    string? Timezone,
    bool IsDefault,
    bool IsArchived,
    Guid OwnerUserId,
    string Role,
    long Version,
    DateTime CreatedAt,
    DateTime UpdatedAt)
{
    public static CalendarDto From(Calendar c, string role) =>
        new(c.Id, c.Name, c.Description, c.ColorHex, c.Timezone, c.IsDefault, c.IsArchived, c.OwnerUserId, role, c.Version, c.CreatedAt, c.UpdatedAt);
}

public sealed class CalendarService(WCalendarDbContext db, Access access, TimeProvider time)
{
    private DateTime Now => time.GetUtcNow().UtcDateTime;

    public async Task<IReadOnlyList<CalendarDto>> ListAsync(Guid userId, CancellationToken ct)
    {
        var rows = await access.Memberships(userId)
            .Join(db.Calendars, m => m.CalendarId, c => c.Id, (m, c) => new { c, m.Role })
            .OrderByDescending(x => x.c.IsDefault).ThenBy(x => x.c.CreatedAt)
            .AsNoTracking()
            .ToListAsync(ct).ConfigureAwait(false);
        return [.. rows.Select(x => CalendarDto.From(x.c, x.Role))];
    }

    public async Task<CalendarDto> GetAsync(Guid userId, Guid id, CancellationToken ct)
    {
        var (calendar, role) = await access.RequireAsync(userId, id, Roles.Viewer, ct).ConfigureAwait(false);
        return CalendarDto.From(calendar, role);
    }

    public async Task<MutationResult> CreateAsync(Guid userId, Patch body, CancellationToken ct)
    {
        var now = Now;
        var calendar = new Calendar
        {
            Id = Guid.CreateVersion7(),
            OwnerUserId = userId,
            Name = body.RequiredText("name", 100),
            Description = body.Text("description", 1000),
            ColorHex = body.Color("colorHex") ?? throw ApiException.Invalid("colorHex", "Required."),
            Timezone = Zone(body),
            CreatedAt = now,
            UpdatedAt = now,
            Version = 1,
        };
        db.Calendars.Add(calendar);
        db.CalendarMembers.Add(new CalendarMember
        {
            Id = Guid.CreateVersion7(),
            CalendarId = calendar.Id,
            UserId = userId,
            Role = Roles.Owner,
            JoinedAt = now,
            CreatedAt = now,
            UpdatedAt = now,
            Version = 1,
        });
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Created(CalendarDto.From(calendar, Roles.Owner), calendar.Id);
    }

    /// <summary>Owner only: name, description, color, time zone, archive/restore.</summary>
    public async Task<MutationResult> UpdateAsync(Guid userId, Guid id, long baseVersion, Patch body, CancellationToken ct)
    {
        var (calendar, role) = await access.RequireAsync(userId, id, Roles.Owner, ct).ConfigureAwait(false);
        Versions.Check(calendar, baseVersion, () => CalendarDto.From(calendar, role));
        if (body.Has("name"))
        {
            calendar.Name = body.RequiredText("name", 100);
        }

        if (body.Has("description"))
        {
            calendar.Description = body.Text("description", 1000);
        }

        if (body.Has("colorHex"))
        {
            calendar.ColorHex = body.Color("colorHex") ?? throw ApiException.Invalid("colorHex", "Required.");
        }

        if (body.Has("timezone"))
        {
            calendar.Timezone = Zone(body);
        }

        if (body.Has("isArchived"))
        {
            var archived = body.Bool("isArchived") ?? false;
            if (archived && calendar.IsDefault)
            {
                throw new ApiException(StatusCodes.Status422UnprocessableEntity, "DEFAULT_CALENDAR",
                    "The default calendar cannot be archived.");
            }

            calendar.IsArchived = archived;
        }

        Versions.Touch(calendar, Now);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Ok(CalendarDto.From(calendar, role), calendar.Id);
    }

    /// <summary>
    /// Archives by default. <c>permanent</c> (owner, archived first) tombstones the calendar,
    /// its memberships, events and exclusions; tasks linked to it lose the link.
    /// </summary>
    public async Task<MutationResult> DeleteAsync(Guid userId, Guid id, long baseVersion, bool permanent, CancellationToken ct)
    {
        var (calendar, role) = await access.RequireAsync(userId, id, Roles.Owner, ct).ConfigureAwait(false);
        Versions.Check(calendar, baseVersion, () => CalendarDto.From(calendar, role));
        if (calendar.IsDefault)
        {
            throw new ApiException(StatusCodes.Status422UnprocessableEntity, "DEFAULT_CALENDAR",
                "The default calendar cannot be deleted.");
        }

        var now = Now;
        if (!permanent)
        {
            calendar.IsArchived = true;
            Versions.Touch(calendar, now);
            await db.SaveChangesAsync(ct).ConfigureAwait(false);
            return MutationResult.Ok(CalendarDto.From(calendar, role), calendar.Id);
        }

        if (!calendar.IsArchived)
        {
            throw new ApiException(StatusCodes.Status422UnprocessableEntity, "NOT_ARCHIVED",
                "Archive the calendar before deleting it permanently.");
        }

        Versions.Tombstone(calendar, now);
        foreach (var m in await db.CalendarMembers.Where(m => m.CalendarId == id && m.DeletedAt == null).ToListAsync(ct).ConfigureAwait(false))
        {
            Versions.Tombstone(m, now);
        }

        var events = await db.Events.Where(e => e.CalendarId == id && e.DeletedAt == null).ToListAsync(ct).ConfigureAwait(false);
        foreach (var e in events)
        {
            Versions.Tombstone(e, now);
        }

        var eventIds = events.Select(e => e.Id).ToList();
        foreach (var x in await db.EventExclusions.Where(x => eventIds.Contains(x.SeriesEventId) && x.DeletedAt == null).ToListAsync(ct).ConfigureAwait(false))
        {
            Versions.Tombstone(x, now);
        }

        foreach (var t in await db.Tasks.Where(t => t.CalendarId == id && t.DeletedAt == null).ToListAsync(ct).ConfigureAwait(false))
        {
            t.CalendarId = null;
            Versions.Touch(t, now);
        }

        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.NoContent(calendar.Id);
    }

    private static string? Zone(Patch body)
    {
        var zone = body.Text("timezone", 64);
        return zone == null || TimeZones.IsValid(zone) ? zone : throw ApiException.Invalid("timezone", "Unknown IANA time zone.");
    }
}

public static class CalendarEndpoints
{
    public static void MapCalendars(this RouteGroupBuilder api)
    {
        ArgumentNullException.ThrowIfNull(api);
        var group = api.MapGroup("/calendars").WithTags("Calendars");

        group.MapGet("", async (ClaimsPrincipal user, CalendarService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.ListAsync(user.UserId(), ct).ConfigureAwait(false)));

        group.MapGet("/{id:guid}", async (Guid id, ClaimsPrincipal user, CalendarService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.GetAsync(user.UserId(), id, ct).ConfigureAwait(false)));

        group.MapPost("", (JsonElement body, HttpContext http, ClaimsPrincipal user, CalendarService svc, Idempotency idem) =>
            idem.RunAsync(http, user.UserId(), "calendar", "create",
                () => svc.CreateAsync(user.UserId(), new Patch(body), http.RequestAborted)));

        group.MapPatch("/{id:guid}", (Guid id, JsonElement body, HttpContext http, ClaimsPrincipal user, CalendarService svc, Idempotency idem) =>
        {
            var version = Versions.Required(http);
            return idem.RunAsync(http, user.UserId(), "calendar", "update",
                () => svc.UpdateAsync(user.UserId(), id, version, new Patch(body), http.RequestAborted));
        });

        group.MapDelete("/{id:guid}", (Guid id, bool? permanent, HttpContext http, ClaimsPrincipal user, CalendarService svc, Idempotency idem) =>
        {
            var version = Versions.Required(http);
            return idem.RunAsync(http, user.UserId(), "calendar", permanent == true ? "delete" : "archive",
                () => svc.DeleteAsync(user.UserId(), id, version, permanent == true, http.RequestAborted));
        });
    }
}
