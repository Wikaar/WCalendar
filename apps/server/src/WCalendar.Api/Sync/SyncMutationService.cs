using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Npgsql;
using WCalendar.Api.Calendars;
using WCalendar.Api.Common;
using WCalendar.Api.Events;
using WCalendar.Api.Tasks;
using WCalendar.Infrastructure.Persistence;

namespace WCalendar.Api.Sync;

/// <summary>A deleted entity as the sync API reports it.</summary>
public sealed record TombstoneDto(Guid Id, long Version, DateTime DeletedAt)
{
    public bool Deleted => true;

    public static TombstoneDto From(SyncedEntity e) =>
        new(e.Id, e.Version, DateTime.SpecifyKind(e.DeletedAt!.Value, DateTimeKind.Utc));
}

/// <summary>Result of one queued mutation (docs/API_CONTRACT.md → Sync).</summary>
public sealed record SyncMutationResult(
    Guid? ClientMutationId,
    Guid? EntityId,
    string Status,
    JsonElement? Entity = null,
    object? Current = null,
    ApiError? Error = null);

public sealed record SyncBatchResult(IReadOnlyList<SyncMutationResult> Results);

public static class SyncStatuses
{
    public const string Applied = "applied";
    public const string Duplicate = "duplicate";
    public const string Conflict = "conflict";
    public const string Forbidden = "forbidden";
    public const string NotFound = "notFound";
    public const string Invalid = "invalid";
}

/// <summary>
/// <c>POST /sync/mutations</c>: the offline queue of a client, applied row by row. Unlike the REST
/// endpoints, a mutation writes exactly the row it names (the client has already worked out
/// series splits, overrides and exclusions locally) with the id the client generated. Each
/// mutation is idempotent by its <c>clientMutationId</c>, runs in its own transaction, and one
/// failure does not stop the batch.
/// </summary>
public sealed class SyncMutationService(
    WCalendarDbContext db,
    Access access,
    Idempotency idempotency,
    EventService events,
    TaskService tasks,
    TimeProvider time)
{
    public const int MaxBatch = 100;

    private DateTime Now => time.GetUtcNow().UtcDateTime;

    public async Task<SyncBatchResult> ApplyAsync(Guid userId, JsonElement body, CancellationToken ct)
    {
        var items = new Patch(body).Array("mutations") ?? throw ApiException.Invalid("mutations", "Required.");
        if (items.GetArrayLength() > MaxBatch)
        {
            throw ApiException.Invalid("mutations", $"At most {MaxBatch} mutations per request.");
        }

        var results = new List<SyncMutationResult>();
        foreach (var item in items.EnumerateArray())
        {
            results.Add(await ApplyOneAsync(userId, item, ct).ConfigureAwait(false));
        }

        return new SyncBatchResult(results);
    }

    private async Task<SyncMutationResult> ApplyOneAsync(Guid userId, JsonElement item, CancellationToken ct)
    {
        Guid? key = null;
        Guid? entityId = null;
        try
        {
            var m = new Patch(item);
            key = m.GetGuid("clientMutationId") ?? throw ApiException.Invalid("clientMutationId", "Required.");
            entityId = m.GetGuid("entityId") ?? throw ApiException.Invalid("entityId", "Required.");
            var type = m.GetString("entityType") ?? throw ApiException.Invalid("entityType", "Required.");
            var operation = m.OneOf("operation", ["CREATE", "UPDATE", "DELETE"]) ?? throw ApiException.Invalid("operation", "Required.");
            var baseVersion = m.Body.TryGetProperty("baseVersion", out var v) && v.ValueKind == JsonValueKind.Number ? v.GetInt64() : (long?)null;
            if (operation != "CREATE" && baseVersion == null)
            {
                throw ApiException.Invalid("baseVersion", "Required for UPDATE and DELETE.");
            }

            var payload = m.Body.TryGetProperty("payload", out var p) && p.ValueKind == JsonValueKind.Object
                ? new Patch(p)
                : new Patch(JsonSerializer.SerializeToElement(new { }));
            var id = entityId.Value;
            var version = baseVersion ?? 0;

            Func<Task<MutationResult>> action = (type, operation) switch
            {
                (EntityTypes.Calendar, "CREATE") => () => CreateCalendarAsync(userId, id, payload, ct),
                (EntityTypes.Calendar, "UPDATE") => () => UpdateCalendarAsync(userId, id, version, payload, ct),
                (EntityTypes.Calendar, "DELETE") => () => DeleteCalendarAsync(userId, id, version, ct),
                (EntityTypes.Category, "CREATE") => () => CreateCategoryAsync(userId, id, payload, ct),
                (EntityTypes.Category, "UPDATE") => () => UpdateCategoryAsync(userId, id, version, payload, ct),
                (EntityTypes.Category, "DELETE") => () => DeleteCategoryAsync(userId, id, version, ct),
                (EntityTypes.Event, "CREATE") => () => CreateEventAsync(userId, id, payload, ct),
                (EntityTypes.Event, "UPDATE") => () => UpdateEventAsync(userId, id, version, payload, ct),
                (EntityTypes.Event, "DELETE") => () => DeleteEventAsync(userId, id, version, ct),
                (EntityTypes.Exclusion, "CREATE") => () => CreateExclusionAsync(userId, id, payload, ct),
                (EntityTypes.Exclusion, "DELETE") => () => DeleteExclusionAsync(userId, id, version, ct),
                (EntityTypes.Task, "CREATE") => () => CreateTaskAsync(userId, id, payload, ct),
                (EntityTypes.Task, "UPDATE") => () => UpdateTaskAsync(userId, id, version, payload, ct),
                (EntityTypes.Task, "DELETE") => () => DeleteTaskAsync(userId, id, version, ct),
                _ => throw ApiException.Invalid("entityType", $"{type} {operation} is not supported."),
            };

            var (status, body, replayed) = await idempotency
                .ExecuteWithReplayAsync(userId, key.Value, "sync:" + type, operation, action, ct)
                .ConfigureAwait(false);
            _ = status;
            return new SyncMutationResult(key, id, replayed ? SyncStatuses.Duplicate : SyncStatuses.Applied,
                body == null ? null : JsonSerializer.Deserialize<JsonElement>(body));
        }
        catch (ApiException e)
        {
            db.ChangeTracker.Clear();
            var status = e.Status switch
            {
                StatusCodes.Status409Conflict => SyncStatuses.Conflict,
                StatusCodes.Status403Forbidden => SyncStatuses.Forbidden,
                StatusCodes.Status404NotFound => SyncStatuses.NotFound,
                _ => SyncStatuses.Invalid,
            };
            return new SyncMutationResult(key, entityId, status, null, e.Current,
                new ApiError(e.Code, e.Message, null, null, e.Errors));
        }
        catch (DbUpdateException e) when (e is DbUpdateConcurrencyException
            || e.InnerException is PostgresException { SqlState: PostgresErrorCodes.UniqueViolation })
        {
            // Lost a race with another writer of the same row; the client retries with fresh data.
            db.ChangeTracker.Clear();
            return new SyncMutationResult(key, entityId, SyncStatuses.Conflict, null, null,
                new ApiError("CONCURRENT_WRITE", "The item changed while this change was saved. Try again.", null));
        }
    }

    // ------------------------------------------------------------------ helpers

    private static ApiException Gone(SyncedEntity e) => ApiException.Conflict(TombstoneDto.From(e));

    private static MutationResult Deleted(SyncedEntity e) => MutationResult.Ok(TombstoneDto.From(e), e.Id);

    private static ApiException IdTaken() =>
        new(StatusCodes.Status422UnprocessableEntity, "ID_TAKEN", "Another item already uses this id.");

    private static void CheckVersion(SyncedEntity e, long baseVersion, Func<object> current)
    {
        if (e.DeletedAt != null)
        {
            throw Gone(e);
        }

        Versions.Check(e, baseVersion, current);
    }

    // ------------------------------------------------------------------ calendars

    private async Task<string> RoleOrNotFoundAsync(Guid userId, Calendar c, CancellationToken ct)
    {
        // Memberships of a deleted calendar are tombstoned too; the owner still sees the tombstone.
        var role = await db.CalendarMembers.AsNoTracking()
            .Where(m => m.CalendarId == c.Id && m.UserId == userId && (m.DeletedAt == null || c.DeletedAt != null))
            .Select(m => m.Role).FirstOrDefaultAsync(ct).ConfigureAwait(false);
        return role ?? throw ApiException.NotFound();
    }

    private async Task<MutationResult> CreateCalendarAsync(Guid userId, Guid id, Patch body, CancellationToken ct)
    {
        var existing = await db.Calendars.FirstOrDefaultAsync(c => c.Id == id, ct).ConfigureAwait(false);
        if (existing != null)
        {
            var role = await db.CalendarMembers.AsNoTracking()
                .Where(m => m.CalendarId == id && m.UserId == userId).Select(m => m.Role).FirstOrDefaultAsync(ct).ConfigureAwait(false);
            throw role == null ? IdTaken() : ApiException.Conflict(existing.DeletedAt != null ? TombstoneDto.From(existing) : CalendarDto.From(existing, role));
        }

        var now = Now;
        var calendar = new Calendar
        {
            Id = id,
            OwnerUserId = userId,
            CreatedAt = now,
            UpdatedAt = now,
            Version = 1,
        };
        ApplyCalendar(calendar, body, isNew: true);
        db.Calendars.Add(calendar);
        db.CalendarMembers.Add(new CalendarMember
        {
            Id = Guid.CreateVersion7(),
            CalendarId = id,
            UserId = userId,
            Role = Roles.Owner,
            JoinedAt = now,
            CreatedAt = now,
            UpdatedAt = now,
            Version = 1,
        });
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Created(CalendarDto.From(calendar, Roles.Owner), id);
    }

    private async Task<MutationResult> UpdateCalendarAsync(Guid userId, Guid id, long baseVersion, Patch body, CancellationToken ct)
    {
        var calendar = await db.Calendars.FirstOrDefaultAsync(c => c.Id == id, ct).ConfigureAwait(false) ?? throw ApiException.NotFound();
        var role = await RoleOrNotFoundAsync(userId, calendar, ct).ConfigureAwait(false);
        CheckVersion(calendar, baseVersion, () => CalendarDto.From(calendar, role));
        if (role != Roles.Owner)
        {
            throw ApiException.Forbidden("Only the owner can change the calendar.");
        }

        ApplyCalendar(calendar, body, isNew: false);
        Versions.Touch(calendar, Now);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Ok(CalendarDto.From(calendar, role), id);
    }

    private static void ApplyCalendar(Calendar calendar, Patch body, bool isNew)
    {
        if (isNew || body.Has("name"))
        {
            calendar.Name = body.RequiredText("name", 100);
        }

        if (body.Has("description"))
        {
            calendar.Description = body.Text("description", 1000);
        }

        if (isNew || body.Has("colorHex"))
        {
            calendar.ColorHex = body.Color("colorHex") ?? throw ApiException.Invalid("colorHex", "Required.");
        }

        if (body.Has("timezone"))
        {
            var zone = body.Text("timezone", 64);
            if (zone != null && !TimeZones.IsValid(zone))
            {
                throw ApiException.Invalid("timezone", "Unknown IANA time zone.");
            }

            calendar.Timezone = zone;
        }

        if (body.Has("isArchived"))
        {
            var archived = body.Bool("isArchived") ?? false;
            if (archived && calendar.IsDefault)
            {
                throw new ApiException(StatusCodes.Status422UnprocessableEntity, "DEFAULT_CALENDAR", "The default calendar cannot be archived.");
            }

            calendar.IsArchived = archived;
        }
    }

    private async Task<MutationResult> DeleteCalendarAsync(Guid userId, Guid id, long baseVersion, CancellationToken ct)
    {
        var calendar = await db.Calendars.FirstOrDefaultAsync(c => c.Id == id, ct).ConfigureAwait(false) ?? throw ApiException.NotFound();
        var role = await RoleOrNotFoundAsync(userId, calendar, ct).ConfigureAwait(false);
        if (calendar.DeletedAt != null)
        {
            return Deleted(calendar);
        }

        Versions.Check(calendar, baseVersion, () => CalendarDto.From(calendar, role));
        if (role != Roles.Owner)
        {
            throw ApiException.Forbidden("Only the owner can delete the calendar.");
        }

        if (calendar.IsDefault)
        {
            throw new ApiException(StatusCodes.Status422UnprocessableEntity, "DEFAULT_CALENDAR", "The default calendar cannot be deleted.");
        }

        var now = Now;
        Versions.Tombstone(calendar, now);
        foreach (var m in await db.CalendarMembers.Where(m => m.CalendarId == id && m.DeletedAt == null).ToListAsync(ct).ConfigureAwait(false))
        {
            Versions.Tombstone(m, now);
        }

        var rows = await db.Events.Where(e => e.CalendarId == id && e.DeletedAt == null).ToListAsync(ct).ConfigureAwait(false);
        foreach (var e in rows)
        {
            Versions.Tombstone(e, now);
        }

        var ids = rows.Select(e => e.Id).ToList();
        foreach (var x in await db.EventExclusions.Where(x => ids.Contains(x.SeriesEventId) && x.DeletedAt == null).ToListAsync(ct).ConfigureAwait(false))
        {
            Versions.Tombstone(x, now);
        }

        foreach (var t in await db.Tasks.Where(t => t.CalendarId == id && t.DeletedAt == null).ToListAsync(ct).ConfigureAwait(false))
        {
            t.CalendarId = null;
            Versions.Touch(t, now);
        }

        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return Deleted(calendar);
    }

    // ------------------------------------------------------------------ categories

    private async Task<Category> OwnCategoryAsync(Guid userId, Guid id, CancellationToken ct) =>
        await db.Categories.FirstOrDefaultAsync(c => c.Id == id && c.UserId == userId, ct).ConfigureAwait(false)
            ?? throw ApiException.NotFound();

    private async Task<MutationResult> CreateCategoryAsync(Guid userId, Guid id, Patch body, CancellationToken ct)
    {
        var existing = await db.Categories.AsNoTracking().FirstOrDefaultAsync(c => c.Id == id, ct).ConfigureAwait(false);
        if (existing != null)
        {
            throw existing.UserId != userId ? IdTaken()
                : ApiException.Conflict(existing.DeletedAt != null ? TombstoneDto.From(existing) : CategoryDto.From(existing));
        }

        var now = Now;
        var category = new Category { Id = id, UserId = userId, CreatedAt = now, UpdatedAt = now, Version = 1 };
        ApplyCategory(category, body, isNew: true);
        db.Categories.Add(category);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Created(CategoryDto.From(category), id);
    }

    private async Task<MutationResult> UpdateCategoryAsync(Guid userId, Guid id, long baseVersion, Patch body, CancellationToken ct)
    {
        var category = await OwnCategoryAsync(userId, id, ct).ConfigureAwait(false);
        CheckVersion(category, baseVersion, () => CategoryDto.From(category));
        ApplyCategory(category, body, isNew: false);
        Versions.Touch(category, Now);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Ok(CategoryDto.From(category), id);
    }

    private static void ApplyCategory(Category category, Patch body, bool isNew)
    {
        if (isNew || body.Has("name"))
        {
            category.Name = body.RequiredText("name", 60);
        }

        if (isNew || body.Has("colorHex"))
        {
            category.ColorHex = body.Color("colorHex") ?? throw ApiException.Invalid("colorHex", "Required.");
        }

        if (body.Has("iconKey"))
        {
            category.IconKey = body.Text("iconKey", 40);
        }

        if (body.Has("sortOrder"))
        {
            category.SortOrder = body.GetInt("sortOrder") ?? category.SortOrder;
        }
    }

    /// <summary>Events keep their category id and snapshot; clients show the snapshot.</summary>
    private async Task<MutationResult> DeleteCategoryAsync(Guid userId, Guid id, long baseVersion, CancellationToken ct)
    {
        var category = await OwnCategoryAsync(userId, id, ct).ConfigureAwait(false);
        if (category.DeletedAt != null)
        {
            return Deleted(category);
        }

        Versions.Check(category, baseVersion, () => CategoryDto.From(category));
        Versions.Tombstone(category, Now);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return Deleted(category);
    }

    // ------------------------------------------------------------------ events

    private async Task<CalendarEvent> VisibleEventAsync(Guid userId, Guid id, CancellationToken ct)
    {
        var e = await db.Events.Include(x => x.Reminders).FirstOrDefaultAsync(x => x.Id == id, ct).ConfigureAwait(false)
            ?? throw ApiException.NotFound();
        var calendar = await db.Calendars.AsNoTracking().FirstAsync(c => c.Id == e.CalendarId, ct).ConfigureAwait(false);
        _ = await RoleOrNotFoundAsync(userId, calendar, ct).ConfigureAwait(false);
        return e;
    }

    private async Task<MutationResult> CreateEventAsync(Guid userId, Guid id, Patch body, CancellationToken ct)
    {
        var existing = await db.Events.AsNoTracking().Include(x => x.Reminders).FirstOrDefaultAsync(x => x.Id == id, ct).ConfigureAwait(false);
        if (existing != null)
        {
            var role = await access.RoleAsync(userId, existing.CalendarId, ct).ConfigureAwait(false);
            throw role == null ? IdTaken()
                : ApiException.Conflict(existing.DeletedAt != null ? TombstoneDto.From(existing) : EventDto.From(existing, userId));
        }

        var calendarId = body.GetGuid("calendarId") ?? throw ApiException.Invalid("calendarId", "Required.");
        await access.RequireWritableAsync(userId, calendarId, ct).ConfigureAwait(false);
        var now = Now;
        var e = new CalendarEvent
        {
            Id = id,
            CalendarId = calendarId,
            CreatedByUserId = userId,
            UpdatedByUserId = userId,
            CreatedAt = now,
            UpdatedAt = now,
            Version = 1,
        };

        var seriesId = body.GetGuid("seriesEventId");
        if (seriesId != null)
        {
            var master = await db.Events.AsNoTracking()
                .FirstOrDefaultAsync(x => x.Id == seriesId && x.DeletedAt == null && x.RecurrenceRule != null, ct).ConfigureAwait(false)
                ?? throw new ApiException(StatusCodes.Status422UnprocessableEntity, "SERIES_NOT_FOUND", "The series of this override does not exist.");
            if (master.CalendarId != calendarId)
            {
                throw ApiException.Invalid("calendarId", "An override belongs to the calendar of its series.");
            }

            var key = body.Text("originalInstanceKey", 32) ?? throw ApiException.Invalid("originalInstanceKey", "Required for an override.");
            var other = (await db.Events.AsNoTracking().Include(x => x.Reminders)
                    .Where(x => x.SeriesEventId == seriesId && x.DeletedAt == null).ToListAsync(ct).ConfigureAwait(false))
                .FirstOrDefault(x => string.Equals(x.OriginalInstanceKey, key, StringComparison.Ordinal));
            if (other != null)
            {
                throw ApiException.Conflict(EventDto.From(other, userId));
            }

            e.SeriesEventId = seriesId;
            e.OriginalInstanceKey = key;
        }

        await events.ApplyAsync(e, body, userId, isNew: true, ct, sync: true).ConfigureAwait(false);
        db.Events.Add(e);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Created(EventDto.From(e, userId), id);
    }

    private async Task<MutationResult> UpdateEventAsync(Guid userId, Guid id, long baseVersion, Patch body, CancellationToken ct)
    {
        var e = await VisibleEventAsync(userId, id, ct).ConfigureAwait(false);
        CheckVersion(e, baseVersion, () => EventDto.From(e, userId));
        await access.RequireWritableAsync(userId, e.CalendarId, ct).ConfigureAwait(false);
        if (e.Visibility == EventVisibilities.Private && e.CreatedByUserId != userId)
        {
            // The client only has the redacted copy; writing it back would erase the details.
            throw ApiException.Forbidden("Private events can be changed only by their author.");
        }

        await events.ApplyAsync(e, body, userId, isNew: false, ct, sync: true).ConfigureAwait(false);
        events.Touch(e, userId);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Ok(EventDto.From(e, userId), id);
    }

    private async Task<MutationResult> DeleteEventAsync(Guid userId, Guid id, long baseVersion, CancellationToken ct)
    {
        var e = await VisibleEventAsync(userId, id, ct).ConfigureAwait(false);
        if (e.DeletedAt != null)
        {
            return Deleted(e);
        }

        Versions.Check(e, baseVersion, () => EventDto.From(e, userId));
        await access.RequireWritableAsync(userId, e.CalendarId, ct).ConfigureAwait(false);
        e.UpdatedByUserId = userId;
        Versions.Tombstone(e, Now);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return Deleted(e);
    }

    // ------------------------------------------------------------------ exclusions

    private async Task<MutationResult> CreateExclusionAsync(Guid userId, Guid id, Patch body, CancellationToken ct)
    {
        if (await db.EventExclusions.AnyAsync(x => x.Id == id, ct).ConfigureAwait(false))
        {
            throw IdTaken();
        }

        var seriesId = body.GetGuid("seriesEventId") ?? throw ApiException.Invalid("seriesEventId", "Required.");
        var key = body.Text("originalInstanceKey", 32) ?? throw ApiException.Invalid("originalInstanceKey", "Required.");
        var master = await db.Events.AsNoTracking().FirstOrDefaultAsync(x => x.Id == seriesId && x.DeletedAt == null, ct).ConfigureAwait(false)
            ?? throw new ApiException(StatusCodes.Status422UnprocessableEntity, "SERIES_NOT_FOUND", "The series of this exclusion does not exist.");
        await access.RequireWritableAsync(userId, master.CalendarId, ct).ConfigureAwait(false);
        var other = (await db.EventExclusions.AsNoTracking()
                .Where(x => x.SeriesEventId == seriesId && x.DeletedAt == null).ToListAsync(ct).ConfigureAwait(false))
            .FirstOrDefault(x => string.Equals(x.OriginalInstanceKey, key, StringComparison.Ordinal));
        if (other != null)
        {
            // Excluded on another device already: the client adopts that row.
            throw ApiException.Conflict(ExclusionDto.From(other));
        }

        var now = Now;
        var exclusion = new EventExclusion
        {
            Id = id,
            SeriesEventId = seriesId,
            OriginalInstanceKey = key,
            CreatedAt = now,
            UpdatedAt = now,
            Version = 1,
        };
        db.EventExclusions.Add(exclusion);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Created(ExclusionDto.From(exclusion), id);
    }

    private async Task<MutationResult> DeleteExclusionAsync(Guid userId, Guid id, long baseVersion, CancellationToken ct)
    {
        var x = await db.EventExclusions.FirstOrDefaultAsync(e => e.Id == id, ct).ConfigureAwait(false) ?? throw ApiException.NotFound();
        var master = await db.Events.AsNoTracking().FirstAsync(e => e.Id == x.SeriesEventId, ct).ConfigureAwait(false);
        if (await access.RoleAsync(userId, master.CalendarId, ct).ConfigureAwait(false) == null)
        {
            throw ApiException.NotFound();
        }

        if (x.DeletedAt != null)
        {
            return Deleted(x);
        }

        Versions.Check(x, baseVersion, () => ExclusionDto.From(x));
        await access.RequireWritableAsync(userId, master.CalendarId, ct).ConfigureAwait(false);
        Versions.Tombstone(x, Now);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return Deleted(x);
    }

    // ------------------------------------------------------------------ tasks

    private async Task<TaskItem> OwnTaskAsync(Guid userId, Guid id, CancellationToken ct) =>
        await db.Tasks.FirstOrDefaultAsync(t => t.Id == id && t.UserId == userId, ct).ConfigureAwait(false)
            ?? throw ApiException.NotFound();

    private async Task<MutationResult> CreateTaskAsync(Guid userId, Guid id, Patch body, CancellationToken ct)
    {
        var existing = await db.Tasks.AsNoTracking().FirstOrDefaultAsync(t => t.Id == id, ct).ConfigureAwait(false);
        if (existing != null)
        {
            throw existing.UserId != userId ? IdTaken()
                : ApiException.Conflict(existing.DeletedAt != null ? TombstoneDto.From(existing) : TaskDto.From(existing));
        }

        var now = Now;
        var task = new TaskItem { Id = id, UserId = userId, CreatedAt = now, UpdatedAt = now, Version = 1 };
        await ApplyTaskAsync(task, body, userId, isNew: true, ct).ConfigureAwait(false);
        db.Tasks.Add(task);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Created(TaskDto.From(task), id);
    }

    private async Task<MutationResult> UpdateTaskAsync(Guid userId, Guid id, long baseVersion, Patch body, CancellationToken ct)
    {
        var task = await OwnTaskAsync(userId, id, ct).ConfigureAwait(false);
        CheckVersion(task, baseVersion, () => TaskDto.From(task));
        await ApplyTaskAsync(task, body, userId, isNew: false, ct).ConfigureAwait(false);
        Versions.Touch(task, Now);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Ok(TaskDto.From(task), id);
    }

    private async Task ApplyTaskAsync(TaskItem task, Patch body, Guid userId, bool isNew, CancellationToken ct)
    {
        // A calendar the user lost access to (or that was deleted) just drops the link.
        if (body.Has("calendarId") && body.GetGuid("calendarId") is { } calendarId && calendarId != task.CalendarId
            && await access.RoleAsync(userId, calendarId, ct).ConfigureAwait(false) == null)
        {
            var fields = JsonSerializer.Deserialize<Dictionary<string, JsonElement>>(body.Body)!;
            fields["calendarId"] = JsonSerializer.SerializeToElement<object?>(null);
            body = new Patch(JsonSerializer.SerializeToElement(fields));
        }

        await tasks.ApplyAsync(task, body, userId, isNew, ct).ConfigureAwait(false);
        if (body.Has("completedAt"))
        {
            task.CompletedAt = body.Instant("completedAt");
        }
    }

    private async Task<MutationResult> DeleteTaskAsync(Guid userId, Guid id, long baseVersion, CancellationToken ct)
    {
        var task = await OwnTaskAsync(userId, id, ct).ConfigureAwait(false);
        if (task.DeletedAt != null)
        {
            return Deleted(task);
        }

        Versions.Check(task, baseVersion, () => TaskDto.From(task));
        Versions.Tombstone(task, Now);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return Deleted(task);
    }
}
