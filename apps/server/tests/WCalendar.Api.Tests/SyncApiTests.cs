using System.Net;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json.Nodes;
using Microsoft.EntityFrameworkCore;

namespace WCalendar.Api.Tests;

public sealed class SyncApiTests(DatabaseFixture database)
{
    private ApiFactory Factory => database.Require();

    private static object Mutation(string type, Guid id, string op, object? payload = null, long? baseVersion = null, Guid? key = null) => new
    {
        clientMutationId = key ?? Guid.NewGuid(),
        entityType = type,
        entityId = id,
        operation = op,
        baseVersion,
        payload,
    };

    private static async Task<JsonArray> PushAsync(TestUser user, params object[] mutations)
    {
        using var response = await user.Client.PostAsync(new Uri("/api/v1/sync/mutations", UriKind.Relative),
            System.Net.Http.Json.JsonContent.Create(new { mutations }));
        var body = JsonNode.Parse(await response.Content.ReadAsStringAsync())!;
        Assert.True(response.IsSuccessStatusCode, body.ToJsonString());
        return body["results"]!.AsArray();
    }

    private static async Task<(List<JsonNode> Changes, long Cursor)> PullAsync(TestUser user, long after)
    {
        var all = new List<JsonNode>();
        while (true)
        {
            var page = await user.GetJsonAsync($"/api/v1/sync/changes?afterCursor={after}&limit=7");
            all.AddRange(page["changes"]!.AsArray().Select(c => c!));
            after = page["nextCursor"]!.GetValue<long>();
            if (!page["hasMore"]!.GetValue<bool>())
            {
                return (all, after);
            }
        }
    }

    private static object TimedEvent(Guid calendarId, string title, string start = "2026-12-15T10:00:00Z", string end = "2026-12-15T11:00:00Z") =>
        new { calendarId, title, startAt = start, endAt = end, timezoneId = "Europe/Berlin", isAllDay = false };

    [Fact]
    public async Task Offline_queue_is_applied_once_with_client_ids()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        var calendarId = Guid.NewGuid();
        var eventId = Guid.NewGuid();
        var taskId = Guid.NewGuid();
        var categoryId = Guid.NewGuid();
        var key = Guid.NewGuid();

        var batch = new[]
        {
            Mutation("calendar", calendarId, "CREATE", new { name = "Офлайн", colorHex = "#2878f0" }, key: key),
            Mutation("category", categoryId, "CREATE", new { name = "Спорт", colorHex = "#20A66A", sortOrder = 9 }),
            Mutation("event", eventId, "CREATE", new
            {
                calendarId,
                title = "Бег",
                startAt = "2026-12-15T07:00:00Z",
                endAt = "2026-12-15T08:00:00Z",
                timezoneId = "Europe/Berlin",
                categoryId,
                reminders = new[] { new { minutesBefore = 15, channel = "PUSH_LOCAL", isEnabled = true } },
            }),
            Mutation("task", taskId, "CREATE", new { title = "Купить кроссовки", priority = "LOW", timezoneId = "UTC", completedAt = "2026-12-01T10:00:00Z" }),
        };
        var results = await PushAsync(user, batch);
        Assert.All(results, r => Assert.Equal("applied", r!.Str("status")));
        Assert.Equal(eventId, results[2]!["entity"]!.IdOf());
        Assert.Equal("Спорт", results[2]!["entity"]!.Str("categoryName"));
        Assert.NotNull(results[3]!["entity"]!["completedAt"]);

        // The response was lost; the client sends the same queue again.
        var again = await PushAsync(user, batch[0]);
        Assert.Equal("duplicate", again[0]!.Str("status"));
        Assert.Equal(calendarId, again[0]!["entity"]!.IdOf());
        Assert.Equal(2, (await user.GetJsonAsync("/api/v1/calendars")).AsArray().Count);

        // A new mutation id for an id that exists already: conflict with the current row.
        var clash = await PushAsync(user, Mutation("event", eventId, "CREATE", TimedEvent(calendarId, "Снова")));
        Assert.Equal("conflict", clash[0]!.Str("status"));
        Assert.Equal("Бег", clash[0]!["current"]!.Str("title"));
    }

    [Fact]
    public async Task Stale_and_deleted_rows_are_conflicts_never_overwrites()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        var calendarId = await user.DefaultCalendarIdAsync();
        var id = Guid.NewGuid();
        var created = (await PushAsync(user, Mutation("event", id, "CREATE", TimedEvent(calendarId, "Встреча"))))[0]!["entity"]!;

        // Device A edits.
        var a = await PushAsync(user, Mutation("event", id, "UPDATE", TimedEvent(calendarId, "Встреча A"), created.Ver()));
        Assert.Equal("applied", a[0]!.Str("status"));

        // Device B edited the same version offline.
        var b = await PushAsync(user, Mutation("event", id, "UPDATE", TimedEvent(calendarId, "Встреча B"), created.Ver()));
        Assert.Equal("conflict", b[0]!.Str("status"));
        Assert.Equal("VERSION_CONFLICT", b[0]!["error"]!.Str("code"));
        Assert.Equal("Встреча A", b[0]!["current"]!.Str("title"));
        Assert.Equal("Встреча A", (await user.GetJsonAsync($"/api/v1/events/{id}")).Str("title"));

        var current = a[0]!["entity"]!.Ver();
        var deleted = await PushAsync(user, Mutation("event", id, "DELETE", null, current));
        Assert.Equal("applied", deleted[0]!.Str("status"));
        Assert.True(deleted[0]!["entity"]!["deleted"]!.GetValue<bool>());

        // Deleting again (another device) is fine; editing a deleted row is a conflict.
        Assert.Equal("applied", (await PushAsync(user, Mutation("event", id, "DELETE", null, current)))[0]!.Str("status"));
        var edit = await PushAsync(user, Mutation("event", id, "UPDATE", TimedEvent(calendarId, "Поздно"), current));
        Assert.Equal("conflict", edit[0]!.Str("status"));
        Assert.True(edit[0]!["current"]!["deleted"]!.GetValue<bool>());

        var invalid = await PushAsync(user, Mutation("event", Guid.NewGuid(), "CREATE", new { calendarId, title = "" }));
        Assert.Equal("invalid", invalid[0]!.Str("status"));
        Assert.Equal("VALIDATION_FAILED", invalid[0]!["error"]!.Str("code"));
    }

    [Fact]
    public async Task Overrides_and_exclusions_are_rows()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        var calendarId = await user.DefaultCalendarIdAsync();
        var masterId = Guid.NewGuid();
        var overrideId = Guid.NewGuid();
        var exclusionId = Guid.NewGuid();
        var results = await PushAsync(user,
            Mutation("event", masterId, "CREATE", new
            {
                calendarId,
                title = "Йога",
                startAt = "2026-12-07T17:00:00Z",
                endAt = "2026-12-07T18:00:00Z",
                timezoneId = "Europe/Berlin",
                recurrenceRule = "FREQ=WEEKLY;COUNT=4",
            }),
            Mutation("event", overrideId, "CREATE", new
            {
                calendarId,
                title = "Йога (зал 2)",
                startAt = "2026-12-14T18:00:00Z",
                endAt = "2026-12-14T19:00:00Z",
                timezoneId = "Europe/Berlin",
                seriesEventId = masterId,
                originalInstanceKey = "2026-12-14T17:00:00.000Z",
            }),
            Mutation("exclusion", exclusionId, "CREATE", new { seriesEventId = masterId, originalInstanceKey = "2026-12-21T17:00:00.000Z" }));
        Assert.All(results, r => Assert.Equal("applied", r!.Str("status")));
        Assert.Equal(masterId, results[1]!["entity"]!["seriesEventId"]!.GetValue<Guid>());

        // The same instance excluded on another device: adopt the existing row.
        var twice = await PushAsync(user, Mutation("exclusion", Guid.NewGuid(), "CREATE", new { seriesEventId = masterId, originalInstanceKey = "2026-12-21T17:00:00.000Z" }));
        Assert.Equal("conflict", twice[0]!.Str("status"));
        Assert.Equal(exclusionId, twice[0]!["current"]!.IdOf());

        var range = await user.GetJsonAsync("/api/v1/events?from=2026-12-01T00:00:00Z&to=2027-01-01T00:00:00Z");
        Assert.Equal(2, range["events"]!.AsArray().Count);
        Assert.Single(range["exclusions"]!.AsArray());

        var undo = await PushAsync(user, Mutation("exclusion", exclusionId, "DELETE", null, 1));
        Assert.Equal("applied", undo[0]!.Str("status"));
        Assert.Empty((await user.GetJsonAsync("/api/v1/events?from=2026-12-01T00:00:00Z&to=2027-01-01T00:00:00Z"))["exclusions"]!.AsArray());
    }

    [Fact]
    public async Task Feed_delivers_own_and_shared_changes_only()
    {
        using var owner = await TestUser.RegisterAsync(Factory, "Анна");
        using var member = await TestUser.RegisterAsync(Factory, "Борис");
        using var stranger = await TestUser.RegisterAsync(Factory, "Вера");
        var (initial, ownerCursor) = await PullAsync(owner, 0);
        Assert.Contains(initial, c => c.Str("entityType") == "calendar" && c.Str("operation") == "UPSERT");
        Assert.Equal(8, initial.Count(c => c.Str("entityType") == "category"));
        var (_, memberCursor) = await PullAsync(member, 0);
        var (_, strangerCursor) = await PullAsync(stranger, 0);

        var family = await owner.OkAsync(HttpMethod.Post, "/api/v1/calendars", new { name = "Семья", colorHex = "#D6457A" });
        owner.Share(family.IdOf(), member, "EDITOR");
        var dinner = await owner.OkAsync(HttpMethod.Post, "/api/v1/events", TimedEvent(family.IdOf(), "Ужин"));
        await owner.OkAsync(HttpMethod.Post, "/api/v1/tasks", new { title = "Личное" });

        var (memberChanges, memberNext) = await PullAsync(member, memberCursor);
        Assert.Contains(memberChanges, c => c.Str("entityType") == "event" && c.IdOfEntity() == dinner.IdOf() && c["entity"]!.Str("title") == "Ужин");
        Assert.Contains(memberChanges, c => c.Str("entityType") == "calendarMember" && c["entity"]!["userId"]!.GetValue<Guid>() == member.Id);
        Assert.DoesNotContain(memberChanges, c => c.Str("entityType") == "task");
        Assert.True(memberNext > memberCursor);

        var (strangerChanges, _) = await PullAsync(stranger, strangerCursor);
        Assert.Empty(strangerChanges);

        // Moving the event out of the shared calendar removes it for the member.
        var personal = await owner.DefaultCalendarIdAsync();
        await owner.OkAsync(HttpMethod.Patch, $"/api/v1/events/{dinner.IdOf()}", new { calendarId = personal }, version: dinner.Ver());
        var (moved, memberNext2) = await PullAsync(member, memberNext);
        var change = Assert.Single(moved, c => c.IdOfEntity() == dinner.IdOf());
        Assert.Equal("DELETE", change.Str("operation"));
        Assert.Null(change["entity"]);

        // Access removed: the member's own feed gets the membership DELETE.
        owner.Db(db =>
        {
            var m = db.CalendarMembers.Single(x => x.CalendarId == family.IdOf() && x.UserId == member.Id);
            m.DeletedAt = DateTime.UtcNow;
            m.Version++;
            m.UpdatedAt = DateTime.UtcNow;
            return db.SaveChanges();
        });
        var (removed, _) = await PullAsync(member, memberNext2);
        var membership = Assert.Single(removed, c => c.Str("entityType") == "calendarMember");
        Assert.Equal("DELETE", membership.Str("operation"));
        Assert.Equal(family.IdOf(), membership["entity"]!["calendarId"]!.GetValue<Guid>());

        var (ownerChanges, _) = await PullAsync(owner, ownerCursor);
        Assert.Contains(ownerChanges, c => c.Str("entityType") == "task");
    }

    [Fact]
    public async Task Snapshot_pages_through_everything_and_old_cursors_expire()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        var calendarId = await user.DefaultCalendarIdAsync();
        for (var i = 0; i < 5; i++)
        {
            await user.OkAsync(HttpMethod.Post, "/api/v1/events", TimedEvent(calendarId, $"Событие {i}"));
        }

        var items = new List<JsonNode>();
        string? token = null;
        long? cursor = null;
        var pages = 0;
        do
        {
            var page = await user.GetJsonAsync("/api/v1/sync/snapshot?limit=4" + (token == null ? "" : "&pageToken=" + Uri.EscapeDataString(token)));
            items.AddRange(page["items"]!.AsArray().Select(x => x!));
            cursor ??= page["cursor"]!.GetValue<long>();
            Assert.Equal(cursor, page["cursor"]!.GetValue<long>());
            token = page["nextPageToken"]?.GetValue<string>();
            pages++;
        }
        while (token != null);

        Assert.True(pages >= 4);
        Assert.Equal(1 + 1 + 8 + 5, items.Count); // calendar, membership, categories, events
        Assert.Equal(items.Count, items.Select(x => x["entity"]!.Str("id")).Distinct().Count());
        var (after, _) = await PullAsync(user, cursor!.Value);
        Assert.Empty(after);

        var calendarSnapshot = await user.GetJsonAsync($"/api/v1/sync/calendars/{calendarId}/snapshot");
        Assert.Equal(1 + 1 + 5, calendarSnapshot["items"]!.AsArray().Count);

        user.Db(db => db.SyncStates.Where(s => s.Id == 1)
            .ExecuteUpdate(s => s.SetProperty(x => x.PurgedThroughCursor, cursor.Value)));
        try
        {
            using var expired = await user.Client.GetAsync(new Uri($"/api/v1/sync/changes?afterCursor={cursor - 1}", UriKind.Relative));
            Assert.Equal(HttpStatusCode.Gone, expired.StatusCode);
            Assert.Equal("CURSOR_EXPIRED", JsonNode.Parse(await expired.Content.ReadAsStringAsync()).Code());
            using var fine = await user.Client.GetAsync(new Uri($"/api/v1/sync/changes?afterCursor={cursor}", UriKind.Relative));
            Assert.Equal(HttpStatusCode.OK, fine.StatusCode);
        }
        finally
        {
            user.Db(db => db.SyncStates.Where(s => s.Id == 1).ExecuteUpdate(s => s.SetProperty(x => x.PurgedThroughCursor, 0L)));
        }
    }

    [Fact]
    public async Task Viewers_cannot_push_changes()
    {
        using var owner = await TestUser.RegisterAsync(Factory);
        using var viewer = await TestUser.RegisterAsync(Factory);
        var calendarId = await owner.DefaultCalendarIdAsync();
        owner.Share(calendarId, viewer, "VIEWER");
        var results = await PushAsync(viewer, Mutation("event", Guid.NewGuid(), "CREATE", TimedEvent(calendarId, "Нельзя")));
        Assert.Equal("forbidden", results[0]!.Str("status"));

        using var stranger = await TestUser.RegisterAsync(Factory);
        var hidden = await PushAsync(stranger, Mutation("calendar", calendarId, "UPDATE", new { name = "Моё" }, 1));
        Assert.Equal("notFound", hidden[0]!.Str("status"));
    }

    [Fact]
    public async Task Realtime_socket_announces_changes()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        var client = Factory.Server.CreateWebSocketClient();
        var token = user.Auth["accessToken"]!.GetValue<string>();
        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(20));
        using var socket = await client.ConnectAsync(new Uri(Factory.Server.BaseAddress, $"/api/v1/realtime?access_token={token}"), cts.Token);
        Assert.Equal("hello", (await ReceiveAsync(socket, cts.Token)).Str("type"));

        var created = await user.OkAsync(HttpMethod.Post, "/api/v1/events", TimedEvent(await user.DefaultCalendarIdAsync(), "Сигнал"));
        JsonNode message;
        do
        {
            message = await ReceiveAsync(socket, cts.Token);
        }
        while (message.Str("type") != "entity.changed" || message.Str("entityId") != created.Str("id"));

        Assert.Equal("event", message.Str("entityType"));
        await socket.CloseAsync(WebSocketCloseStatus.NormalClosure, null, cts.Token);
    }

    private static async Task<JsonNode> ReceiveAsync(WebSocket socket, CancellationToken ct)
    {
        var buffer = new byte[4096];
        var result = await socket.ReceiveAsync(buffer, ct);
        return JsonNode.Parse(Encoding.UTF8.GetString(buffer, 0, result.Count))!;
    }
}

internal static class SyncJson
{
    public static Guid IdOfEntity(this JsonNode change) => change["entityId"]!.GetValue<Guid>();
}
