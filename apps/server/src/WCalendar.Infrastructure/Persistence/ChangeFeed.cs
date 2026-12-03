using Microsoft.EntityFrameworkCore;

namespace WCalendar.Infrastructure.Persistence;

/// <summary>
/// Change feed capture (docs/DATA_MODEL.md → SyncChange): every save that adds or modifies a
/// synced entity also writes its <see cref="SyncChange"/> rows, in the same transaction.
/// <para>
/// Writers take one transaction-scoped advisory lock before the rows get their cursors, so
/// cursors become visible in commit order: a reader that has seen cursor N will never later
/// find a committed change below N. This serializes writes, which is fine at family scale.
/// </para>
/// </summary>
public sealed partial class WCalendarDbContext
{
    /// <summary>Arbitrary key of the advisory lock that orders change-feed writers.</summary>
    private const long FeedLockKey = 0x5743414C; // "WCAL"

    public override int SaveChanges(bool acceptAllChangesOnSuccess)
    {
        var changes = CollectChanges();
        if (changes.Count == 0)
        {
            return base.SaveChanges(acceptAllChangesOnSuccess);
        }

        var own = Database.CurrentTransaction == null ? Database.BeginTransaction() : null;
        try
        {
            Database.ExecuteSql($"SELECT pg_advisory_xact_lock({FeedLockKey})");
            SyncChanges.AddRange(changes);
            var count = base.SaveChanges(acceptAllChangesOnSuccess);
            own?.Commit();
            return count;
        }
        finally
        {
            own?.Dispose();
        }
    }

    public override async Task<int> SaveChangesAsync(bool acceptAllChangesOnSuccess, CancellationToken cancellationToken = default)
    {
        var changes = CollectChanges();
        if (changes.Count == 0)
        {
            return await base.SaveChangesAsync(acceptAllChangesOnSuccess, cancellationToken).ConfigureAwait(false);
        }

        var own = Database.CurrentTransaction == null
            ? await Database.BeginTransactionAsync(cancellationToken).ConfigureAwait(false)
            : null;
        try
        {
            await Database.ExecuteSqlAsync($"SELECT pg_advisory_xact_lock({FeedLockKey})", cancellationToken).ConfigureAwait(false);
            SyncChanges.AddRange(changes);
            var count = await base.SaveChangesAsync(acceptAllChangesOnSuccess, cancellationToken).ConfigureAwait(false);
            if (own != null)
            {
                await own.CommitAsync(cancellationToken).ConfigureAwait(false);
            }

            return count;
        }
        finally
        {
            if (own != null)
            {
                await own.DisposeAsync().ConfigureAwait(false);
            }
        }
    }

    private List<SyncChange> CollectChanges()
    {
        ChangeTracker.DetectChanges();
        var now = DateTime.UtcNow;
        var result = new List<SyncChange>();
        foreach (var entry in ChangeTracker.Entries<SyncedEntity>().ToList())
        {
            if (entry.State is not (EntityState.Added or EntityState.Modified))
            {
                continue;
            }

            var e = entry.Entity;
            var operation = e.DeletedAt == null ? SyncOperations.Upsert : SyncOperations.Delete;
            void Add(string scope, Guid scopeId, string type, string op = "") => result.Add(new SyncChange
            {
                ScopeType = scope,
                ScopeId = scopeId,
                EntityType = type,
                EntityId = e.Id,
                Operation = op.Length == 0 ? operation : op,
                EntityVersion = e.Version,
                ChangedAt = now,
            });

            switch (e)
            {
                case Calendar c:
                    Add(SyncScopes.Calendar, c.Id, EntityTypes.Calendar);
                    break;
                case CalendarMember m:
                    Add(SyncScopes.Calendar, m.CalendarId, EntityTypes.Member);
                    // The member's own feed learns about granted or removed access (DATA_MODEL.md).
                    Add(SyncScopes.User, m.UserId, EntityTypes.Member);
                    break;
                case Category c:
                    Add(SyncScopes.User, c.UserId, EntityTypes.Category);
                    break;
                case TaskItem t:
                    // Tasks are personal (only their owner reads them), whatever calendar they name.
                    Add(SyncScopes.User, t.UserId, EntityTypes.Task);
                    break;
                case CalendarEvent ev:
                    Add(SyncScopes.Calendar, ev.CalendarId, EntityTypes.Event);
                    var calendarId = entry.Property(x => ((CalendarEvent)x).CalendarId);
                    if (entry.State == EntityState.Modified && calendarId.IsModified && (Guid)calendarId.OriginalValue! != ev.CalendarId)
                    {
                        // Members of the old calendar must drop the event.
                        Add(SyncScopes.Calendar, (Guid)calendarId.OriginalValue!, EntityTypes.Event, SyncOperations.Delete);
                    }

                    break;
                case EventExclusion x:
                    var master = MasterOf(x.SeriesEventId);
                    if (master != null)
                    {
                        Add(SyncScopes.Calendar, master.CalendarId, EntityTypes.Exclusion);
                    }

                    break;
            }
        }

        return result;
    }

    private CalendarEvent? MasterOf(Guid id) =>
        ChangeTracker.Entries<CalendarEvent>().Select(x => x.Entity).FirstOrDefault(x => x.Id == id)
            ?? Events.AsNoTracking().IgnoreQueryFilters().FirstOrDefault(x => x.Id == id);
}
