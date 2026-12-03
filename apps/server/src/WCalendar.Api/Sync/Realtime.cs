using System.Collections.Concurrent;
using System.Net.WebSockets;
using System.Security.Claims;
using System.Text;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using WCalendar.Api.Common;
using WCalendar.Infrastructure.Persistence;

namespace WCalendar.Api.Sync;

/// <summary>Open realtime connections (docs/API_CONTRACT.md → Sync, WebSocket).</summary>
public sealed class RealtimeHub
{
    private readonly ConcurrentDictionary<Guid, Connection> connections = new();

    public sealed class Connection(Guid userId, WebSocket socket)
    {
        public Guid UserId { get; } = userId;
        public WebSocket Socket { get; } = socket;
        public SemaphoreSlim SendLock { get; } = new(1, 1);
    }

    public bool IsEmpty => connections.IsEmpty;

    public IReadOnlyCollection<Guid> Users => [.. connections.Values.Select(c => c.UserId).Distinct()];

    public Guid Add(Connection connection)
    {
        var id = Guid.NewGuid();
        connections[id] = connection;
        return id;
    }

    public void Remove(Guid id)
    {
        if (connections.TryRemove(id, out var c))
        {
            c.SendLock.Dispose();
        }
    }

    /// <summary>Sends <paramref name="message"/> to every connection of <paramref name="userId"/>; failures drop silently.</summary>
    public async Task SendAsync(Guid userId, object message, CancellationToken ct)
    {
        var bytes = JsonSerializer.SerializeToUtf8Bytes(message, RealtimeJson.Web);
        foreach (var c in connections.Values.Where(c => c.UserId == userId && c.Socket.State == WebSocketState.Open))
        {
            try
            {
                await c.SendLock.WaitAsync(ct).ConfigureAwait(false);
                try
                {
                    await c.Socket.SendAsync(bytes, WebSocketMessageType.Text, endOfMessage: true, ct).ConfigureAwait(false);
                }
                finally
                {
                    c.SendLock.Release();
                }
            }
            catch (Exception e) when (e is WebSocketException or ObjectDisposedException or IOException)
            {
                // The read loop notices the broken connection and removes it.
            }
        }
    }
}

public static class RealtimeJson
{
    public static JsonSerializerOptions Web { get; } = new(JsonSerializerDefaults.Web);
}

public static class RealtimeEndpoints
{
    public const string Path = "/api/v1/realtime";

    /// <summary>
    /// <c>WS /api/v1/realtime?access_token=…</c> (browsers cannot set headers on WebSocket requests).
    /// Messages are hints: clients fetch data through <c>/sync/changes</c>.
    /// </summary>
    public static void MapRealtime(this RouteGroupBuilder api)
    {
        ArgumentNullException.ThrowIfNull(api);
        api.Map("/realtime", async (HttpContext http, ClaimsPrincipal user, RealtimeHub hub, WCalendarDbContext db) =>
        {
            if (!http.WebSockets.IsWebSocketRequest)
            {
                throw ApiException.Invalid("Upgrade", "Open a WebSocket connection.");
            }

            var userId = user.UserId();
            var cursor = await db.SyncChanges.MaxAsync(c => (long?)c.Cursor, http.RequestAborted).ConfigureAwait(false) ?? 0;
            using var socket = await http.WebSockets.AcceptWebSocketAsync().ConfigureAwait(false);
            var id = hub.Add(new RealtimeHub.Connection(userId, socket));
            try
            {
                await hub.SendAsync(userId, new { type = "hello", cursor }, http.RequestAborted).ConfigureAwait(false);
                var buffer = new byte[1024];
                while (socket.State == WebSocketState.Open && !http.RequestAborted.IsCancellationRequested)
                {
                    var received = await socket.ReceiveAsync(buffer, http.RequestAborted).ConfigureAwait(false);
                    if (received.MessageType == WebSocketMessageType.Close)
                    {
                        await socket.CloseAsync(WebSocketCloseStatus.NormalClosure, null, CancellationToken.None).ConfigureAwait(false);
                        break;
                    }

                    // Clients may send "ping" to keep proxies from closing an idle connection.
                    if (received.MessageType == WebSocketMessageType.Text && Encoding.UTF8.GetString(buffer, 0, received.Count) == "ping")
                    {
                        await hub.SendAsync(userId, new { type = "pong" }, http.RequestAborted).ConfigureAwait(false);
                    }
                }
            }
            catch (Exception e) when (e is WebSocketException or OperationCanceledException)
            {
            }
            finally
            {
                hub.Remove(id);
            }
        }).RequireAuthorization();
    }
}

/// <summary>
/// Watches the change feed and tells connected members what changed. Polling the table (not an
/// in-process event) also covers changes written by other API instances.
/// </summary>
public sealed partial class RealtimeBroadcaster(
    IServiceScopeFactory scopes,
    RealtimeHub hub,
    TimeProvider time,
    ILogger<RealtimeBroadcaster> logger) : BackgroundService
{
    private static readonly TimeSpan Interval = TimeSpan.FromSeconds(1);
    private const int MaxPerTick = 1000;

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        long? last = null;
        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                await Task.Delay(Interval, time, stoppingToken).ConfigureAwait(false);
                await using var scope = scopes.CreateAsyncScope();
                var db = scope.ServiceProvider.GetRequiredService<WCalendarDbContext>();
                if (last == null || hub.IsEmpty)
                {
                    last = await db.SyncChanges.MaxAsync(c => (long?)c.Cursor, stoppingToken).ConfigureAwait(false) ?? 0;
                    continue;
                }

                var changes = await db.SyncChanges.AsNoTracking().Where(c => c.Cursor > last).OrderBy(c => c.Cursor)
                    .Take(MaxPerTick).ToListAsync(stoppingToken).ConfigureAwait(false);
                if (changes.Count == 0)
                {
                    continue;
                }

                last = changes[^1].Cursor;
                var online = hub.Users.ToHashSet();
                var calendarIds = changes.Where(c => c.ScopeType == SyncScopes.Calendar).Select(c => c.ScopeId).Distinct().ToList();
                var members = (await db.CalendarMembers.AsNoTracking()
                        .Where(m => m.DeletedAt == null && calendarIds.Contains(m.CalendarId))
                        .Select(m => new { m.CalendarId, m.UserId }).ToListAsync(stoppingToken).ConfigureAwait(false))
                    .ToLookup(m => m.CalendarId, m => m.UserId);

                var perUser = new Dictionary<Guid, List<SyncChange>>();
                foreach (var c in changes)
                {
                    var recipients = c.ScopeType == SyncScopes.User ? [c.ScopeId] : members[c.ScopeId];
                    foreach (var user in recipients.Where(online.Contains))
                    {
                        if (!perUser.TryGetValue(user, out var list))
                        {
                            perUser[user] = list = [];
                        }

                        list.Add(c);
                    }
                }

                foreach (var (user, list) in perUser)
                {
                    foreach (var c in list.GroupBy(c => (c.EntityType, c.EntityId)).Select(g => g.MaxBy(c => c.Cursor)!).OrderBy(c => c.Cursor))
                    {
                        await hub.SendAsync(user, new { type = "entity.changed", cursor = c.Cursor, entityType = c.EntityType, entityId = c.EntityId }, stoppingToken).ConfigureAwait(false);
                    }
                }
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                break;
            }
            catch (Exception e) when (e is not OperationCanceledException)
            {
                LogFailed(logger, e);
            }
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "Realtime broadcast failed.")]
    private static partial void LogFailed(ILogger logger, Exception exception);
}
