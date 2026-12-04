using System.Net;
using System.Text.Json.Nodes;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using WCalendar.Api.Importing;

namespace WCalendar.Api.Tests;

/// <summary>Google as seen by the import: one calendar with a series, its changed and cancelled instances and a single event.</summary>
public sealed class FakeGoogle : IGoogleCalendarApi
{
    public const string Code = "auth-code";
    public List<GoogleEvent> Events { get; } = [];
    public bool Expired { get; set; }
    public bool EventsDown { get; set; }

    public Uri AuthorizationUrl(string redirectUri, string state) =>
        new($"https://accounts.google.test/auth?redirect_uri={Uri.EscapeDataString(redirectUri)}&state={Uri.EscapeDataString(state)}");

    public Task<GoogleToken> ExchangeCodeAsync(string code, string redirectUri, CancellationToken ct) =>
        code == Code ? Task.FromResult(new GoogleToken("google-access", 3600)) : throw new GoogleApiException("bad code", 400);

    public Task<IReadOnlyList<GoogleCalendarEntry>> CalendarsAsync(string accessToken, CancellationToken ct) =>
        Expired
            ? throw new GoogleApiException("expired", 401)
            : Task.FromResult<IReadOnlyList<GoogleCalendarEntry>>([new GoogleCalendarEntry("primary@gmail.test", "Работа", true, "#039be5", "Europe/Berlin")]);

    public Task<GoogleEventsPage> EventsAsync(string accessToken, string calendarId, DateTime? rangeStart, DateTime? rangeEnd, string? pageToken, CancellationToken ct) =>
        EventsDown ? throw new GoogleApiException("unavailable", 503) : Task.FromResult(pageToken == null
            ? new GoogleEventsPage([.. Events.Take(2)], Events.Count > 2 ? "page-2" : null, "Europe/Berlin")
            : new GoogleEventsPage([.. Events.Skip(2)], null, "Europe/Berlin"));
}

public sealed class GoogleImportTests(DatabaseFixture database)
{
    private static readonly string[] Sources = ["primary@gmail.test"];

    private static GoogleTime At(string iso, string zone = "Europe/Berlin") => new(null, DateTimeOffset.Parse(iso, System.Globalization.CultureInfo.InvariantCulture), zone);

    [Fact]
    public async Task Connect_pick_calendars_and_import_once()
    {
        database.Require();
        var google = new FakeGoogle();
        google.Events.AddRange(
        [
            new GoogleEvent("series", "confirmed", "Планёрка", null, "Офис", null,
                At("2026-12-07T09:00:00+01:00"), At("2026-12-07T09:30:00+01:00"),
                ["RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4", "EXDATE;TZID=Europe/Berlin:20261221T090000"], null, null,
                new GoogleReminders(false, [new GoogleReminderOverride("popup", 10)])),
            new GoogleEvent("series_20261214T080000Z", "confirmed", "Планёрка (позже)", null, null, null,
                At("2026-12-14T11:00:00+01:00"), At("2026-12-14T11:30:00+01:00"), null, "series", At("2026-12-14T09:00:00+01:00"), null),
            new GoogleEvent("series_20261228T080000Z", "cancelled", null, null, null, null, null, null, null, "series", At("2026-12-28T09:00:00+01:00"), null),
            new GoogleEvent("holiday", "confirmed", "Отпуск", null, null, "private",
                new GoogleTime("2026-12-24", null, null), new GoogleTime("2026-12-27", null, null), null, null, null, null),
            new GoogleEvent("weird", "confirmed", "Странный повтор", null, null, null,
                At("2026-12-08T10:00:00+01:00"), At("2026-12-08T11:00:00+01:00"), ["RRULE:FREQ=MONTHLY;BYSETPOS=-1;BYDAY=MO"], null, null, null),
        ]);
        await using var factory = database.Factory!.WithWebHostBuilder(b =>
        {
            b.UseSetting("Google:ClientId", "client-id");
            b.UseSetting("Google:ClientSecret", "client-secret");
            b.ConfigureServices(s =>
            {
                s.RemoveAll<IGoogleCalendarApi>();
                s.AddSingleton<IGoogleCalendarApi>(google);
            });
        });
        using var user = await TestUserOn(factory);

        Assert.False((await user.GetJsonAsync("/api/v1/imports/google/status"))["connected"]!.GetValue<bool>());
        var (notConnected, error) = await user.SendAsync(HttpMethod.Get, "/api/v1/imports/google/calendars");
        Assert.Equal(HttpStatusCode.Conflict, notConnected);
        Assert.Equal("GOOGLE_NOT_CONNECTED", error.Code());

        var connect = await user.OkAsync(HttpMethod.Post, "/api/v1/imports/google/connect");
        var authUrl = new Uri(connect.Str("authUrl"));
        var query = System.Web.HttpUtility.ParseQueryString(authUrl.Query);
        Assert.Equal("https://calendar.test/api/v1/imports/google/callback", query["redirect_uri"]);

        // The browser comes back from Google (no app session).
        using var browser = factory.CreateClient(new WebApplicationFactoryClientOptions { AllowAutoRedirect = false });
        using (var bad = await browser.GetAsync(new Uri($"/api/v1/imports/google/callback?code=wrong&state={Uri.EscapeDataString(query["state"]!)}", UriKind.Relative)))
        {
            Assert.Contains("Не получилось", await bad.Content.ReadAsStringAsync(), StringComparison.Ordinal);
        }

        using (var ok = await browser.GetAsync(new Uri($"/api/v1/imports/google/callback?code={FakeGoogle.Code}&state={Uri.EscapeDataString(query["state"]!)}", UriKind.Relative)))
        {
            Assert.Equal(HttpStatusCode.OK, ok.StatusCode);
            Assert.Contains("подключён", await ok.Content.ReadAsStringAsync(), StringComparison.Ordinal);
        }

        using (var replay = await browser.GetAsync(new Uri($"/api/v1/imports/google/callback?code={FakeGoogle.Code}&state={Uri.EscapeDataString(query["state"]!)}", UriKind.Relative)))
        {
            Assert.Contains("устарела", await replay.Content.ReadAsStringAsync(), StringComparison.Ordinal);
        }

        Assert.True((await user.GetJsonAsync("/api/v1/imports/google/status"))["connected"]!.GetValue<bool>());
        var calendars = (await user.GetJsonAsync("/api/v1/imports/google/calendars")).AsArray();
        Assert.Equal("Работа", calendars.Single()!.Str("summary"));

        var target = await user.DefaultCalendarIdAsync();
        var job = await user.OkAsync(HttpMethod.Post, "/api/v1/imports/google/jobs",
            new { sourceCalendarIds = Sources, targetCalendarId = target });
        Assert.Equal("COMPLETED", job.Str("status"));
        var summary = job["summary"]!;
        Assert.Equal(4, summary["created"]!.GetValue<int>()); // series, override, holiday, weird (simplified)
        Assert.Single(summary["warnings"]!.AsArray());

        var events = (await user.GetJsonAsync($"/api/v1/events?from=2026-12-01T00:00:00Z&to=2027-01-15T00:00:00Z&calendarIds={target}"))["events"]!.AsArray();
        var titles = events.Select(e => e!.Str("title")).ToList();
        // Series: 7, 14 (moved to 11:00), 21 excluded by EXDATE, 28 cancelled.
        Assert.Equal(2, titles.Count(t => t.StartsWith("Планёрка", StringComparison.Ordinal)));
        Assert.Contains("Планёрка (позже)", titles);
        var holiday = events.Single(e => e!.Str("title") == "Отпуск")!;
        Assert.Equal("2026-12-24", holiday.Str("startDate"));
        Assert.Equal("PRIVATE", holiday.Str("visibility"));
        Assert.Single(titles, t => t == "Странный повтор");

        // Importing again changes nothing new.
        google.Events[3] = google.Events[3] with { Summary = "Отпуск в горах" };
        var second = await user.OkAsync(HttpMethod.Post, "/api/v1/imports/google/jobs",
            new { sourceCalendarIds = Sources, targetCalendarId = target });
        Assert.Equal(0, second["summary"]!["created"]!.GetValue<int>());
        events = (await user.GetJsonAsync($"/api/v1/events?from=2026-12-01T00:00:00Z&to=2027-01-15T00:00:00Z&calendarIds={target}"))["events"]!.AsArray();
        Assert.Contains(events, e => e!.Str("title") == "Отпуск в горах");
        Assert.DoesNotContain(events, e => e!.Str("title") == "Отпуск");

        // Google fails during the import: an error, not a "completed" job.
        google.EventsDown = true;
        var (down, downError) = await user.SendAsync(HttpMethod.Post, "/api/v1/imports/google/jobs",
            new { sourceCalendarIds = Sources, targetCalendarId = target });
        Assert.Equal(HttpStatusCode.BadGateway, down);
        Assert.Equal("GOOGLE_UNAVAILABLE", downError.Code());
        google.EventsDown = false;

        // Expired Google access asks to connect again.
        google.Expired = true;
        var (expired, expiredError) = await user.SendAsync(HttpMethod.Get, "/api/v1/imports/google/calendars");
        Assert.Equal(HttpStatusCode.Conflict, expired);
        Assert.Equal("GOOGLE_NOT_CONNECTED", expiredError.Code());
    }

    [Fact]
    public async Task Import_is_off_without_google_credentials()
    {
        using var user = await TestUser.RegisterAsync(database.Require());
        Assert.False((await user.GetJsonAsync("/api/v1/imports/google/status"))["configured"]!.GetValue<bool>());
        var (status, error) = await user.SendAsync(HttpMethod.Post, "/api/v1/imports/google/connect");
        Assert.Equal(HttpStatusCode.NotImplemented, status);
        Assert.Equal("GOOGLE_NOT_CONFIGURED", error.Code());
    }

    private static Task<TestUser> TestUserOn(WebApplicationFactory<Program> factory) => TestUser.RegisterAsync(factory);
}
