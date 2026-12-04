using System.Globalization;
using System.Security.Claims;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using WCalendar.Api.Auth;
using WCalendar.Api.Common;
using WCalendar.Api.Events;
using WCalendar.Infrastructure.Persistence;
using WCalendar.Infrastructure.Security;

namespace WCalendar.Api.Importing;

public sealed record GoogleStatusDto(bool Configured, bool Connected);

public sealed record GoogleConnectDto(Uri AuthUrl);

public sealed record ImportSummary(int Created, int Updated, int Deleted, int Skipped, IReadOnlyList<string> Warnings);

public sealed record ImportJobDto(
    Guid Id,
    string Provider,
    string Status,
    Guid TargetCalendarId,
    string? SourceCalendarName,
    DateTime StartedAt,
    DateTime? CompletedAt,
    ImportSummary? Summary);

/// <summary>
/// One-time import from Google Calendar (docs/PRODUCT_SPEC.md §5.9): the user authorizes read
/// access in the browser, picks calendars, and their events are copied into a WCalendar calendar.
/// There is no ongoing sync. A repeated import updates the events it created before
/// (<see cref="ImportedEventSource"/>) instead of duplicating them.
/// </summary>
public sealed class GoogleImportService(
    WCalendarDbContext db,
    Access access,
    IGoogleCalendarApi google,
    IOptions<GoogleOptions> options,
    IOptions<AppOptions> app,
    TimeProvider time)
{
    public const string CallbackPath = "/api/v1/imports/google/callback";
    public const int MaxEventsPerJob = 20_000;
    private static readonly TimeSpan StateLifetime = TimeSpan.FromMinutes(15);
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);

    private DateTime Now => time.GetUtcNow().UtcDateTime;

    private string RedirectUri => app.Value.PublicBaseUrl.TrimEnd('/') + CallbackPath;

    public async Task<GoogleStatusDto> StatusAsync(Guid userId, CancellationToken ct) =>
        new(options.Value.IsConfigured, await TokenAsync(userId, ct).ConfigureAwait(false) != null);

    public async Task<GoogleConnectDto> ConnectAsync(Guid userId, CancellationToken ct)
    {
        RequireConfigured();
        var state = OpaqueToken.Create();
        db.GoogleConnections.Add(new GoogleConnection
        {
            Id = Guid.CreateVersion7(),
            UserId = userId,
            StateHash = OpaqueToken.HashOf(state),
            CreatedAt = Now,
        });
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return new GoogleConnectDto(google.AuthorizationUrl(RedirectUri, state));
    }

    /// <summary>Browser redirect from Google; returns a short page asking to go back to the app.</summary>
    public async Task<IResult> CallbackAsync(string? code, string? state, string? error, CancellationToken ct)
    {
        if (error != null || string.IsNullOrEmpty(code) || string.IsNullOrEmpty(state))
        {
            return Page("Доступ не предоставлен", "Google не дал доступ к календарю. Вернитесь в WCalendar и попробуйте ещё раз.");
        }

        var hash = OpaqueToken.HashOf(state);
        var connection = await db.GoogleConnections.FirstOrDefaultAsync(c => c.StateHash == hash, ct).ConfigureAwait(false);
        if (connection == null || connection.AccessToken != null || connection.CreatedAt + StateLifetime < Now)
        {
            return Page("Ссылка устарела", "Вернитесь в WCalendar и начните импорт заново.");
        }

        GoogleToken token;
        try
        {
            token = await google.ExchangeCodeAsync(code, RedirectUri, ct).ConfigureAwait(false);
        }
        catch (Exception e) when (e is GoogleApiException or HttpRequestException)
        {
            return Page("Не получилось", "Google не подтвердил вход. Вернитесь в WCalendar и попробуйте ещё раз.");
        }

        connection.AccessToken = token.AccessToken;
        connection.AccessTokenExpiresAt = Now.AddSeconds(Math.Max(60, token.ExpiresIn - 60));
        // Earlier authorizations of this user are no longer needed.
        await db.GoogleConnections.Where(c => c.UserId == connection.UserId && c.Id != connection.Id)
            .ExecuteDeleteAsync(ct).ConfigureAwait(false);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return Page("Google Календарь подключён", "Вернитесь в WCalendar и выберите календари для импорта. Эту вкладку можно закрыть.");
    }

    public async Task<IReadOnlyList<GoogleCalendarEntry>> CalendarsAsync(Guid userId, CancellationToken ct)
    {
        var token = await RequireTokenAsync(userId, ct).ConfigureAwait(false);
        return await Call(() => google.CalendarsAsync(token, ct)).ConfigureAwait(false);
    }

    public async Task<ImportJobDto> GetJobAsync(Guid userId, Guid jobId, CancellationToken ct)
    {
        var job = await db.ImportJobs.AsNoTracking().FirstOrDefaultAsync(j => j.Id == jobId && j.UserId == userId, ct).ConfigureAwait(false)
            ?? throw ApiException.NotFound();
        return Dto(job);
    }

    /// <summary>Imports the chosen Google calendars into <c>targetCalendarId</c> (editor or owner).</summary>
    public async Task<ImportJobDto> ImportAsync(Guid userId, JsonElement json, CancellationToken ct)
    {
        var body = new Patch(json);
        var target = body.GetGuid("targetCalendarId") ?? throw ApiException.Invalid("targetCalendarId", "Required.");
        await access.RequireWritableAsync(userId, target, ct).ConfigureAwait(false);
        var sources = json.TryGetProperty("sourceCalendarIds", out var s) && s.ValueKind == JsonValueKind.Array
            ? s.EnumerateArray().Select(x => x.GetString()).OfType<string>().Distinct(StringComparer.Ordinal).ToList()
            : [];
        if (sources.Count is 0 or > 50)
        {
            throw ApiException.Invalid("sourceCalendarIds", "Choose 1 to 50 calendars.");
        }

        var from = Instant(body, "rangeStart");
        var to = Instant(body, "rangeEnd");
        if (from != null && to != null && to <= from)
        {
            throw ApiException.Invalid("rangeEnd", "Must be after rangeStart.");
        }

        var token = await RequireTokenAsync(userId, ct).ConfigureAwait(false);
        var calendars = await Call(() => google.CalendarsAsync(token, ct)).ConfigureAwait(false);
        var names = calendars.ToDictionary(c => c.Id, StringComparer.Ordinal);

        var job = new ImportJob
        {
            Id = Guid.CreateVersion7(),
            UserId = userId,
            Provider = ImportProviders.Google,
            Status = ImportStatuses.Running,
            TargetCalendarId = target,
            SourceCalendarName = string.Join(", ", sources.Select(id => names.TryGetValue(id, out var c) ? c.Summary : id)).Truncate(300),
            StartedAt = Now,
        };
        db.ImportJobs.Add(job);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);

        var run = new ImportRun(db, job, userId, Now);
        try
        {
            foreach (var source in sources)
            {
                var zone = names.TryGetValue(source, out var entry) ? entry.TimeZone : null;
                var events = new List<GoogleEvent>();
                string? page = null;
                do
                {
                    var result = await Call(() => google.EventsAsync(token, source, from, to, page, ct)).ConfigureAwait(false);
                    events.AddRange(result.Items ?? []);
                    zone ??= result.TimeZone;
                    page = result.NextPageToken;
                    if (events.Count > MaxEventsPerJob)
                    {
                        throw new ApiException(StatusCodes.Status422UnprocessableEntity, "IMPORT_TOO_LARGE",
                            $"A calendar has more than {MaxEventsPerJob} events. Choose a shorter period.");
                    }
                }
                while (page != null);

                await run.ApplyAsync(source, ValidZone(zone), events, ct).ConfigureAwait(false);
                await db.SaveChangesAsync(ct).ConfigureAwait(false);
            }

            job.Status = ImportStatuses.Completed;
        }
        catch (Exception e) when (e is not OperationCanceledException)
        {
            db.ChangeTracker.Clear();
            db.Attach(job);
            job.Status = ImportStatuses.Failed;
            run.Warn(e is ApiException api ? api.Message : "The import stopped with an error.");

            // The client gets the error code (GOOGLE_NOT_CONNECTED, IMPORT_TOO_LARGE, ...),
            // not a 200 with a FAILED job it could mistake for success.
            throw;
        }
        finally
        {
            job.CompletedAt = Now;
            job.SummaryJson = JsonSerializer.Serialize(run.Summary(), Json);
            await db.SaveChangesAsync(CancellationToken.None).ConfigureAwait(false);
        }

        return Dto(job);
    }

    private static ImportJobDto Dto(ImportJob j) => new(
        j.Id, j.Provider, j.Status, j.TargetCalendarId, j.SourceCalendarName, j.StartedAt, j.CompletedAt,
        j.SummaryJson == null ? null : JsonSerializer.Deserialize<ImportSummary>(j.SummaryJson, Json));

    private async Task<string?> TokenAsync(Guid userId, CancellationToken ct)
    {
        var now = Now;
        return await db.GoogleConnections
            .Where(c => c.UserId == userId && c.AccessToken != null && c.AccessTokenExpiresAt > now)
            .OrderByDescending(c => c.CreatedAt)
            .Select(c => c.AccessToken)
            .FirstOrDefaultAsync(ct).ConfigureAwait(false);
    }

    private async Task<string> RequireTokenAsync(Guid userId, CancellationToken ct)
    {
        RequireConfigured();
        return await TokenAsync(userId, ct).ConfigureAwait(false)
            ?? throw new ApiException(StatusCodes.Status409Conflict, "GOOGLE_NOT_CONNECTED",
                "Connect your Google account first (the authorization lasts one hour).");
    }

    private void RequireConfigured()
    {
        if (!options.Value.IsConfigured)
        {
            throw new ApiException(StatusCodes.Status501NotImplemented, "GOOGLE_NOT_CONFIGURED",
                "Google import is not set up on this server.");
        }
    }

    private static async Task<T> Call<T>(Func<Task<T>> action)
    {
        try
        {
            return await action().ConfigureAwait(false);
        }
        catch (GoogleApiException e) when (e.Status is 401 or 403)
        {
            throw new ApiException(StatusCodes.Status409Conflict, "GOOGLE_NOT_CONNECTED",
                "Google access expired. Connect your Google account again.");
        }
        catch (Exception e) when (e is GoogleApiException or HttpRequestException)
        {
            throw new ApiException(StatusCodes.Status502BadGateway, "GOOGLE_UNAVAILABLE",
                "Google Calendar did not answer. Try again later.");
        }
    }

    private static DateTime? Instant(Patch body, string field)
    {
        var text = body.Text(field, 40);
        if (text == null)
        {
            return null;
        }

        return DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var value)
            ? value.UtcDateTime
            : throw ApiException.Invalid(field, "Use an ISO 8601 instant.");
    }

    internal static string ValidZone(string? zone) => zone != null && TimeZones.IsValid(zone) ? zone : "UTC";

    private static IResult Page(string title, string text) => Results.Content(
        $$"""
        <!doctype html>
        <html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>{{title}} — WCalendar</title>
        <style>body{font-family:system-ui,sans-serif;max-width:32rem;margin:15vh auto;padding:0 1rem;line-height:1.5}</style>
        </head><body><h1>{{System.Net.WebUtility.HtmlEncode(title)}}</h1><p>{{System.Net.WebUtility.HtmlEncode(text)}}</p></body></html>
        """, "text/html; charset=utf-8");
}

/// <summary>Maps the events of one import job onto WCalendar rows.</summary>
internal sealed class ImportRun(WCalendarDbContext db, ImportJob job, Guid userId, DateTime now)
{
    private int created;
    private int updated;
    private int deleted;
    private int skipped;
    private readonly List<string> warnings = [];

    public ImportSummary Summary() => new(created, updated, deleted, skipped, [.. warnings.Take(20)]);

    public void Warn(string message)
    {
        if (warnings.Count < 100)
        {
            warnings.Add(message);
        }
    }

    public async Task ApplyAsync(string sourceId, string calendarZone, IReadOnlyList<GoogleEvent> events, CancellationToken ct)
    {
        var known = await db.ImportedEventSources
            .Where(s => s.Provider == ImportProviders.Google && s.ProviderCalendarId == sourceId && s.TargetCalendarId == job.TargetCalendarId)
            .ToDictionaryAsync(s => s.ProviderEventId, StringComparer.Ordinal, ct).ConfigureAwait(false);
        var eventIds = known.Values.Select(s => s.EventId).ToList();
        var rows = await db.Events.Include(e => e.Reminders).Where(e => eventIds.Contains(e.Id))
            .ToDictionaryAsync(e => e.Id, ct).ConfigureAwait(false);

        CalendarEvent? Existing(string providerId) =>
            known.TryGetValue(providerId, out var s) && rows.TryGetValue(s.EventId, out var e) && e.DeletedAt == null ? e : null;

        // Series and single events first, then the changed or cancelled instances of series.
        foreach (var g in events.Where(e => e.RecurringEventId == null))
        {
            var existing = Existing(g.Id);
            if (g.Status == "cancelled")
            {
                if (existing != null)
                {
                    Versions.Tombstone(existing, now);
                    deleted++;
                }

                continue;
            }

            var row = existing ?? NewEvent();
            if (!Fill(row, g, calendarZone))
            {
                skipped++;
                continue;
            }

            if (g.Recurrence is { Count: > 0 } lines)
            {
                ApplyRecurrence(row, lines);
            }
            else
            {
                row.RecurrenceRule = null;
            }

            Save(row, existing, sourceId, g.Id, known, rows);
        }

        foreach (var g in events.Where(e => e.RecurringEventId != null))
        {
            var master = Existing(g.RecurringEventId!);
            var key = g.OriginalStartTime is { } original ? InstanceKey(original) : null;
            var existing = Existing(g.Id);
            if (master?.RecurrenceRule == null || key == null)
            {
                // The series is outside the chosen period or could not be imported as a series.
                if (g.Status != "cancelled" && master == null)
                {
                    var single = existing ?? NewEvent();
                    if (Fill(single, g, calendarZone))
                    {
                        Save(single, existing, sourceId, g.Id, known, rows);
                        continue;
                    }
                }

                skipped++;
                continue;
            }

            if (g.Status == "cancelled")
            {
                if (existing != null)
                {
                    Versions.Tombstone(existing, now);
                }

                Exclude(master.Id, key);
                continue;
            }

            if (existing == null && await db.Events.AnyAsync(e => e.SeriesEventId == master.Id && e.OriginalInstanceKey == key && e.DeletedAt == null, ct).ConfigureAwait(false))
            {
                skipped++;
                continue;
            }

            var row = existing ?? NewEvent();
            if (!Fill(row, g, calendarZone))
            {
                skipped++;
                continue;
            }

            row.RecurrenceRule = null;
            row.SeriesEventId = master.Id;
            row.OriginalInstanceKey = key;
            Save(row, existing, sourceId, g.Id, known, rows);
        }
    }

    private CalendarEvent NewEvent() => new()
    {
        Id = Guid.CreateVersion7(),
        CalendarId = job.TargetCalendarId,
        CreatedByUserId = userId,
        UpdatedByUserId = userId,
        CreatedAt = now,
        UpdatedAt = now,
        Version = 1,
    };

    private void Save(CalendarEvent row, CalendarEvent? existing, string sourceId, string providerId,
        Dictionary<string, ImportedEventSource> known, Dictionary<Guid, CalendarEvent> rows)
    {
        if (existing != null)
        {
            row.UpdatedByUserId = userId;
            Versions.Touch(row, now);
            updated++;
            return;
        }

        db.Events.Add(row);
        rows[row.Id] = row;
        if (known.TryGetValue(providerId, out var source))
        {
            source.EventId = row.Id;
            source.ImportJobId = job.Id;
        }
        else
        {
            source = new ImportedEventSource
            {
                Id = Guid.CreateVersion7(),
                EventId = row.Id,
                Provider = ImportProviders.Google,
                ProviderCalendarId = sourceId,
                ProviderEventId = providerId,
                TargetCalendarId = job.TargetCalendarId,
                ImportJobId = job.Id,
            };
            db.ImportedEventSources.Add(source);
            known[providerId] = source;
        }

        created++;
    }

    /// <summary>Copies title, timing and the rest; false when the event has no usable timing.</summary>
    private bool Fill(CalendarEvent row, GoogleEvent g, string calendarZone)
    {
        row.Title = Clip(string.IsNullOrWhiteSpace(g.Summary) ? "(без названия)" : g.Summary.Trim(), 300) ?? "";
        row.Description = Clip(g.Description, 10_000);
        row.Location = Clip(g.Location, 500);
        row.Status = g.Status == "tentative" ? EventStatuses.Tentative : EventStatuses.Confirmed;
        row.Visibility = g.Visibility is "private" or "confidential" ? EventVisibilities.Private : EventVisibilities.Default;
        if (g.Start?.Date is { } startText && DateOnly.TryParseExact(startText, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var startDate))
        {
            var endDate = g.End?.Date is { } endText && DateOnly.TryParseExact(endText, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var e) && e > startDate
                ? e
                : startDate.AddDays(1);
            row.IsAllDay = true;
            row.StartDate = startDate;
            row.EndDateExclusive = endDate;
            row.StartAtUtc = null;
            row.EndAtUtc = null;
            row.TimezoneId = GoogleImportService.ValidZone(g.Start.TimeZone ?? calendarZone);
        }
        else if (g.Start?.DateTime is { } start)
        {
            var end = g.End?.DateTime is { } e && e >= start ? e : start;
            row.IsAllDay = false;
            row.StartAtUtc = start.UtcDateTime;
            row.EndAtUtc = end.UtcDateTime;
            row.StartDate = null;
            row.EndDateExclusive = null;
            row.TimezoneId = GoogleImportService.ValidZone(g.Start.TimeZone ?? calendarZone);
        }
        else
        {
            return false;
        }

        // Replaced reminders are removed explicitly; new ones are added as new rows.
        db.Reminders.RemoveRange(row.Reminders);
        row.Reminders.Clear();
        if (g.Reminders is { UseDefault: false, Overrides: { } overrides })
        {
            foreach (var r in overrides.Where(r => r.Minutes >= 0).Take(5))
            {
                db.Reminders.Add(new Reminder
                {
                    Id = Guid.CreateVersion7(),
                    EventId = row.Id,
                    MinutesBefore = r.Minutes,
                    Channel = ReminderChannels.PushLocal,
                    IsEnabled = true,
                });
            }
        }

        return true;
    }

    private void ApplyRecurrence(CalendarEvent row, IReadOnlyList<string> lines)
    {
        var rule = lines.FirstOrDefault(l => l.StartsWith("RRULE:", StringComparison.OrdinalIgnoreCase));
        try
        {
            row.RecurrenceRule = rule == null ? null : RecurrenceRule.Parse(rule).ToString();
        }
        catch (Exception e) when (e is ApiException or FormatException)
        {
            row.RecurrenceRule = null;
            Warn($"«{row.Title}»: повторение не поддерживается, импортировано только первое событие.");
            return;
        }

        foreach (var line in lines.Where(l => l.StartsWith("EXDATE", StringComparison.OrdinalIgnoreCase)))
        {
            foreach (var key in ExdateKeys(line, row.IsAllDay))
            {
                Exclude(row.Id, key);
            }
        }
    }

    private void Exclude(Guid seriesId, string key)
    {
        var live = db.EventExclusions.Local.Any(x => x.SeriesEventId == seriesId && x.OriginalInstanceKey == key && x.DeletedAt == null)
            || db.EventExclusions.Any(x => x.SeriesEventId == seriesId && x.OriginalInstanceKey == key && x.DeletedAt == null);
        if (live)
        {
            return;
        }

        db.EventExclusions.Add(new EventExclusion
        {
            Id = Guid.CreateVersion7(),
            SeriesEventId = seriesId,
            OriginalInstanceKey = key,
            CreatedAt = now,
            UpdatedAt = now,
            Version = 1,
        });
    }

    private static string? InstanceKey(GoogleTime t) =>
        t.Date is { } d && DateOnly.TryParseExact(d, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var date)
            ? Instances.KeyOf(date)
            : t.DateTime is { } dt ? Instances.KeyOf(dt.UtcDateTime) : null;

    /// <summary>
    /// <c>EXDATE;VALUE=DATE:20261214</c>, <c>EXDATE:20261214T170000Z</c> or
    /// <c>EXDATE;TZID=Europe/Berlin:20261214T180000,20261221T180000</c>.
    /// </summary>
    internal static IEnumerable<string> ExdateKeys(string line, bool allDay)
    {
        var colon = line.IndexOf(':', StringComparison.Ordinal);
        if (colon < 0)
        {
            yield break;
        }

        var parameters = line[..colon];
        var tzid = parameters.Split(';').Select(p => p.Split('=', 2)).FirstOrDefault(p => p.Length == 2
            && p[0].Equals("TZID", StringComparison.OrdinalIgnoreCase))?[1];
        foreach (var value in line[(colon + 1)..].Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            if (value.Length == 8 && DateOnly.TryParseExact(value, "yyyyMMdd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var date))
            {
                yield return Instances.KeyOf(date);
            }
            else if (DateTime.TryParseExact(value.TrimEnd('Z'), "yyyyMMdd'T'HHmmss", CultureInfo.InvariantCulture, DateTimeStyles.None, out var wall))
            {
                if (allDay)
                {
                    yield return Instances.KeyOf(DateOnly.FromDateTime(wall));
                }
                else if (value.EndsWith('Z'))
                {
                    yield return Instances.KeyOf(DateTime.SpecifyKind(wall, DateTimeKind.Utc));
                }
                else if (tzid != null && TimeZones.IsValid(tzid))
                {
                    yield return Instances.KeyOf(TimeZones.ToInstant(wall, TimeZones.Find(tzid)));
                }
            }
        }
    }

    private static string? Clip(string? text, int max) =>
        string.IsNullOrEmpty(text) ? null : text.Length <= max ? text : text[..max];
}

internal static class StringExtensions
{
    public static string Truncate(this string text, int max) => text.Length <= max ? text : text[..max];
}

public static class ImportEndpoints
{
    public static void MapImports(this RouteGroupBuilder api, RouteGroupBuilder signedIn)
    {
        ArgumentNullException.ThrowIfNull(api);
        ArgumentNullException.ThrowIfNull(signedIn);

        // Google redirects the browser here; the user is identified by the OAuth state.
        api.MapGet("/imports/google/callback", (string? code, string? state, string? error, GoogleImportService svc, CancellationToken ct) =>
            svc.CallbackAsync(code, state, error, ct)).WithTags("Imports").RequireRateLimiting(AuthEndpoints.RateLimitPolicy);

        var group = signedIn.MapGroup("/imports").WithTags("Imports");

        group.MapGet("/google/status", async (ClaimsPrincipal user, GoogleImportService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.StatusAsync(user.UserId(), ct).ConfigureAwait(false)));

        group.MapPost("/google/connect", async (ClaimsPrincipal user, GoogleImportService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.ConnectAsync(user.UserId(), ct).ConfigureAwait(false)));

        group.MapGet("/google/calendars", async (ClaimsPrincipal user, GoogleImportService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.CalendarsAsync(user.UserId(), ct).ConfigureAwait(false)));

        group.MapPost("/google/jobs", async (JsonElement body, ClaimsPrincipal user, GoogleImportService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.ImportAsync(user.UserId(), body, ct).ConfigureAwait(false)));

        group.MapGet("/{jobId:guid}", async (Guid jobId, ClaimsPrincipal user, GoogleImportService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.GetJobAsync(user.UserId(), jobId, ct).ConfigureAwait(false)));
    }
}
