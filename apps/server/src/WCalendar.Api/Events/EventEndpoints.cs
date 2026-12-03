using System.Globalization;
using System.Security.Claims;
using System.Text.Json;
using WCalendar.Api.Common;

namespace WCalendar.Api.Events;

public static class EventEndpoints
{
    public static void MapEvents(this RouteGroupBuilder api)
    {
        ArgumentNullException.ThrowIfNull(api);
        var group = api.MapGroup("/events").WithTags("Events");

        group.MapGet("", async (string? calendarIds, string? from, string? to, ClaimsPrincipal user, EventService svc, CancellationToken ct) =>
        {
            var ids = new List<Guid>();
            foreach (var part in (calendarIds ?? "").Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
            {
                ids.Add(Guid.TryParse(part, out var id) ? id : throw ApiException.Invalid("calendarIds", "Comma-separated UUIDs."));
            }

            return TypedResults.Ok(await svc.RangeAsync(user.UserId(), ids, Instant(from, "from"), Instant(to, "to"), ct).ConfigureAwait(false));
        });

        group.MapGet("/{id:guid}", async (Guid id, ClaimsPrincipal user, EventService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.GetAsync(user.UserId(), id, ct).ConfigureAwait(false)));

        group.MapPost("", (JsonElement body, HttpContext http, ClaimsPrincipal user, EventService svc, Idempotency idem) =>
            idem.RunAsync(http, user.UserId(), "event", "create",
                () => svc.CreateAsync(user.UserId(), new Patch(body), http.RequestAborted)));

        group.MapPost("/{id:guid}/duplicate", (Guid id, HttpContext http, ClaimsPrincipal user, EventService svc, Idempotency idem) =>
            idem.RunAsync(http, user.UserId(), "event", "duplicate",
                () => svc.DuplicateAsync(user.UserId(), id, http.RequestAborted)));

        group.MapPatch("/{id:guid}", (Guid id, string? scope, string? instanceKey, JsonElement body, HttpContext http, ClaimsPrincipal user, EventService svc, Idempotency idem) =>
        {
            var version = Versions.Required(http);
            var parsed = Scope(scope);
            return idem.RunAsync(http, user.UserId(), "event", "update:" + (parsed?.ToString() ?? "row"),
                () => svc.UpdateAsync(user.UserId(), id, version, parsed, instanceKey, new Patch(body), http.RequestAborted));
        });

        group.MapDelete("/{id:guid}", (Guid id, string? scope, string? instanceKey, HttpContext http, ClaimsPrincipal user, EventService svc, Idempotency idem) =>
        {
            var version = Versions.Required(http);
            var parsed = Scope(scope);
            return idem.RunAsync(http, user.UserId(), "event", "delete:" + (parsed?.ToString() ?? "row"),
                () => svc.DeleteAsync(user.UserId(), id, version, parsed, instanceKey, http.RequestAborted));
        });
    }

    private static EditScope? Scope(string? value) => value?.ToLowerInvariant() switch
    {
        null or "" => null,
        "series" => EditScope.Series,
        "instance" => EditScope.Instance,
        "following" => EditScope.Following,
        _ => throw ApiException.Invalid("scope", "One of: series, instance, following."),
    };

    private static DateTime Instant(string? value, string name) =>
        DateTimeOffset.TryParse(value, CultureInfo.InvariantCulture, DateTimeStyles.None, out var dto)
            ? dto.UtcDateTime
            : throw ApiException.Invalid(name, "Required: an ISO 8601 instant, e.g. 2026-12-01T00:00:00Z.");
}
