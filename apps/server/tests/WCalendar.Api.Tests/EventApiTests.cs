using System.Net;
using System.Text.Json.Nodes;

namespace WCalendar.Api.Tests;

public sealed class EventApiTests(DatabaseFixture database)
{
    private ApiFactory Factory => database.Require();

    private static async Task<JsonNode> WeeklyAsync(TestUser user, int count = 5) =>
        await user.OkAsync(HttpMethod.Post, "/api/v1/events", new
        {
            calendarId = await user.DefaultCalendarIdAsync(),
            title = "Планёрка",
            startAt = "2026-12-07T09:00:00+01:00",
            endAt = "2026-12-07T09:30:00+01:00",
            timezoneId = "Europe/Berlin",
            recurrenceRule = $"FREQ=WEEKLY;COUNT={count}",
            reminders = new[] { new { minutesBefore = 10, channel = "PUSH_LOCAL" } },
        });

    [Fact]
    public async Task Create_validates_and_range_returns_events()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        var calendarId = await user.DefaultCalendarIdAsync();

        var (backwards, error) = await user.SendAsync(HttpMethod.Post, "/api/v1/events", new
        {
            calendarId,
            title = "Назад",
            startAt = "2026-12-10T10:00:00Z",
            endAt = "2026-12-10T09:00:00Z",
        });
        Assert.Equal(HttpStatusCode.UnprocessableEntity, backwards);
        Assert.Equal("VALIDATION_FAILED", error.Code());

        var (noOffset, _) = await user.SendAsync(HttpMethod.Post, "/api/v1/events", new
        {
            calendarId,
            title = "Без зоны",
            startAt = "2026-12-10T10:00:00",
            endAt = "2026-12-10T11:00:00",
        });
        Assert.Equal(HttpStatusCode.UnprocessableEntity, noOffset);

        var (allDayBad, _) = await user.SendAsync(HttpMethod.Post, "/api/v1/events", new
        {
            calendarId,
            title = "Отпуск",
            isAllDay = true,
            startDate = "2026-12-24",
            endDateExclusive = "2026-12-24",
        });
        Assert.Equal(HttpStatusCode.UnprocessableEntity, allDayBad);

        var vacation = await user.OkAsync(HttpMethod.Post, "/api/v1/events", new
        {
            calendarId,
            title = "Отпуск",
            isAllDay = true,
            startDate = "2026-12-24",
            endDateExclusive = "2027-01-02",
        });
        Assert.Null(vacation["startAt"]);
        var meeting = await WeeklyAsync(user);
        Assert.Equal("2026-12-07T08:00:00Z", meeting.Str("startAt"));
        Assert.Single(meeting["reminders"]!.AsArray());

        var copy = await user.OkAsync(HttpMethod.Post, $"/api/v1/events/{vacation.IdOf()}/duplicate");
        Assert.NotEqual(vacation.IdOf(), copy.IdOf());

        var range = await user.GetJsonAsync("/api/v1/events?from=2026-12-01T00:00:00Z&to=2027-01-01T00:00:00Z");
        Assert.Equal(3, range["events"]!.AsArray().Count);
        var outside = await user.GetJsonAsync("/api/v1/events?from=2027-02-01T00:00:00Z&to=2027-03-01T00:00:00Z");
        Assert.Single(outside["events"]!.AsArray()); // the series master starts before the range; the client expands it
    }

    [Fact]
    public async Task Instance_edit_creates_an_override_and_instance_delete_an_exclusion()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        var series = await WeeklyAsync(user);
        var url = $"/api/v1/events/{series.IdOf()}";

        var (unknown, unknownError) = await user.SendAsync(HttpMethod.Patch, url + "?scope=instance&instanceKey=2026-12-08T08:00:00.000Z",
            new { title = "Нет такого" }, version: series.Ver());
        Assert.Equal(HttpStatusCode.UnprocessableEntity, unknown);
        Assert.Equal("INSTANCE_NOT_FOUND", unknownError.Code());

        var (created, overBody) = await user.SendAsync(HttpMethod.Patch, url + "?scope=instance&instanceKey=2026-12-14T08:00:00.000Z",
            new { title = "Планёрка (перенос)", startAt = "2026-12-14T10:00:00Z", endAt = "2026-12-14T10:30:00Z" }, version: series.Ver());
        Assert.Equal(HttpStatusCode.Created, created);
        var over = overBody!;
        Assert.Equal(series.IdOf(), over["seriesEventId"]!.GetValue<Guid>());
        Assert.Equal("2026-12-14T08:00:00.000Z", over.Str("originalInstanceKey"));
        Assert.Null(over["recurrenceRule"]);

        var excluded = await user.OkAsync(HttpMethod.Delete, url + "?scope=instance&instanceKey=2026-12-21T08:00:00.000Z", version: series.Ver());
        Assert.Equal("2026-12-21T08:00:00.000Z", excluded.Str("originalInstanceKey"));

        // Deleting the override removes that instance too.
        var overExcluded = await user.OkAsync(HttpMethod.Delete, $"/api/v1/events/{over.IdOf()}", version: over.Ver());
        Assert.Equal("2026-12-14T08:00:00.000Z", overExcluded.Str("originalInstanceKey"));

        var range = await user.GetJsonAsync("/api/v1/events?from=2026-12-01T00:00:00Z&to=2027-01-31T00:00:00Z");
        Assert.Single(range["events"]!.AsArray());
        Assert.Equal(2, range["exclusions"]!.AsArray().Count);

        // Changing the series timing drops exclusions that no longer line up.
        var fresh = await user.GetJsonAsync(url);
        await user.OkAsync(HttpMethod.Patch, url + "?scope=series", new { startAt = "2026-12-07T09:00:00Z", endAt = "2026-12-07T09:30:00Z" }, version: fresh.Ver());
        var after = await user.GetJsonAsync("/api/v1/events?from=2026-12-01T00:00:00Z&to=2027-01-31T00:00:00Z");
        Assert.Empty(after["exclusions"]!.AsArray());
    }

    [Fact]
    public async Task This_and_following_splits_the_series()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        var series = await WeeklyAsync(user, count: 5);
        var url = $"/api/v1/events/{series.IdOf()}";
        await user.OkAsync(HttpMethod.Patch, url + "?scope=instance&instanceKey=2026-12-28T08:00:00.000Z",
            new { title = "Последняя в году" }, version: series.Ver());
        await user.OkAsync(HttpMethod.Delete, url + "?scope=instance&instanceKey=2027-01-04T08:00:00.000Z", version: series.Ver());

        var current = await user.GetJsonAsync(url);
        var (status, nextBody) = await user.SendAsync(HttpMethod.Patch, url + "?scope=following&instanceKey=2026-12-21T08:00:00.000Z",
            new { title = "Планёрка 2.0" }, version: current.Ver());
        Assert.Equal(HttpStatusCode.Created, status);
        var next = nextBody!;
        Assert.Equal("Планёрка 2.0", next.Str("title"));
        Assert.Equal("2026-12-21T08:00:00Z", next.Str("startAt"));
        Assert.Equal("FREQ=WEEKLY;COUNT=3", next.Str("recurrenceRule"));

        var old = await user.GetJsonAsync(url);
        Assert.Equal("FREQ=WEEKLY;COUNT=2", old.Str("recurrenceRule"));

        // Timing unchanged, so the later override and exclusion follow the new series.
        var range = await user.GetJsonAsync("/api/v1/events?from=2026-12-01T00:00:00Z&to=2027-01-31T00:00:00Z");
        var moved = range["events"]!.AsArray().Single(e => e!["seriesEventId"] != null)!;
        Assert.Equal(next.IdOf(), moved["seriesEventId"]!.GetValue<Guid>());
        Assert.Equal(next.IdOf(), Assert.Single(range["exclusions"]!.AsArray())!["seriesEventId"]!.GetValue<Guid>());

        // Delete "this and following" from the second instance of the new series.
        var deleted = await user.OkAsync(HttpMethod.Delete, $"/api/v1/events/{next.IdOf()}?scope=following&instanceKey=2026-12-28T08:00:00.000Z", version: next.Ver());
        Assert.Equal("FREQ=WEEKLY;COUNT=1", deleted.Str("recurrenceRule"));
        var final = await user.GetJsonAsync("/api/v1/events?from=2026-12-01T00:00:00Z&to=2027-01-31T00:00:00Z");
        Assert.Equal(2, final["events"]!.AsArray().Count);
        Assert.Empty(final["exclusions"]!.AsArray());

        var (gone, _) = await user.SendAsync(HttpMethod.Delete, url, version: old.Ver());
        Assert.Equal(HttpStatusCode.NoContent, gone);
    }

    [Fact]
    public async Task Roles_limit_what_members_can_do()
    {
        using var owner = await TestUser.RegisterAsync(Factory, "Владелец");
        using var editor = await TestUser.RegisterAsync(Factory, "Редактор");
        using var viewer = await TestUser.RegisterAsync(Factory, "Зритель");
        using var stranger = await TestUser.RegisterAsync(Factory, "Чужой");
        var calendar = await owner.OkAsync(HttpMethod.Post, "/api/v1/calendars", new { name = "Семья", colorHex = "#D6457A" });
        var calendarId = calendar.IdOf();
        owner.Share(calendarId, editor, "EDITOR");
        owner.Share(calendarId, viewer, "VIEWER");

        var e = await owner.OkAsync(HttpMethod.Post, "/api/v1/events", new
        {
            calendarId,
            title = "Ужин",
            startAt = "2026-12-12T17:00:00Z",
            endAt = "2026-12-12T19:00:00Z",
        });
        var secret = await owner.OkAsync(HttpMethod.Post, "/api/v1/events", new
        {
            calendarId,
            title = "Подарок для всех",
            description = "Не говорить!",
            startAt = "2026-12-13T17:00:00Z",
            endAt = "2026-12-13T18:00:00Z",
            visibility = "PRIVATE",
        });
        var eventUrl = $"/api/v1/events/{e.IdOf()}";
        var body = new { calendarId, title = "Ещё", startAt = "2026-12-14T17:00:00Z", endAt = "2026-12-14T18:00:00Z" };

        // Viewer: reads, cannot write.
        Assert.Equal("VIEWER", (await viewer.GetJsonAsync($"/api/v1/calendars/{calendarId}")).Str("role"));
        Assert.Equal("Ужин", (await viewer.GetJsonAsync(eventUrl)).Str("title"));
        Assert.Equal(HttpStatusCode.Forbidden, (await viewer.SendAsync(HttpMethod.Post, "/api/v1/events", body)).Status);
        Assert.Equal(HttpStatusCode.Forbidden, (await viewer.SendAsync(HttpMethod.Patch, eventUrl, new { title = "x" }, version: e.Ver())).Status);
        Assert.Equal(HttpStatusCode.Forbidden, (await viewer.SendAsync(HttpMethod.Delete, eventUrl, version: e.Ver())).Status);

        // Private events of others show only busy time.
        var hidden = await viewer.GetJsonAsync($"/api/v1/events/{secret.IdOf()}");
        Assert.Equal("", hidden.Str("title"));
        Assert.Null(hidden["description"]);
        Assert.Equal("Подарок для всех", (await owner.GetJsonAsync($"/api/v1/events/{secret.IdOf()}")).Str("title"));

        // Editor: edits events, cannot manage the calendar.
        var edited = await editor.OkAsync(HttpMethod.Patch, eventUrl, new { title = "Ужин у бабушки" }, version: e.Ver());
        Assert.Equal(editor.Id, edited["updatedByUserId"]!.GetValue<Guid>());
        await editor.OkAsync(HttpMethod.Post, "/api/v1/events", body);
        Assert.Equal(HttpStatusCode.Forbidden, (await editor.SendAsync(HttpMethod.Patch, $"/api/v1/calendars/{calendarId}", new { name = "Моё" }, version: calendar.Ver())).Status);
        Assert.Equal(HttpStatusCode.Forbidden, (await editor.SendAsync(HttpMethod.Delete, $"/api/v1/calendars/{calendarId}", version: calendar.Ver())).Status);

        // Non-members cannot even tell the calendar exists.
        using (var response = await stranger.Client.GetAsync(new Uri(eventUrl, UriKind.Relative)))
        {
            Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
        }

        using (var response = await stranger.Client.GetAsync(new Uri($"/api/v1/calendars/{calendarId}", UriKind.Relative)))
        {
            Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
        }

        Assert.Equal(HttpStatusCode.NotFound, (await stranger.SendAsync(HttpMethod.Post, "/api/v1/events", body)).Status);
        Assert.Empty((await stranger.GetJsonAsync("/api/v1/events?from=2026-12-01T00:00:00Z&to=2027-01-01T00:00:00Z"))["events"]!.AsArray());
        Assert.Equal(3, (await viewer.GetJsonAsync($"/api/v1/events?calendarIds={calendarId}&from=2026-12-01T00:00:00Z&to=2027-01-01T00:00:00Z"))["events"]!.AsArray().Count);

        // Owner can archive the shared calendar; then nobody can write to it.
        await owner.OkAsync(HttpMethod.Delete, $"/api/v1/calendars/{calendarId}", version: calendar.Ver());
        var latest = await editor.GetJsonAsync(eventUrl);
        Assert.Equal(HttpStatusCode.UnprocessableEntity, (await editor.SendAsync(HttpMethod.Patch, eventUrl, new { title = "x" }, version: latest.Ver())).Status);
    }
}
