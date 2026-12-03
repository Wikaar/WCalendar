using System.Security.Claims;
using System.Text.Json;
using WCalendar.Api.Common;

namespace WCalendar.Api.Sync;

public static class SyncEndpoints
{
    public static void MapSync(this RouteGroupBuilder api)
    {
        ArgumentNullException.ThrowIfNull(api);
        var group = api.MapGroup("/sync").WithTags("Sync");

        group.MapGet("/changes", async (long? afterCursor, int? limit, ClaimsPrincipal user, SyncFeedService feed, CancellationToken ct) =>
            TypedResults.Ok(await feed.ChangesAsync(user.UserId(), afterCursor ?? 0, limit ?? SyncFeedService.MaxChanges, ct).ConfigureAwait(false)));

        group.MapGet("/snapshot", async (string? pageToken, int? limit, ClaimsPrincipal user, SyncFeedService feed, CancellationToken ct) =>
            TypedResults.Ok(await feed.SnapshotAsync(user.UserId(), null, pageToken, limit ?? SyncFeedService.SnapshotPage, ct).ConfigureAwait(false)));

        group.MapGet("/calendars/{id:guid}/snapshot", async (Guid id, string? pageToken, int? limit, ClaimsPrincipal user, SyncFeedService feed, CancellationToken ct) =>
            TypedResults.Ok(await feed.SnapshotAsync(user.UserId(), id, pageToken, limit ?? SyncFeedService.SnapshotPage, ct).ConfigureAwait(false)));

        group.MapPost("/mutations", async (JsonElement body, ClaimsPrincipal user, SyncMutationService sync, CancellationToken ct) =>
            TypedResults.Ok(await sync.ApplyAsync(user.UserId(), body, ct).ConfigureAwait(false)));
    }
}
