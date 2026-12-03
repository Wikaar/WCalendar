using System.Net.Http.Headers;
using System.Text.Json;
using System.Text.Json.Serialization;
using Microsoft.Extensions.Options;

namespace WCalendar.Api.Importing;

public sealed class GoogleOptions
{
    public const string Section = "Google";

    /// <summary>OAuth client of a Google Cloud project (type "Web application"). Empty: import is off.</summary>
    public string? ClientId { get; set; }
    public string? ClientSecret { get; set; }

    public bool IsConfigured => !string.IsNullOrWhiteSpace(ClientId) && !string.IsNullOrWhiteSpace(ClientSecret);
}

public sealed record GoogleToken(string AccessToken, int ExpiresIn);

public sealed record GoogleCalendarEntry(string Id, string Summary, bool Primary, string? BackgroundColor, string? TimeZone);

/// <summary>Start or end of a Google event: <c>Date</c> for all-day, otherwise <c>DateTime</c>.</summary>
public sealed record GoogleTime(
    [property: JsonPropertyName("date")] string? Date,
    [property: JsonPropertyName("dateTime")] DateTimeOffset? DateTime,
    [property: JsonPropertyName("timeZone")] string? TimeZone);

public sealed record GoogleReminderOverride(
    [property: JsonPropertyName("method")] string? Method,
    [property: JsonPropertyName("minutes")] int Minutes);

public sealed record GoogleReminders(
    [property: JsonPropertyName("useDefault")] bool UseDefault,
    [property: JsonPropertyName("overrides")] IReadOnlyList<GoogleReminderOverride>? Overrides);

public sealed record GoogleEvent(
    [property: JsonPropertyName("id")] string Id,
    [property: JsonPropertyName("status")] string? Status,
    [property: JsonPropertyName("summary")] string? Summary,
    [property: JsonPropertyName("description")] string? Description,
    [property: JsonPropertyName("location")] string? Location,
    [property: JsonPropertyName("visibility")] string? Visibility,
    [property: JsonPropertyName("start")] GoogleTime? Start,
    [property: JsonPropertyName("end")] GoogleTime? End,
    [property: JsonPropertyName("recurrence")] IReadOnlyList<string>? Recurrence,
    [property: JsonPropertyName("recurringEventId")] string? RecurringEventId,
    [property: JsonPropertyName("originalStartTime")] GoogleTime? OriginalStartTime,
    [property: JsonPropertyName("reminders")] GoogleReminders? Reminders);

public sealed record GoogleEventsPage(
    [property: JsonPropertyName("items")] IReadOnlyList<GoogleEvent>? Items,
    [property: JsonPropertyName("nextPageToken")] string? NextPageToken,
    [property: JsonPropertyName("timeZone")] string? TimeZone);

/// <summary>Thrown when Google refuses a request (expired authorization, no access, quota).</summary>
public sealed class GoogleApiException(string message, int status) : Exception(message)
{
    public int Status { get; } = status;
}

/// <summary>The Google endpoints used by the one-time import (replaced in tests).</summary>
public interface IGoogleCalendarApi
{
    Uri AuthorizationUrl(string redirectUri, string state);

    Task<GoogleToken> ExchangeCodeAsync(string code, string redirectUri, CancellationToken ct);

    Task<IReadOnlyList<GoogleCalendarEntry>> CalendarsAsync(string accessToken, CancellationToken ct);

    Task<GoogleEventsPage> EventsAsync(string accessToken, string calendarId, DateTime? rangeStart, DateTime? rangeEnd, string? pageToken, CancellationToken ct);
}

/// <summary>Google OAuth 2.0 (web server flow) and Calendar API v3, read-only scope.</summary>
public sealed class GoogleCalendarApi(HttpClient http, IOptions<GoogleOptions> options) : IGoogleCalendarApi
{
    public const string Scope = "https://www.googleapis.com/auth/calendar.readonly";
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);

    public Uri AuthorizationUrl(string redirectUri, string state)
    {
        var query = string.Join('&', new Dictionary<string, string>
        {
            ["client_id"] = options.Value.ClientId ?? "",
            ["redirect_uri"] = redirectUri,
            ["response_type"] = "code",
            ["scope"] = Scope,
            ["access_type"] = "online",
            ["include_granted_scopes"] = "false",
            ["prompt"] = "select_account",
            ["state"] = state,
        }.Select(p => $"{p.Key}={Uri.EscapeDataString(p.Value)}"));
        return new Uri("https://accounts.google.com/o/oauth2/v2/auth?" + query);
    }

    public async Task<GoogleToken> ExchangeCodeAsync(string code, string redirectUri, CancellationToken ct)
    {
        using var content = new FormUrlEncodedContent(new Dictionary<string, string>
        {
            ["code"] = code,
            ["client_id"] = options.Value.ClientId ?? "",
            ["client_secret"] = options.Value.ClientSecret ?? "",
            ["redirect_uri"] = redirectUri,
            ["grant_type"] = "authorization_code",
        });
        using var response = await http.PostAsync(new Uri("https://oauth2.googleapis.com/token"), content, ct).ConfigureAwait(false);
        var body = await ReadAsync(response, ct).ConfigureAwait(false);
        return new GoogleToken(body.GetProperty("access_token").GetString()!, body.TryGetProperty("expires_in", out var e) ? e.GetInt32() : 3600);
    }

    public async Task<IReadOnlyList<GoogleCalendarEntry>> CalendarsAsync(string accessToken, CancellationToken ct)
    {
        var result = new List<GoogleCalendarEntry>();
        string? page = null;
        do
        {
            var url = "https://www.googleapis.com/calendar/v3/users/me/calendarList?maxResults=250"
                + (page == null ? "" : "&pageToken=" + Uri.EscapeDataString(page));
            var body = await GetAsync(accessToken, url, ct).ConfigureAwait(false);
            if (body.TryGetProperty("items", out var items))
            {
                foreach (var item in items.EnumerateArray())
                {
                    result.Add(new GoogleCalendarEntry(
                        item.GetProperty("id").GetString()!,
                        item.TryGetProperty("summaryOverride", out var o) ? o.GetString()! : item.TryGetProperty("summary", out var s) ? s.GetString() ?? "" : "",
                        item.TryGetProperty("primary", out var p) && p.GetBoolean(),
                        item.TryGetProperty("backgroundColor", out var c) ? c.GetString() : null,
                        item.TryGetProperty("timeZone", out var z) ? z.GetString() : null));
                }
            }

            page = body.TryGetProperty("nextPageToken", out var next) ? next.GetString() : null;
        }
        while (page != null);
        return result;
    }

    public async Task<GoogleEventsPage> EventsAsync(string accessToken, string calendarId, DateTime? rangeStart, DateTime? rangeEnd, string? pageToken, CancellationToken ct)
    {
        var url = $"https://www.googleapis.com/calendar/v3/calendars/{Uri.EscapeDataString(calendarId)}/events"
            + "?singleEvents=false&showDeleted=true&maxResults=2500"
            + (rangeStart == null ? "" : "&timeMin=" + Uri.EscapeDataString(rangeStart.Value.ToString("O")))
            + (rangeEnd == null ? "" : "&timeMax=" + Uri.EscapeDataString(rangeEnd.Value.ToString("O")))
            + (pageToken == null ? "" : "&pageToken=" + Uri.EscapeDataString(pageToken));
        var body = await GetAsync(accessToken, url, ct).ConfigureAwait(false);
        return body.Deserialize<GoogleEventsPage>(Json)!;
    }

    private async Task<JsonElement> GetAsync(string accessToken, string url, CancellationToken ct)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, new Uri(url));
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", accessToken);
        using var response = await http.SendAsync(request, ct).ConfigureAwait(false);
        return await ReadAsync(response, ct).ConfigureAwait(false);
    }

    private static async Task<JsonElement> ReadAsync(HttpResponseMessage response, CancellationToken ct)
    {
        var text = await response.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
        if (!response.IsSuccessStatusCode)
        {
            throw new GoogleApiException($"Google answered {(int)response.StatusCode}.", (int)response.StatusCode);
        }

        using var doc = JsonDocument.Parse(text);
        return doc.RootElement.Clone();
    }
}
