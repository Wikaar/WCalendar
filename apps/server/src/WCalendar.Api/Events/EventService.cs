using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using WCalendar.Api.Common;
using WCalendar.Infrastructure.Persistence;

namespace WCalendar.Api.Events;

public sealed record ReminderDto(int MinutesBefore, string Channel, bool IsEnabled);

public sealed record EventDto(
    Guid Id,
    Guid CalendarId,
    string Title,
    string? Description,
    string? Location,
    string? Url,
    DateTime? StartAt,
    DateTime? EndAt,
    DateOnly? StartDate,
    DateOnly? EndDateExclusive,
    string TimezoneId,
    bool IsAllDay,
    Guid? CategoryId,
    string? CategoryName,
    string? CategoryColorHex,
    string? ColorOverrideHex,
    string? RecurrenceRule,
    Guid? SeriesEventId,
    string? OriginalInstanceKey,
    string Status,
    string Visibility,
    IReadOnlyList<ReminderDto> Reminders,
    long Version,
    Guid CreatedByUserId,
    Guid UpdatedByUserId,
    DateTime CreatedAt,
    DateTime UpdatedAt)
{
    /// <summary>
    /// PRIVATE events of other members show only their time ("busy"): title, details and
    /// reminders are withheld.
    /// </summary>
    public static EventDto From(CalendarEvent e, Guid viewerId)
    {
        ArgumentNullException.ThrowIfNull(e);
        var hidden = e.Visibility == EventVisibilities.Private && e.CreatedByUserId != viewerId;
        return new EventDto(
            e.Id, e.CalendarId,
            hidden ? "" : e.Title,
            hidden ? null : e.Description,
            hidden ? null : e.Location,
            hidden ? null : e.Url,
            Utc(e.StartAtUtc), Utc(e.EndAtUtc), e.StartDate, e.EndDateExclusive, e.TimezoneId, e.IsAllDay,
            hidden ? null : e.CategoryId,
            hidden ? null : e.CategoryName,
            hidden ? null : e.CategoryColorHex,
            e.ColorOverrideHex, e.RecurrenceRule, e.SeriesEventId, e.OriginalInstanceKey, e.Status, e.Visibility,
            hidden ? [] : [.. e.Reminders.OrderBy(r => r.MinutesBefore).Select(r => new ReminderDto(r.MinutesBefore, r.Channel, r.IsEnabled))],
            e.Version, e.CreatedByUserId, e.UpdatedByUserId, e.CreatedAt, e.UpdatedAt);
    }

    private static DateTime? Utc(DateTime? value) =>
        value == null ? null : DateTime.SpecifyKind(value.Value, DateTimeKind.Utc);
}

public sealed record ExclusionDto(Guid Id, Guid SeriesEventId, string OriginalInstanceKey, long Version, DateTime CreatedAt, DateTime UpdatedAt)
{
    public static ExclusionDto From(EventExclusion x) =>
        new(x.Id, x.SeriesEventId, x.OriginalInstanceKey, x.Version, x.CreatedAt, x.UpdatedAt);
}

public sealed record EventRangeDto(IReadOnlyList<EventDto> Events, IReadOnlyList<ExclusionDto> Exclusions);

public enum EditScope
{
    Series,
    Instance,
    Following,
}

/// <summary>
/// Events and recurrence edits (docs/DATA_MODEL.md → Recurrence; docs/API_CONTRACT.md → Events).
/// Writes need EDITOR or OWNER on the event's calendar; VIEWER can only read.
/// </summary>
public sealed class EventService(WCalendarDbContext db, Access access, TimeProvider time)
{
    public const int MaxReminders = 10;
    public const int MaxReminderMinutes = 4 * 7 * 24 * 60;

    private DateTime Now => time.GetUtcNow().UtcDateTime;

    private IQueryable<CalendarEvent> Live => db.Events.Include(e => e.Reminders).Where(e => e.DeletedAt == null);

    // ---------------------------------------------------------------- reads

    /// <summary>
    /// Series masters starting before <paramref name="to"/>, single events and overrides
    /// intersecting the range, every override and exclusion of the returned masters.
    /// The client expands instances.
    /// </summary>
    public async Task<EventRangeDto> RangeAsync(Guid userId, IReadOnlyCollection<Guid>? calendarIds, DateTime from, DateTime to, CancellationToken ct)
    {
        if (to <= from)
        {
            throw ApiException.Invalid("to", "Must be after from.");
        }

        var visible = access.Memberships(userId).Select(m => m.CalendarId);
        var events = Live.AsNoTracking().Where(e => visible.Contains(e.CalendarId));
        if (calendarIds is { Count: > 0 })
        {
            events = events.Where(e => calendarIds.Contains(e.CalendarId));
        }

        // All-day rows are dates; one day of slack on each side covers every zone.
        var fromDate = DateOnly.FromDateTime(from).AddDays(-1);
        var toDate = DateOnly.FromDateTime(to).AddDays(1);

        var masters = await events
            .Where(e => e.RecurrenceRule != null && (e.IsAllDay ? e.StartDate < toDate : e.StartAtUtc < to))
            .ToListAsync(ct).ConfigureAwait(false);
        var masterIds = masters.Select(m => m.Id).ToList();
        var others = await events
            .Where(e => e.RecurrenceRule == null && (
                (e.SeriesEventId != null && masterIds.Contains(e.SeriesEventId.Value)) ||
                (e.IsAllDay
                    ? e.StartDate < toDate && e.EndDateExclusive > fromDate
                    : e.StartAtUtc < to && (e.EndAtUtc > from || e.EndAtUtc == e.StartAtUtc && e.StartAtUtc >= from))))
            .ToListAsync(ct).ConfigureAwait(false);
        var exclusions = await db.EventExclusions.AsNoTracking()
            .Where(x => x.DeletedAt == null && masterIds.Contains(x.SeriesEventId))
            .ToListAsync(ct).ConfigureAwait(false);

        var all = masters.Concat(others)
            .OrderBy(e => e.IsAllDay ? e.StartDate!.Value.ToDateTime(TimeOnly.MinValue) : e.StartAtUtc!.Value)
            .Select(e => EventDto.From(e, userId))
            .ToList();
        return new EventRangeDto(all, [.. exclusions.Select(ExclusionDto.From)]);
    }

    public async Task<EventDto> GetAsync(Guid userId, Guid id, CancellationToken ct)
    {
        var e = await Live.AsNoTracking().FirstOrDefaultAsync(x => x.Id == id, ct).ConfigureAwait(false) ?? throw ApiException.NotFound();
        _ = await access.RoleAsync(userId, e.CalendarId, ct).ConfigureAwait(false) ?? throw ApiException.NotFound();
        return EventDto.From(e, userId);
    }

    // ---------------------------------------------------------------- create / duplicate

    public async Task<MutationResult> CreateAsync(Guid userId, Patch body, CancellationToken ct)
    {
        var calendarId = body.GetGuid("calendarId") ?? throw ApiException.Invalid("calendarId", "Required.");
        await access.RequireWritableAsync(userId, calendarId, ct).ConfigureAwait(false);
        var now = Now;
        var e = new CalendarEvent
        {
            Id = Guid.CreateVersion7(),
            CalendarId = calendarId,
            CreatedByUserId = userId,
            UpdatedByUserId = userId,
            CreatedAt = now,
            UpdatedAt = now,
            Version = 1,
        };
        await ApplyAsync(e, body, userId, isNew: true, ct).ConfigureAwait(false);
        db.Events.Add(e);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Created(EventDto.From(e, userId), e.Id);
    }

    /// <summary>A standalone copy (an override is copied without its series link).</summary>
    public async Task<MutationResult> DuplicateAsync(Guid userId, Guid id, CancellationToken ct)
    {
        var source = await LoadWritableAsync(userId, id, ct).ConfigureAwait(false);
        var copy = Copy(source, userId, Now);
        copy.SeriesEventId = null;
        copy.OriginalInstanceKey = null;
        db.Events.Add(copy);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Created(EventDto.From(copy, userId), copy.Id);
    }

    // ---------------------------------------------------------------- update

    public async Task<MutationResult> UpdateAsync(
        Guid userId, Guid id, long baseVersion, EditScope? scope, string? instanceKey, Patch body, CancellationToken ct)
    {
        var e = await LoadWritableAsync(userId, id, ct).ConfigureAwait(false);
        Versions.Check(e, baseVersion, () => EventDto.From(e, userId));
        if (e.RecurrenceRule == null)
        {
            // A single event or an override row: the row itself.
            if (body.Has("calendarId") && e.SeriesEventId != null && body.GetGuid("calendarId") != e.CalendarId)
            {
                throw ApiException.Invalid("calendarId", "An instance of a series cannot move to another calendar.");
            }

            var oldCalendar = e.CalendarId;
            await ApplyAsync(e, body, userId, isNew: false, ct).ConfigureAwait(false);
            Touch(e, userId);
            await MoveOverridesAsync(e, oldCalendar, userId, ct).ConfigureAwait(false);
            await db.SaveChangesAsync(ct).ConfigureAwait(false);
            return MutationResult.Ok(EventDto.From(e, userId), e.Id);
        }

        switch (scope ?? EditScope.Series)
        {
            case EditScope.Series:
                return await UpdateSeriesAsync(e, userId, body, ct).ConfigureAwait(false);
            case EditScope.Instance:
                return await UpdateInstanceAsync(e, userId, RequireInstance(e, instanceKey), body, ct).ConfigureAwait(false);
            case EditScope.Following:
                var (instance, index) = RequireInstance(e, instanceKey);
                return index == 0
                    ? await UpdateSeriesAsync(e, userId, body, ct).ConfigureAwait(false)
                    : await SplitAsync(e, userId, instance, index, body, ct).ConfigureAwait(false);
            default:
                throw ApiException.Invalid("scope", "Unknown scope.");
        }
    }

    /// <summary>"All events": the master changes; if its timing changed, overrides and exclusions no longer line up and are dropped.</summary>
    private async Task<MutationResult> UpdateSeriesAsync(CalendarEvent master, Guid userId, Patch body, CancellationToken ct)
    {
        var before = Timing.Of(master);
        var oldCalendar = master.CalendarId;
        await ApplyAsync(master, body, userId, isNew: false, ct).ConfigureAwait(false);
        Touch(master, userId);
        if (Timing.Of(master) != before)
        {
            await DropChildrenAsync(master.Id, key => true, ct).ConfigureAwait(false);
        }

        await MoveOverridesAsync(master, oldCalendar, userId, ct).ConfigureAwait(false);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Ok(EventDto.From(master, userId), master.Id);
    }

    /// <summary>"Only this event": creates (or updates) the override row for the instance.</summary>
    private async Task<MutationResult> UpdateInstanceAsync(
        CalendarEvent master, Guid userId, (Instance Instance, int Index) found, Patch body, CancellationToken ct)
    {
        if (body.Has("recurrenceRule") && body.GetString("recurrenceRule") != null)
        {
            throw ApiException.Invalid("recurrenceRule", "A single instance cannot repeat.");
        }

        if (body.Has("calendarId") && body.GetGuid("calendarId") != master.CalendarId)
        {
            throw ApiException.Invalid("calendarId", "An instance of a series cannot move to another calendar.");
        }

        var key = found.Instance.Key;
        var existing = await Live.FirstOrDefaultAsync(x => x.SeriesEventId == master.Id && x.OriginalInstanceKey == key, ct).ConfigureAwait(false);
        var created = existing == null;
        var row = existing ?? NewOverride(master, found.Instance, userId);
        await ApplyAsync(row, body, userId, isNew: false, ct).ConfigureAwait(false);
        if (!created)
        {
            Touch(row, userId);
        }
        else
        {
            db.Events.Add(row);
        }

        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return created
            ? MutationResult.Created(EventDto.From(row, userId), row.Id)
            : MutationResult.Ok(EventDto.From(row, userId), row.Id);
    }

    /// <summary>
    /// "This and following": the old series ends before the instance and a new series starts
    /// at it. Later overrides and exclusions move to the new series if its timing still matches,
    /// otherwise they are dropped. Returns the new series master.
    /// </summary>
    private async Task<MutationResult> SplitAsync(
        CalendarEvent master, Guid userId, Instance instance, int index, Patch body, CancellationToken ct)
    {
        var now = Now;
        var rule = RecurrenceRule.Parse(master.RecurrenceRule!);

        var next = Copy(master, userId, now);
        SetTiming(next, instance);
        next.RecurrenceRule = (rule.Count != null ? rule with { Count = rule.Count - index } : rule).ToString();
        var expected = Timing.Of(next);
        await ApplyAsync(next, body, userId, isNew: false, ct).ConfigureAwait(false);
        db.Events.Add(next);

        master.RecurrenceRule = Truncated(master, rule, instance, index).ToString();
        Touch(master, userId);

        var keep = Timing.Of(next) == expected;
        // Keys are compared ordinally in memory: database collations may ignore punctuation.
        var overrides = (await db.Events
            .Where(x => x.SeriesEventId == master.Id && x.DeletedAt == null)
            .ToListAsync(ct).ConfigureAwait(false))
            .Where(x => string.CompareOrdinal(x.OriginalInstanceKey, instance.Key) >= 0);
        var exclusions = (await db.EventExclusions
            .Where(x => x.SeriesEventId == master.Id && x.DeletedAt == null)
            .ToListAsync(ct).ConfigureAwait(false))
            .Where(x => string.CompareOrdinal(x.OriginalInstanceKey, instance.Key) >= 0);
        foreach (var o in overrides)
        {
            if (keep)
            {
                o.SeriesEventId = next.Id;
                Touch(o, userId);
            }
            else
            {
                Versions.Tombstone(o, now);
            }
        }

        foreach (var x in exclusions)
        {
            if (keep)
            {
                x.SeriesEventId = next.Id;
                Versions.Touch(x, now);
            }
            else
            {
                Versions.Tombstone(x, now);
            }
        }

        // The new master must exist before rows point at it.
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Created(EventDto.From(next, userId), next.Id);
    }

    // ---------------------------------------------------------------- delete

    public async Task<MutationResult> DeleteAsync(
        Guid userId, Guid id, long baseVersion, EditScope? scope, string? instanceKey, CancellationToken ct)
    {
        var e = await LoadWritableAsync(userId, id, ct).ConfigureAwait(false);
        Versions.Check(e, baseVersion, () => EventDto.From(e, userId));
        var now = Now;

        if (e.SeriesEventId != null)
        {
            // Deleting an override deletes its instance: the override goes, an exclusion takes its place.
            Versions.Tombstone(e, now);
            var exclusion = await ExcludeAsync(e.SeriesEventId.Value, e.OriginalInstanceKey!, now, ct).ConfigureAwait(false);
            await db.SaveChangesAsync(ct).ConfigureAwait(false);
            return MutationResult.Ok(ExclusionDto.From(exclusion), exclusion.Id);
        }

        if (e.RecurrenceRule == null)
        {
            Versions.Tombstone(e, now);
            await db.SaveChangesAsync(ct).ConfigureAwait(false);
            return MutationResult.NoContent(e.Id);
        }

        switch (scope ?? EditScope.Series)
        {
            case EditScope.Instance:
                {
                    var (instance, _) = RequireInstance(e, instanceKey);
                    var row = await db.Events.FirstOrDefaultAsync(x => x.SeriesEventId == e.Id && x.OriginalInstanceKey == instance.Key && x.DeletedAt == null, ct).ConfigureAwait(false);
                    if (row != null)
                    {
                        Versions.Tombstone(row, now);
                    }

                    var exclusion = await ExcludeAsync(e.Id, instance.Key, now, ct).ConfigureAwait(false);
                    await db.SaveChangesAsync(ct).ConfigureAwait(false);
                    return MutationResult.Ok(ExclusionDto.From(exclusion), exclusion.Id);
                }

            case EditScope.Following:
                {
                    var (instance, index) = RequireInstance(e, instanceKey);
                    if (index > 0)
                    {
                        e.RecurrenceRule = Truncated(e, RecurrenceRule.Parse(e.RecurrenceRule), instance, index).ToString();
                        Touch(e, userId);
                        await DropChildrenAsync(e.Id, key => string.CompareOrdinal(key, instance.Key) >= 0, ct).ConfigureAwait(false);
                        await db.SaveChangesAsync(ct).ConfigureAwait(false);
                        return MutationResult.Ok(EventDto.From(e, userId), e.Id);
                    }

                    goto default;
                }

            default:
                Versions.Tombstone(e, now);
                await DropChildrenAsync(e.Id, key => true, ct).ConfigureAwait(false);
                await db.SaveChangesAsync(ct).ConfigureAwait(false);
                return MutationResult.NoContent(e.Id);
        }
    }

    // ---------------------------------------------------------------- helpers

    internal async Task<CalendarEvent> LoadWritableAsync(Guid userId, Guid id, CancellationToken ct)
    {
        var e = await Live.FirstOrDefaultAsync(x => x.Id == id, ct).ConfigureAwait(false) ?? throw ApiException.NotFound();
        await access.RequireWritableAsync(userId, e.CalendarId, ct).ConfigureAwait(false);
        return e;
    }

    private static (Instance, int) RequireInstance(CalendarEvent master, string? key)
    {
        if (string.IsNullOrEmpty(key))
        {
            throw ApiException.Invalid("instanceKey", "Required for this scope.");
        }

        return Instances.Find(master, key) ?? throw new ApiException(StatusCodes.Status422UnprocessableEntity,
            "INSTANCE_NOT_FOUND", "The series has no instance with this key.");
    }

    /// <summary>The old series' rule when it must end right before <paramref name="instance"/>.</summary>
    private static RecurrenceRule Truncated(CalendarEvent master, RecurrenceRule rule, Instance instance, int index) =>
        rule.Count != null
            ? rule with { Count = index }
            : master.IsAllDay
                ? rule with { Until = instance.StartDate!.Value.AddDays(-1).ToDateTime(TimeOnly.MinValue), UntilIsDate = true }
                : rule with { Until = DateTime.SpecifyKind(instance.StartUtc!.Value.AddSeconds(-1), DateTimeKind.Utc), UntilIsDate = false };

    private async Task<EventExclusion> ExcludeAsync(Guid seriesId, string key, DateTime now, CancellationToken ct)
    {
        var existing = await db.EventExclusions
            .FirstOrDefaultAsync(x => x.SeriesEventId == seriesId && x.OriginalInstanceKey == key && x.DeletedAt == null, ct)
            .ConfigureAwait(false);
        if (existing != null)
        {
            return existing;
        }

        var exclusion = new EventExclusion
        {
            Id = Guid.CreateVersion7(),
            SeriesEventId = seriesId,
            OriginalInstanceKey = key,
            CreatedAt = now,
            UpdatedAt = now,
            Version = 1,
        };
        db.EventExclusions.Add(exclusion);
        return exclusion;
    }

    private async Task DropChildrenAsync(Guid masterId, Func<string, bool> which, CancellationToken ct)
    {
        var now = Now;
        foreach (var o in await db.Events.Where(x => x.SeriesEventId == masterId && x.DeletedAt == null).ToListAsync(ct).ConfigureAwait(false))
        {
            if (which(o.OriginalInstanceKey!))
            {
                Versions.Tombstone(o, now);
            }
        }

        foreach (var x in await db.EventExclusions.Where(x => x.SeriesEventId == masterId && x.DeletedAt == null).ToListAsync(ct).ConfigureAwait(false))
        {
            if (which(x.OriginalInstanceKey))
            {
                Versions.Tombstone(x, now);
            }
        }
    }

    /// <summary>When a master moves to another calendar its overrides move with it.</summary>
    private async Task MoveOverridesAsync(CalendarEvent e, Guid oldCalendar, Guid userId, CancellationToken ct)
    {
        if (e.CalendarId == oldCalendar || e.RecurrenceRule == null)
        {
            return;
        }

        foreach (var o in await db.Events.Where(x => x.SeriesEventId == e.Id && x.DeletedAt == null).ToListAsync(ct).ConfigureAwait(false))
        {
            o.CalendarId = e.CalendarId;
            Touch(o, userId);
        }
    }

    internal void Touch(CalendarEvent e, Guid userId)
    {
        e.UpdatedByUserId = userId;
        Versions.Touch(e, Now);
    }

    private CalendarEvent NewOverride(CalendarEvent master, Instance instance, Guid userId)
    {
        var row = Copy(master, userId, Now);
        row.RecurrenceRule = null;
        row.SeriesEventId = master.Id;
        row.OriginalInstanceKey = instance.Key;
        SetTiming(row, instance);
        return row;
    }

    private static void SetTiming(CalendarEvent e, Instance instance)
    {
        e.StartAtUtc = instance.StartUtc;
        e.EndAtUtc = instance.EndUtc;
        e.StartDate = instance.StartDate;
        e.EndDateExclusive = instance.EndDateExclusive;
    }

    private static CalendarEvent Copy(CalendarEvent s, Guid userId, DateTime now) => new()
    {
        Id = Guid.CreateVersion7(),
        CalendarId = s.CalendarId,
        CreatedByUserId = userId,
        UpdatedByUserId = userId,
        Title = s.Title,
        Description = s.Description,
        Location = s.Location,
        Url = s.Url,
        StartAtUtc = s.StartAtUtc,
        EndAtUtc = s.EndAtUtc,
        StartDate = s.StartDate,
        EndDateExclusive = s.EndDateExclusive,
        TimezoneId = s.TimezoneId,
        IsAllDay = s.IsAllDay,
        CategoryId = s.CategoryId,
        CategoryName = s.CategoryName,
        CategoryColorHex = s.CategoryColorHex,
        ColorOverrideHex = s.ColorOverrideHex,
        RecurrenceRule = s.RecurrenceRule,
        SeriesEventId = s.SeriesEventId,
        OriginalInstanceKey = s.OriginalInstanceKey,
        Status = s.Status,
        Visibility = s.Visibility,
        Reminders = [.. s.Reminders.Select(r => new Reminder
        {
            Id = Guid.CreateVersion7(),
            MinutesBefore = r.MinutesBefore,
            Channel = r.Channel,
            IsEnabled = r.IsEnabled,
        })],
        CreatedAt = now,
        UpdatedAt = now,
        Version = 1,
    };

    /// <summary>Applies the fields present in <paramref name="body"/> and validates the result.</summary>
    /// <param name="sync">
    /// Row-level sync (POST /sync/mutations): an unchanged <c>categoryId</c> is kept as is (it may
    /// belong to another member), and a category that no longer exists keeps the snapshot sent by
    /// the client instead of failing a mutation that was queued offline.
    /// </param>
    internal async Task ApplyAsync(CalendarEvent e, Patch body, Guid userId, bool isNew, CancellationToken ct, bool sync = false)
    {
        if (isNew || body.Has("title"))
        {
            e.Title = body.RequiredText("title", 300);
        }

        if (!isNew && body.Has("calendarId"))
        {
            var target = body.GetGuid("calendarId") ?? throw ApiException.Invalid("calendarId", "Required.");
            if (target != e.CalendarId)
            {
                await access.RequireWritableAsync(userId, target, ct).ConfigureAwait(false);
                e.CalendarId = target;
            }
        }

        if (body.Has("description"))
        {
            e.Description = body.Text("description", 10000);
        }

        if (body.Has("location"))
        {
            e.Location = body.Text("location", 500);
        }

        if (body.Has("url"))
        {
            e.Url = body.Text("url", 2000);
        }

        if (body.Has("status"))
        {
            e.Status = body.OneOf("status", EventStatuses.All) ?? EventStatuses.Confirmed;
        }

        if (body.Has("visibility"))
        {
            e.Visibility = body.OneOf("visibility", EventVisibilities.All) ?? EventVisibilities.Default;
        }

        if (body.Has("colorOverrideHex"))
        {
            e.ColorOverrideHex = body.Color("colorOverrideHex");
        }

        if (body.Has("categoryId") && !(sync && !isNew && body.GetGuid("categoryId") == e.CategoryId))
        {
            var categoryId = body.GetGuid("categoryId");
            var category = categoryId == null
                ? null
                : await db.Categories.AsNoTracking()
                    .FirstOrDefaultAsync(c => c.Id == categoryId && c.UserId == userId && c.DeletedAt == null, ct)
                    .ConfigureAwait(false);
            if (sync && categoryId != null && category == null)
            {
                e.CategoryId = null;
                e.CategoryName = body.Text("categoryName", 60);
                e.CategoryColorHex = body.Color("categoryColorHex");
            }
            else if (categoryId == null)
            {
                e.CategoryId = null;
                e.CategoryName = null;
                e.CategoryColorHex = null;
            }
            else
            {
                if (category == null)
                {
                    throw ApiException.Invalid("categoryId", "Unknown category.");
                }

                e.CategoryId = category.Id;
                e.CategoryName = category.Name;
                e.CategoryColorHex = category.ColorHex;
            }
        }

        ApplyTiming(e, body, isNew);

        if (body.Has("recurrenceRule"))
        {
            var text = body.Text("recurrenceRule", 500);
            if (text == null)
            {
                e.RecurrenceRule = null;
            }
            else
            {
                if (e.SeriesEventId != null)
                {
                    throw ApiException.Invalid("recurrenceRule", "A single instance cannot repeat.");
                }

                RecurrenceRule rule;
                try
                {
                    rule = RecurrenceRule.Parse(text);
                }
                catch (FormatException ex)
                {
                    throw ApiException.Invalid("recurrenceRule", ex.Message);
                }

                if (rule.Until != null && rule.UntilIsDate != e.IsAllDay)
                {
                    throw ApiException.Invalid("recurrenceRule", e.IsAllDay
                        ? "UNTIL of an all-day series is a date (YYYYMMDD)."
                        : "UNTIL of a timed series is a UTC time (YYYYMMDDTHHMMSSZ).");
                }

                e.RecurrenceRule = rule.ToString();
            }
        }
        else if (e.RecurrenceRule != null)
        {
            // An all-day switch may have made the stored UNTIL the wrong kind.
            var rule = RecurrenceRule.Parse(e.RecurrenceRule);
            if (rule.Until != null && rule.UntilIsDate != e.IsAllDay)
            {
                throw ApiException.Invalid("recurrenceRule", "Send the rule again with an UNTIL that matches isAllDay.");
            }
        }

        if (body.Has("reminders"))
        {
            e.Reminders.Clear();
            var items = body.Array("reminders");
            if (items != null)
            {
                if (items.Value.GetArrayLength() > MaxReminders)
                {
                    throw ApiException.Invalid("reminders", $"At most {MaxReminders} reminders.");
                }

                foreach (var item in items.Value.EnumerateArray())
                {
                    var p = new Patch(item);
                    var minutes = p.GetInt("minutesBefore") ?? throw ApiException.Invalid("reminders.minutesBefore", "Required.");
                    if (minutes is < 0 or > MaxReminderMinutes)
                    {
                        throw ApiException.Invalid("reminders.minutesBefore", $"0–{MaxReminderMinutes}.");
                    }

                    e.Reminders.Add(new Reminder
                    {
                        Id = Guid.CreateVersion7(),
                        MinutesBefore = minutes,
                        Channel = p.OneOf("channel", ReminderChannels.All) ?? ReminderChannels.PushLocal,
                        IsEnabled = p.Bool("isEnabled") ?? true,
                    });
                }
            }
        }
    }

    private static void ApplyTiming(CalendarEvent e, Patch body, bool isNew)
    {
        if (isNew || body.Has("timezoneId"))
        {
            var zone = body.Text("timezoneId", 64) ?? (isNew ? "UTC" : e.TimezoneId);
            _ = TimeZones.Find(zone);
            e.TimezoneId = zone;
        }

        if (isNew || body.Has("isAllDay"))
        {
            e.IsAllDay = body.Bool("isAllDay") ?? false;
        }

        if (e.IsAllDay)
        {
            if (body.Has("startDate"))
            {
                e.StartDate = body.Date("startDate");
            }

            if (body.Has("endDateExclusive"))
            {
                e.EndDateExclusive = body.Date("endDateExclusive");
            }

            e.StartAtUtc = null;
            e.EndAtUtc = null;
            if (e.StartDate == null || e.EndDateExclusive == null)
            {
                throw ApiException.Invalid("startDate", "All-day events need startDate and endDateExclusive.");
            }

            if (e.EndDateExclusive <= e.StartDate)
            {
                throw ApiException.Invalid("endDateExclusive", "Must be after startDate (the end date is exclusive).");
            }
        }
        else
        {
            if (body.Has("startAt"))
            {
                e.StartAtUtc = body.Instant("startAt");
            }

            if (body.Has("endAt"))
            {
                e.EndAtUtc = body.Instant("endAt");
            }

            e.StartDate = null;
            e.EndDateExclusive = null;
            if (e.StartAtUtc == null || e.EndAtUtc == null)
            {
                throw ApiException.Invalid("startAt", "Timed events need startAt and endAt.");
            }

            if (e.EndAtUtc < e.StartAtUtc)
            {
                throw ApiException.Invalid("endAt", "Must not be before startAt.");
            }
        }
    }

    /// <summary>What decides instance keys: if it changes, existing overrides/exclusions no longer match.</summary>
    private sealed record Timing(DateTime? Start, DateTime? End, DateOnly? StartDate, DateOnly? EndDate, string Zone, bool AllDay, string? Rule)
    {
        public static Timing Of(CalendarEvent e) =>
            new(e.StartAtUtc, e.EndAtUtc, e.StartDate, e.EndDateExclusive, e.TimezoneId, e.IsAllDay, e.RecurrenceRule);
    }
}
