using Microsoft.EntityFrameworkCore;
using WCalendar.Infrastructure.Persistence;

namespace WCalendar.Api.Sync;

public sealed class SyncOptions
{
    public const string Section = "Sync";

    /// <summary>How long change-feed rows and idempotency records are kept.</summary>
    public int RetentionDays { get; set; } = 90;
}

/// <summary>
/// Removes change-feed rows and idempotency records older than the retention window and
/// remembers the highest removed cursor: a client whose cursor is older gets
/// <c>410 CURSOR_EXPIRED</c> and downloads a snapshot. Tombstoned rows themselves are kept.
/// </summary>
public sealed partial class SyncRetentionService(
    IServiceScopeFactory scopes,
    Microsoft.Extensions.Options.IOptions<SyncOptions> options,
    TimeProvider time,
    ILogger<SyncRetentionService> logger) : BackgroundService
{
    private static readonly TimeSpan Interval = TimeSpan.FromHours(6);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        try
        {
            await Task.Delay(TimeSpan.FromMinutes(1), time, stoppingToken).ConfigureAwait(false);
            while (!stoppingToken.IsCancellationRequested)
            {
                try
                {
                    await using var scope = scopes.CreateAsyncScope();
                    var db = scope.ServiceProvider.GetRequiredService<WCalendarDbContext>();
                    var removed = await PurgeAsync(db, time.GetUtcNow().UtcDateTime.AddDays(-options.Value.RetentionDays), stoppingToken).ConfigureAwait(false);
                    if (removed > 0)
                    {
                        LogPurged(logger, removed);
                    }
                }
                catch (Exception e) when (e is not OperationCanceledException)
                {
                    LogFailed(logger, e);
                }

                await Task.Delay(Interval, time, stoppingToken).ConfigureAwait(false);
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
        {
        }
    }

    /// <summary>Removes feed rows changed before <paramref name="cutoff"/>; returns how many.</summary>
    public static async Task<int> PurgeAsync(WCalendarDbContext db, DateTime cutoff, CancellationToken ct)
    {
        ArgumentNullException.ThrowIfNull(db);
        await using var transaction = await db.Database.BeginTransactionAsync(ct).ConfigureAwait(false);
        var through = await db.SyncChanges.Where(c => c.ChangedAt < cutoff).MaxAsync(c => (long?)c.Cursor, ct).ConfigureAwait(false);
        var removed = 0;
        if (through != null)
        {
            removed = await db.SyncChanges.Where(c => c.Cursor <= through).ExecuteDeleteAsync(ct).ConfigureAwait(false);
            await db.SyncStates.Where(s => s.Id == 1 && s.PurgedThroughCursor < through)
                .ExecuteUpdateAsync(s => s.SetProperty(x => x.PurgedThroughCursor, through.Value), ct).ConfigureAwait(false);
        }

        await db.SyncMutations.Where(m => m.CreatedAt < cutoff).ExecuteDeleteAsync(ct).ConfigureAwait(false);
        await db.SyncStates.Where(s => s.Id == 1)
            .ExecuteUpdateAsync(s => s.SetProperty(x => x.LastPurgeAt, DateTime.UtcNow), ct).ConfigureAwait(false);
        await transaction.CommitAsync(ct).ConfigureAwait(false);
        return removed;
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Sync retention removed {Count} change-feed rows.")]
    private static partial void LogPurged(ILogger logger, int count);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Sync retention failed.")]
    private static partial void LogFailed(ILogger logger, Exception exception);
}
