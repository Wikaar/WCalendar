using System.Globalization;
using System.Security.Claims;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using WCalendar.Api.Common;
using WCalendar.Api.Events;
using WCalendar.Infrastructure.Persistence;

namespace WCalendar.Api.Tasks;

public sealed record TaskDto(
    Guid Id,
    Guid? CalendarId,
    string Title,
    string? Notes,
    DateTime? DueAt,
    bool DueHasTime,
    string TimezoneId,
    string Priority,
    DateTime? CompletedAt,
    long Version,
    DateTime CreatedAt,
    DateTime UpdatedAt)
{
    public static TaskDto From(TaskItem t) => new(
        t.Id, t.CalendarId, t.Title, t.Notes,
        t.DueAtUtc == null ? null : DateTime.SpecifyKind(t.DueAtUtc.Value, DateTimeKind.Utc),
        t.DueHasTime, t.TimezoneId, t.Priority,
        t.CompletedAt == null ? null : DateTime.SpecifyKind(t.CompletedAt.Value, DateTimeKind.Utc),
        t.Version, t.CreatedAt, t.UpdatedAt);
}

/// <summary>Personal tasks (docs/DATA_MODEL.md → Task).</summary>
public sealed class TaskService(WCalendarDbContext db, Access access, EventService events, TimeProvider time)
{
    private DateTime Now => time.GetUtcNow().UtcDateTime;

    public async Task<IReadOnlyList<TaskDto>> ListAsync(Guid userId, string? status, DateTime? from, DateTime? to, CancellationToken ct)
    {
        var query = db.Tasks.AsNoTracking().Where(t => t.UserId == userId && t.DeletedAt == null);
        query = (status ?? "all").ToLowerInvariant() switch
        {
            "open" => query.Where(t => t.CompletedAt == null),
            "completed" => query.Where(t => t.CompletedAt != null),
            "all" => query,
            _ => throw ApiException.Invalid("status", "One of: open, completed, all."),
        };
        if (from != null)
        {
            query = query.Where(t => t.DueAtUtc >= from);
        }

        if (to != null)
        {
            query = query.Where(t => t.DueAtUtc < to);
        }

        var rows = await query.OrderBy(t => t.DueAtUtc == null).ThenBy(t => t.DueAtUtc).ThenBy(t => t.CreatedAt)
            .ToListAsync(ct).ConfigureAwait(false);
        return [.. rows.Select(TaskDto.From)];
    }

    public async Task<MutationResult> CreateAsync(Guid userId, Patch body, CancellationToken ct)
    {
        var now = Now;
        var task = new TaskItem
        {
            Id = Guid.CreateVersion7(),
            UserId = userId,
            CreatedAt = now,
            UpdatedAt = now,
            Version = 1,
        };
        await ApplyAsync(task, body, userId, isNew: true, ct).ConfigureAwait(false);
        db.Tasks.Add(task);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Created(TaskDto.From(task), task.Id);
    }

    public async Task<MutationResult> UpdateAsync(Guid userId, Guid id, long baseVersion, Patch body, CancellationToken ct)
    {
        var task = await FindAsync(userId, id, ct).ConfigureAwait(false);
        Versions.Check(task, baseVersion, () => TaskDto.From(task));
        await ApplyAsync(task, body, userId, isNew: false, ct).ConfigureAwait(false);
        Versions.Touch(task, Now);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Ok(TaskDto.From(task), task.Id);
    }

    /// <summary>Marks done; <c>{"completed": false}</c> reopens.</summary>
    public async Task<MutationResult> CompleteAsync(Guid userId, Guid id, long baseVersion, Patch body, CancellationToken ct)
    {
        var task = await FindAsync(userId, id, ct).ConfigureAwait(false);
        Versions.Check(task, baseVersion, () => TaskDto.From(task));
        var completed = body.Bool("completed") ?? true;
        var now = Now;
        task.CompletedAt = completed ? task.CompletedAt ?? now : null;
        Versions.Touch(task, now);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Ok(TaskDto.From(task), task.Id);
    }

    public async Task<MutationResult> DeleteAsync(Guid userId, Guid id, long baseVersion, CancellationToken ct)
    {
        var task = await FindAsync(userId, id, ct).ConfigureAwait(false);
        Versions.Check(task, baseVersion, () => TaskDto.From(task));
        Versions.Tombstone(task, Now);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.NoContent(task.Id);
    }

    /// <summary>Creates an event from the task (title, notes) and removes the task, in one transaction.</summary>
    public async Task<MutationResult> ConvertToEventAsync(Guid userId, Guid id, long baseVersion, JsonElement body, CancellationToken ct)
    {
        var task = await FindAsync(userId, id, ct).ConfigureAwait(false);
        Versions.Check(task, baseVersion, () => TaskDto.From(task));
        var fields = new Dictionary<string, object?>(StringComparer.Ordinal)
        {
            ["title"] = task.Title,
            ["description"] = task.Notes,
        };
        foreach (var p in new Patch(body).Body.EnumerateObject())
        {
            fields[p.Name] = p.Value;
        }

        var eventBody = JsonSerializer.SerializeToElement(fields);
        var created = await events.CreateAsync(userId, new Patch(eventBody), ct).ConfigureAwait(false);
        Versions.Tombstone(task, Now);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return created;
    }

    private async Task<TaskItem> FindAsync(Guid userId, Guid id, CancellationToken ct) =>
        await db.Tasks.FirstOrDefaultAsync(t => t.Id == id && t.UserId == userId && t.DeletedAt == null, ct).ConfigureAwait(false)
            ?? throw ApiException.NotFound();

    internal async Task ApplyAsync(TaskItem t, Patch body, Guid userId, bool isNew, CancellationToken ct)
    {
        if (isNew || body.Has("title"))
        {
            t.Title = body.RequiredText("title", 300);
        }

        if (body.Has("notes"))
        {
            t.Notes = body.Text("notes", 10000);
        }

        if (isNew || body.Has("timezoneId"))
        {
            var zone = body.Text("timezoneId", 64) ?? (isNew ? "UTC" : t.TimezoneId);
            _ = TimeZones.Find(zone);
            t.TimezoneId = zone;
        }

        if (body.Has("dueAt"))
        {
            t.DueAtUtc = body.Instant("dueAt");
        }

        if (body.Has("dueHasTime"))
        {
            t.DueHasTime = body.Bool("dueHasTime") ?? false;
        }

        if (t.DueAtUtc == null)
        {
            t.DueHasTime = false;
        }

        if (isNew || body.Has("priority"))
        {
            t.Priority = body.OneOf("priority", TaskPriorities.All) ?? TaskPriorities.Normal;
        }

        if (body.Has("calendarId"))
        {
            var calendarId = body.GetGuid("calendarId");
            if (calendarId != null && calendarId != t.CalendarId)
            {
                await access.RequireAsync(userId, calendarId.Value, Roles.Editor, ct).ConfigureAwait(false);
            }

            t.CalendarId = calendarId;
        }
    }
}

public static class TaskEndpoints
{
    public static void MapTasks(this RouteGroupBuilder api)
    {
        ArgumentNullException.ThrowIfNull(api);
        var group = api.MapGroup("/tasks").WithTags("Tasks");

        group.MapGet("", async (string? status, string? from, string? to, ClaimsPrincipal user, TaskService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.ListAsync(user.UserId(), status, Optional(from, "from"), Optional(to, "to"), ct).ConfigureAwait(false)));

        group.MapPost("", (JsonElement body, HttpContext http, ClaimsPrincipal user, TaskService svc, Idempotency idem) =>
            idem.RunAsync(http, user.UserId(), "task", "create",
                () => svc.CreateAsync(user.UserId(), new Patch(body), http.RequestAborted)));

        group.MapPatch("/{id:guid}", (Guid id, JsonElement body, HttpContext http, ClaimsPrincipal user, TaskService svc, Idempotency idem) =>
        {
            var version = Versions.Required(http);
            return idem.RunAsync(http, user.UserId(), "task", "update",
                () => svc.UpdateAsync(user.UserId(), id, version, new Patch(body), http.RequestAborted));
        });

        group.MapPost("/{id:guid}/complete", async (Guid id, HttpContext http, ClaimsPrincipal user, TaskService svc, Idempotency idem) =>
        {
            var version = Versions.Required(http);
            var body = await ReadOptionalBodyAsync(http).ConfigureAwait(false);
            return await idem.RunAsync(http, user.UserId(), "task", "complete",
                () => svc.CompleteAsync(user.UserId(), id, version, new Patch(body), http.RequestAborted)).ConfigureAwait(false);
        });

        group.MapPost("/{id:guid}/convert-to-event", (Guid id, JsonElement body, HttpContext http, ClaimsPrincipal user, TaskService svc, Idempotency idem) =>
        {
            var version = Versions.Required(http);
            return idem.RunAsync(http, user.UserId(), "task", "convert",
                () => svc.ConvertToEventAsync(user.UserId(), id, version, body, http.RequestAborted));
        });

        group.MapDelete("/{id:guid}", (Guid id, HttpContext http, ClaimsPrincipal user, TaskService svc, Idempotency idem) =>
        {
            var version = Versions.Required(http);
            return idem.RunAsync(http, user.UserId(), "task", "delete",
                () => svc.DeleteAsync(user.UserId(), id, version, http.RequestAborted));
        });
    }

    private static async Task<JsonElement> ReadOptionalBodyAsync(HttpContext http)
    {
        if (http.Request.ContentLength is null or 0 && !http.Request.HasJsonContentType())
        {
            return JsonSerializer.SerializeToElement(new { });
        }

        try
        {
            return await http.Request.ReadFromJsonAsync<JsonElement>(http.RequestAborted).ConfigureAwait(false);
        }
        catch (JsonException)
        {
            throw ApiException.Invalid("body", "Send a JSON object.");
        }
    }

    private static DateTime? Optional(string? value, string name) =>
        string.IsNullOrEmpty(value)
            ? null
            : DateTimeOffset.TryParse(value, CultureInfo.InvariantCulture, DateTimeStyles.None, out var dto)
                ? dto.UtcDateTime
                : throw ApiException.Invalid(name, "An ISO 8601 instant.");
}
