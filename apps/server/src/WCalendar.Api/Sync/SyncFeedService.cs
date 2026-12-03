using System.Globalization;
using Microsoft.EntityFrameworkCore;
using WCalendar.Api.Calendars;
using WCalendar.Api.Common;
using WCalendar.Api.Events;
using WCalendar.Api.Tasks;
using WCalendar.Infrastructure.Persistence;

namespace WCalendar.Api.Sync;

public sealed record MemberDto(
    Guid Id,
    Guid CalendarId,
    Guid UserId,
    string Role,
    string DisplayName,
    DateTime JoinedAt,
    long Version,
    DateTime CreatedAt,
    DateTime UpdatedAt,
    DateTime? DeletedAt);

/// <summary>One entry of the change feed. <c>Entity</c> is the current state for UPSERT.</summary>
public sealed record SyncChangeDto(long Cursor, string EntityType, Guid EntityId, string Operation, object? Entity);

public sealed record SyncChangesDto(IReadOnlyList<SyncChangeDto> Changes, long NextCursor, bool HasMore);

public sealed record SnapshotItem(string EntityType, object Entity);

/// <summary>
/// A page of a full download. <c>Cursor</c> is the feed position taken before the first page:
/// after the last page the client continues with <c>GET /sync/changes?afterCursor=Cursor</c>.
/// </summary>
public sealed record SnapshotDto(IReadOnlyList<SnapshotItem> Items, long Cursor, string? NextPageToken);

/// <summary>Delta feed and full snapshots (docs/API_CONTRACT.md → Sync, docs/DATA_MODEL.md → SyncChange).</summary>
public sealed class SyncFeedService(WCalendarDbContext db, Access access)
{
    public const int MaxChanges = 500;
    public const int SnapshotPage = 500;

    private static readonly string[] SnapshotTypes =
        [EntityTypes.Calendar, EntityTypes.Member, EntityTypes.Category, EntityTypes.Event, EntityTypes.Exclusion, EntityTypes.Task];

    public async Task<SyncChangesDto> ChangesAsync(Guid userId, long afterCursor, int limit, CancellationToken ct)
    {
        limit = Math.Clamp(limit, 1, MaxChanges);
        var purged = await db.SyncStates.AsNoTracking().Where(s => s.Id == 1).Select(s => s.PurgedThroughCursor)
            .FirstOrDefaultAsync(ct).ConfigureAwait(false);
        if (afterCursor < purged || afterCursor < 0)
        {
            throw new ApiException(StatusCodes.Status410Gone, "CURSOR_EXPIRED",
                "This device was offline too long; download everything again.");
        }

        var calendars = access.Memberships(userId).Select(m => m.CalendarId);
        var rows = await db.SyncChanges.AsNoTracking()
            .Where(c => c.Cursor > afterCursor
                && ((c.ScopeType == SyncScopes.User && c.ScopeId == userId)
                    || (c.ScopeType == SyncScopes.Calendar && calendars.Contains(c.ScopeId))))
            .OrderBy(c => c.Cursor)
            .Take(limit + 1)
            .ToListAsync(ct).ConfigureAwait(false);
        var hasMore = rows.Count > limit;
        if (hasMore)
        {
            rows.RemoveAt(rows.Count - 1);
        }

        // Only the last change of an entity in the page matters: the entity is sent as it is now.
        var latest = rows
            .GroupBy(c => (c.EntityType, c.EntityId))
            .Select(g => g.MaxBy(c => c.Cursor)!)
            .OrderBy(c => c.Cursor)
            .ToList();
        var entities = await LoadAsync(userId, latest.Select(c => (c.EntityType, c.EntityId)), ct).ConfigureAwait(false);

        var changes = new List<SyncChangeDto>(latest.Count);
        foreach (var c in latest)
        {
            entities.TryGetValue((c.EntityType, c.EntityId), out var found);
            var live = found is { Deleted: false } && c.Operation == SyncOperations.Upsert;
            // A membership DELETE carries the member, so the client knows which calendar to drop.
            var entity = live || c.EntityType == EntityTypes.Member ? found?.Dto : null;
            changes.Add(new SyncChangeDto(c.Cursor, c.EntityType, c.EntityId, live ? SyncOperations.Upsert : SyncOperations.Delete, entity));
        }

        var next = rows.Count == 0 ? afterCursor : rows[^1].Cursor;
        return new SyncChangesDto(changes, next, hasMore);
    }

    /// <summary>Everything the user can see, or one calendar of it (<paramref name="calendarId"/>).</summary>
    public async Task<SnapshotDto> SnapshotAsync(Guid userId, Guid? calendarId, string? pageToken, int pageSize, CancellationToken ct)
    {
        pageSize = Math.Clamp(pageSize, 1, SnapshotPage);
        long cursor;
        var typeIndex = 0;
        var afterId = Guid.Empty;
        if (string.IsNullOrEmpty(pageToken))
        {
            cursor = await db.SyncChanges.MaxAsync(c => (long?)c.Cursor, ct).ConfigureAwait(false) ?? 0;
        }
        else
        {
            var parts = pageToken.Split('.');
            if (parts.Length != 3
                || !long.TryParse(parts[0], NumberStyles.None, CultureInfo.InvariantCulture, out cursor)
                || !int.TryParse(parts[1], NumberStyles.None, CultureInfo.InvariantCulture, out typeIndex)
                || typeIndex >= SnapshotTypes.Length
                || !Guid.TryParse(parts[2], out afterId))
            {
                throw ApiException.Invalid("pageToken", "Invalid page token.");
            }
        }

        if (calendarId != null)
        {
            _ = await access.RequireAsync(userId, calendarId.Value, Roles.Viewer, ct).ConfigureAwait(false);
        }

        var calendars = calendarId != null
            ? db.Calendars.Where(c => c.Id == calendarId).Select(c => c.Id)
            : access.Memberships(userId).Select(m => m.CalendarId);
        var items = new List<SnapshotItem>();
        string? next = null;
        for (; typeIndex < SnapshotTypes.Length; typeIndex++, afterId = Guid.Empty)
        {
            var type = SnapshotTypes[typeIndex];
            if (calendarId != null && type is EntityTypes.Category or EntityTypes.Task)
            {
                continue;
            }

            var take = pageSize - items.Count;
            if (take == 0)
            {
                // The page filled up exactly at a type boundary.
                next = string.Create(CultureInfo.InvariantCulture, $"{cursor}.{typeIndex}.{Guid.Empty}");
                break;
            }

            var ids = await IdsAsync(type, userId, calendars, afterId, take + 1, ct).ConfigureAwait(false);
            var more = ids.Count > take;
            if (more)
            {
                ids.RemoveAt(ids.Count - 1);
            }

            var loaded = await LoadAsync(userId, ids.Select(id => (type, id)), ct).ConfigureAwait(false);
            items.AddRange(ids.Select(id => loaded[(type, id)]).Select(x => new SnapshotItem(type, x.Dto)));
            if (more)
            {
                next = string.Create(CultureInfo.InvariantCulture, $"{cursor}.{typeIndex}.{ids[^1]}");
                break;
            }
        }

        return new SnapshotDto(items, cursor, next);
    }

    private async Task<List<Guid>> IdsAsync(string type, Guid userId, IQueryable<Guid> calendars, Guid after, int take, CancellationToken ct)
    {
        IQueryable<Guid> ids = type switch
        {
            EntityTypes.Calendar => db.Calendars.Where(c => c.DeletedAt == null && calendars.Contains(c.Id)).Select(c => c.Id),
            EntityTypes.Member => db.CalendarMembers.Where(m => m.DeletedAt == null && calendars.Contains(m.CalendarId)).Select(m => m.Id),
            EntityTypes.Category => db.Categories.Where(c => c.DeletedAt == null && c.UserId == userId).Select(c => c.Id),
            EntityTypes.Event => db.Events.Where(e => e.DeletedAt == null && calendars.Contains(e.CalendarId)).Select(e => e.Id),
            EntityTypes.Exclusion => db.EventExclusions
                .Where(x => x.DeletedAt == null && db.Events.Any(e => e.Id == x.SeriesEventId && calendars.Contains(e.CalendarId)))
                .Select(x => x.Id),
            EntityTypes.Task => db.Tasks.Where(t => t.DeletedAt == null && t.UserId == userId).Select(t => t.Id),
            _ => throw new InvalidOperationException(type),
        };
        return await ids.Where(id => id.CompareTo(after) > 0).OrderBy(id => id).Take(take).ToListAsync(ct).ConfigureAwait(false);
    }

    private sealed record Loaded(object Dto, bool Deleted);

    /// <summary>Current state of the given entities as the user sees them (missing ones are absent).</summary>
    private async Task<Dictionary<(string, Guid), Loaded>> LoadAsync(Guid userId, IEnumerable<(string Type, Guid Id)> keys, CancellationToken ct)
    {
        var result = new Dictionary<(string, Guid), Loaded>();
        var byType = keys.GroupBy(k => k.Type).ToDictionary(g => g.Key, g => g.Select(k => k.Id).Distinct().ToList());
        List<Guid> Ids(string type) => byType.TryGetValue(type, out var ids) ? ids : [];

        if (Ids(EntityTypes.Calendar) is { Count: > 0 } calendarIds)
        {
            var roles = await db.CalendarMembers.AsNoTracking()
                .Where(m => m.UserId == userId && m.DeletedAt == null && calendarIds.Contains(m.CalendarId))
                .ToDictionaryAsync(m => m.CalendarId, m => m.Role, ct).ConfigureAwait(false);
            foreach (var c in await db.Calendars.AsNoTracking().Where(c => calendarIds.Contains(c.Id)).ToListAsync(ct).ConfigureAwait(false))
            {
                result[(EntityTypes.Calendar, c.Id)] = new Loaded(CalendarDto.From(c, roles.GetValueOrDefault(c.Id, Roles.Viewer)), c.DeletedAt != null);
            }
        }

        if (Ids(EntityTypes.Member) is { Count: > 0 } memberIds)
        {
            var rows = await db.CalendarMembers.AsNoTracking()
                .Where(m => memberIds.Contains(m.Id))
                .Join(db.Users, m => m.UserId, u => u.Id, (m, u) => new { m, u.DisplayName })
                .ToListAsync(ct).ConfigureAwait(false);
            foreach (var x in rows)
            {
                var m = x.m;
                result[(EntityTypes.Member, m.Id)] = new Loaded(
                    new MemberDto(m.Id, m.CalendarId, m.UserId, m.Role, x.DisplayName, m.JoinedAt, m.Version, m.CreatedAt, m.UpdatedAt, m.DeletedAt),
                    m.DeletedAt != null);
            }
        }

        if (Ids(EntityTypes.Category) is { Count: > 0 } categoryIds)
        {
            foreach (var c in await db.Categories.AsNoTracking().Where(c => categoryIds.Contains(c.Id) && c.UserId == userId).ToListAsync(ct).ConfigureAwait(false))
            {
                result[(EntityTypes.Category, c.Id)] = new Loaded(CategoryDto.From(c), c.DeletedAt != null);
            }
        }

        if (Ids(EntityTypes.Event) is { Count: > 0 } eventIds)
        {
            foreach (var e in await db.Events.AsNoTracking().Include(e => e.Reminders).Where(e => eventIds.Contains(e.Id)).ToListAsync(ct).ConfigureAwait(false))
            {
                result[(EntityTypes.Event, e.Id)] = new Loaded(EventDto.From(e, userId), e.DeletedAt != null);
            }
        }

        if (Ids(EntityTypes.Exclusion) is { Count: > 0 } exclusionIds)
        {
            foreach (var x in await db.EventExclusions.AsNoTracking().Where(x => exclusionIds.Contains(x.Id)).ToListAsync(ct).ConfigureAwait(false))
            {
                result[(EntityTypes.Exclusion, x.Id)] = new Loaded(ExclusionDto.From(x), x.DeletedAt != null);
            }
        }

        if (Ids(EntityTypes.Task) is { Count: > 0 } taskIds)
        {
            foreach (var t in await db.Tasks.AsNoTracking().Where(t => taskIds.Contains(t.Id) && t.UserId == userId).ToListAsync(ct).ConfigureAwait(false))
            {
                result[(EntityTypes.Task, t.Id)] = new Loaded(TaskDto.From(t), t.DeletedAt != null);
            }
        }

        return result;
    }
}
