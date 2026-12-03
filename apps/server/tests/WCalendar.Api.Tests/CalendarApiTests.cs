using System.Net;
using System.Text.Json.Nodes;

namespace WCalendar.Api.Tests;

public sealed class CalendarApiTests(DatabaseFixture database)
{
    private ApiFactory Factory => database.Require();

    [Fact]
    public async Task Mutations_require_idempotency_key_and_replay_it()
    {
        using var user = await TestUser.RegisterAsync(Factory);

        using (var noKey = await user.Client.PostAsync(new Uri("/api/v1/calendars", UriKind.Relative),
            System.Net.Http.Json.JsonContent.Create(new { name = "Работа", colorHex = "#2878F0" })))
        {
            Assert.Equal(HttpStatusCode.UnprocessableEntity, noKey.StatusCode);
        }

        var key = Guid.NewGuid();
        var (s1, first) = await user.SendAsync(HttpMethod.Post, "/api/v1/calendars", new { name = "Работа", colorHex = "#2878f0" }, key: key);
        var (s2, second) = await user.SendAsync(HttpMethod.Post, "/api/v1/calendars", new { name = "Работа", colorHex = "#2878f0" }, key: key);
        Assert.Equal(HttpStatusCode.Created, s1);
        Assert.Equal(HttpStatusCode.Created, s2);
        Assert.Equal(first!.IdOf(), second!.IdOf());
        Assert.Equal("#2878F0", first!.Str("colorHex"));
        Assert.Equal(2, (await user.GetJsonAsync("/api/v1/calendars")).AsArray().Count);

        var (reused, error) = await user.SendAsync(HttpMethod.Post, "/api/v1/categories", new { name = "X", colorHex = "#000000" }, key: key);
        Assert.Equal(HttpStatusCode.UnprocessableEntity, reused);
        Assert.Equal("IDEMPOTENCY_KEY_REUSED", error.Code());
    }

    [Fact]
    public async Task Updates_need_the_current_version()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        var calendar = await user.OkAsync(HttpMethod.Post, "/api/v1/calendars", new { name = "Дом", colorHex = "#20A66A" });
        var url = $"/api/v1/calendars/{calendar.IdOf()}";

        var (missing, missingBody) = await user.SendAsync(HttpMethod.Patch, url, new { name = "Дача" });
        Assert.Equal(HttpStatusCode.PreconditionRequired, missing);
        Assert.Equal("PRECONDITION_REQUIRED", missingBody.Code());

        var updated = await user.OkAsync(HttpMethod.Patch, url, new { name = "Дача" }, version: calendar.Ver());
        Assert.Equal(calendar.Ver() + 1, updated.Ver());

        var (stale, conflict) = await user.SendAsync(HttpMethod.Patch, url, new { name = "Город" }, version: calendar.Ver());
        Assert.Equal(HttpStatusCode.Conflict, stale);
        Assert.Equal("VERSION_CONFLICT", conflict.Code());
        Assert.Equal("Дача", conflict!["current"]!.Str("name"));
    }

    [Fact]
    public async Task Calendar_archive_then_permanent_delete()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        var calendar = await user.OkAsync(HttpMethod.Post, "/api/v1/calendars", new { name = "Старый", colorHex = "#E58A19" });
        var url = $"/api/v1/calendars/{calendar.IdOf()}";
        await user.OkAsync(HttpMethod.Post, "/api/v1/events", new
        {
            calendarId = calendar.IdOf(),
            title = "Встреча",
            startAt = "2026-12-10T09:00:00Z",
            endAt = "2026-12-10T10:00:00Z",
        });

        var (notArchived, error) = await user.SendAsync(HttpMethod.Delete, url + "?permanent=true", version: calendar.Ver());
        Assert.Equal(HttpStatusCode.UnprocessableEntity, notArchived);
        Assert.Equal("NOT_ARCHIVED", error.Code());

        var archived = await user.OkAsync(HttpMethod.Delete, url, version: calendar.Ver());
        Assert.True(archived["isArchived"]!.GetValue<bool>());

        var (createInArchived, archivedError) = await user.SendAsync(HttpMethod.Post, "/api/v1/events", new
        {
            calendarId = calendar.IdOf(),
            title = "Нельзя",
            startAt = "2026-12-11T09:00:00Z",
            endAt = "2026-12-11T10:00:00Z",
        });
        Assert.Equal(HttpStatusCode.UnprocessableEntity, createInArchived);
        Assert.Equal("CALENDAR_ARCHIVED", archivedError.Code());

        var (deleted, _) = await user.SendAsync(HttpMethod.Delete, url + "?permanent=true", version: archived.Ver());
        Assert.Equal(HttpStatusCode.NoContent, deleted);
        Assert.Single((await user.GetJsonAsync("/api/v1/calendars")).AsArray());
        Assert.Equal(0, user.Db(db => db.Events.Count(e => e.CalendarId == calendar.IdOf() && e.DeletedAt == null)));

        var defaultId = await user.DefaultCalendarIdAsync();
        var defaultCalendar = await user.GetJsonAsync($"/api/v1/calendars/{defaultId}");
        var (deleteDefault, defaultError) = await user.SendAsync(HttpMethod.Delete, $"/api/v1/calendars/{defaultId}", version: defaultCalendar.Ver());
        Assert.Equal(HttpStatusCode.UnprocessableEntity, deleteDefault);
        Assert.Equal("DEFAULT_CALENDAR", defaultError.Code());
    }

    [Fact]
    public async Task Deleting_a_category_keeps_the_event_snapshot()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        var category = await user.OkAsync(HttpMethod.Post, "/api/v1/categories", new { name = "Хобби", colorHex = "#10AFC0" });
        Assert.Equal(8, category["sortOrder"]!.GetValue<int>());
        var e = await user.OkAsync(HttpMethod.Post, "/api/v1/events", new
        {
            calendarId = await user.DefaultCalendarIdAsync(),
            title = "Гитара",
            startAt = "2026-12-12T18:00:00Z",
            endAt = "2026-12-12T19:00:00Z",
            categoryId = category.IdOf(),
        });
        Assert.Equal("Хобби", e.Str("categoryName"));

        var renamed = await user.OkAsync(HttpMethod.Patch, $"/api/v1/categories/{category.IdOf()}", new { name = "Музыка" }, version: category.Ver());
        var afterRename = await user.GetJsonAsync($"/api/v1/events/{e.IdOf()}");
        Assert.Equal("Музыка", afterRename.Str("categoryName"));

        await user.OkAsync(HttpMethod.Delete, $"/api/v1/categories/{category.IdOf()}", version: renamed.Ver());
        var after = await user.GetJsonAsync($"/api/v1/events/{e.IdOf()}");
        Assert.Null(after["categoryId"]);
        Assert.Equal("Музыка", after.Str("categoryName"));
        Assert.True(after.Ver() > afterRename.Ver());
        Assert.Equal(8, (await user.GetJsonAsync("/api/v1/categories")).AsArray().Count);
    }

    [Fact]
    public async Task Category_reorder_is_all_or_nothing()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        var categories = (await user.GetJsonAsync("/api/v1/categories")).AsArray();
        var a = categories[0]!;
        var b = categories[1]!;

        var (stale, _) = await user.SendAsync(HttpMethod.Post, "/api/v1/categories/reorder", new
        {
            items = new object[]
            {
                new { id = a.IdOf(), baseVersion = a.Ver(), sortOrder = 1 },
                new { id = b.IdOf(), baseVersion = b.Ver() + 5, sortOrder = 0 },
            },
        });
        Assert.Equal(HttpStatusCode.Conflict, stale);
        Assert.Equal(a.Str("name"), (await user.GetJsonAsync("/api/v1/categories")).AsArray()[0]!.Str("name"));

        var reordered = (await user.OkAsync(HttpMethod.Post, "/api/v1/categories/reorder", new
        {
            items = new object[]
            {
                new { id = a.IdOf(), baseVersion = a.Ver(), sortOrder = 1 },
                new { id = b.IdOf(), baseVersion = b.Ver(), sortOrder = 0 },
            },
        })).AsArray();
        Assert.Equal(b.Str("name"), reordered[0]!.Str("name"));
    }

    [Fact]
    public async Task Tasks_complete_and_convert_to_event()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        var task = await user.OkAsync(HttpMethod.Post, "/api/v1/tasks", new
        {
            title = "Купить подарок",
            notes = "Для мамы",
            dueAt = "2026-12-20T11:00:00Z",
            priority = "HIGH",
            timezoneId = "Europe/Berlin",
        });
        Assert.Equal("HIGH", task.Str("priority"));

        var done = await user.OkAsync(HttpMethod.Post, $"/api/v1/tasks/{task.IdOf()}/complete", version: task.Ver());
        Assert.NotNull(done["completedAt"]);
        Assert.Empty((await user.GetJsonAsync("/api/v1/tasks?status=open")).AsArray());
        var reopened = await user.OkAsync(HttpMethod.Post, $"/api/v1/tasks/{task.IdOf()}/complete", new { completed = false }, version: done.Ver());
        Assert.Null(reopened["completedAt"]);

        var e = await user.OkAsync(HttpMethod.Post, $"/api/v1/tasks/{task.IdOf()}/convert-to-event", new
        {
            calendarId = await user.DefaultCalendarIdAsync(),
            startAt = "2026-12-20T11:00:00Z",
            endAt = "2026-12-20T12:00:00Z",
            timezoneId = "Europe/Berlin",
        }, version: reopened.Ver());
        Assert.Equal("Купить подарок", e.Str("title"));
        Assert.Equal("Для мамы", e.Str("description"));
        Assert.Empty((await user.GetJsonAsync("/api/v1/tasks")).AsArray());
    }
}
