using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace WCalendar.Infrastructure.Persistence;

/// <summary>
/// Primary EF Core context (schema <c>wcal</c>, snake_case names).
/// Tables and constraints follow docs/DATA_MODEL.md.
/// </summary>
public sealed partial class WCalendarDbContext(DbContextOptions<WCalendarDbContext> options) : DbContext(options)
{
    public DbSet<User> Users => Set<User>();
    public DbSet<RefreshSession> RefreshSessions => Set<RefreshSession>();
    public DbSet<UserToken> UserTokens => Set<UserToken>();
    public DbSet<Calendar> Calendars => Set<Calendar>();
    public DbSet<CalendarMember> CalendarMembers => Set<CalendarMember>();
    public DbSet<Category> Categories => Set<Category>();
    public DbSet<CalendarEvent> Events => Set<CalendarEvent>();
    public DbSet<Reminder> Reminders => Set<Reminder>();
    public DbSet<EventExclusion> EventExclusions => Set<EventExclusion>();
    public DbSet<TaskItem> Tasks => Set<TaskItem>();
    public DbSet<SyncMutation> SyncMutations => Set<SyncMutation>();
    public DbSet<SyncChange> SyncChanges => Set<SyncChange>();
    public DbSet<SyncState> SyncStates => Set<SyncState>();
    public DbSet<CalendarInvitation> CalendarInvitations => Set<CalendarInvitation>();
    public DbSet<ImportJob> ImportJobs => Set<ImportJob>();
    public DbSet<ImportedEventSource> ImportedEventSources => Set<ImportedEventSource>();
    public DbSet<GoogleConnection> GoogleConnections => Set<GoogleConnection>();

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        ArgumentNullException.ThrowIfNull(modelBuilder);
        modelBuilder.HasDefaultSchema("wcal");

        modelBuilder.Entity<User>(e =>
        {
            e.ToTable("users", t => t.HasCheckConstraint("ck_users_email_normalized", "email = lower(btrim(email))"));
            e.HasIndex(u => u.Email).IsUnique();
            e.Property(u => u.Email).HasMaxLength(320);
            e.Property(u => u.DisplayName).HasMaxLength(100);
            e.Property(u => u.Timezone).HasMaxLength(64);
            e.Property(u => u.Locale).HasMaxLength(16);
        });

        modelBuilder.Entity<RefreshSession>(e =>
        {
            e.ToTable("refresh_sessions");
            e.HasIndex(s => s.TokenHash).IsUnique();
            e.HasIndex(s => s.UserId);
            e.Property(s => s.DeviceName).HasMaxLength(100);
            e.HasOne<User>().WithMany().HasForeignKey(s => s.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        modelBuilder.Entity<UserToken>(e =>
        {
            e.ToTable("user_tokens");
            e.HasIndex(t => t.TokenHash).IsUnique();
            e.HasIndex(t => new { t.UserId, t.Purpose });
            e.Property(t => t.Purpose).HasMaxLength(32);
            e.HasOne<User>().WithMany().HasForeignKey(t => t.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        modelBuilder.Entity<Calendar>(e =>
        {
            e.ToTable("calendars");
            Synced(e);
            e.Property(c => c.Name).HasMaxLength(100);
            e.Property(c => c.Description).HasMaxLength(1000);
            e.Property(c => c.ColorHex).HasMaxLength(7);
            e.Property(c => c.Timezone).HasMaxLength(64);
            e.HasIndex(c => c.OwnerUserId);
            e.HasOne<User>().WithMany().HasForeignKey(c => c.OwnerUserId).OnDelete(DeleteBehavior.Restrict);
        });

        modelBuilder.Entity<CalendarMember>(e =>
        {
            e.ToTable("calendar_members", t => t.HasCheckConstraint(
                "ck_calendar_members_role", "role IN ('OWNER','EDITOR','VIEWER')"));
            Synced(e);
            e.HasIndex(m => new { m.CalendarId, m.UserId }).IsUnique();
            e.HasIndex(m => m.UserId);
            e.Property(m => m.Role).HasMaxLength(16);
            e.HasOne<Calendar>().WithMany().HasForeignKey(m => m.CalendarId).OnDelete(DeleteBehavior.Restrict);
            e.HasOne<User>().WithMany().HasForeignKey(m => m.UserId).OnDelete(DeleteBehavior.Restrict);
        });

        modelBuilder.Entity<Category>(e =>
        {
            e.ToTable("categories");
            Synced(e);
            e.HasIndex(c => c.UserId);
            e.Property(c => c.Name).HasMaxLength(60);
            e.Property(c => c.ColorHex).HasMaxLength(7);
            e.Property(c => c.IconKey).HasMaxLength(40);
            e.HasOne<User>().WithMany().HasForeignKey(c => c.UserId).OnDelete(DeleteBehavior.Restrict);
        });

        modelBuilder.Entity<CalendarEvent>(e =>
        {
            e.ToTable("events", t =>
            {
                t.HasCheckConstraint("ck_events_timing",
                    "(is_all_day AND start_date IS NOT NULL AND end_date_exclusive IS NOT NULL " +
                    "AND start_at_utc IS NULL AND end_at_utc IS NULL) OR " +
                    "(NOT is_all_day AND start_at_utc IS NOT NULL AND end_at_utc IS NOT NULL " +
                    "AND start_date IS NULL AND end_date_exclusive IS NULL)");
                t.HasCheckConstraint("ck_events_end_after_start",
                    "(is_all_day AND end_date_exclusive > start_date) OR " +
                    "(NOT is_all_day AND end_at_utc >= start_at_utc)");
                t.HasCheckConstraint("ck_events_override_not_series",
                    "series_event_id IS NULL OR recurrence_rule IS NULL");
                t.HasCheckConstraint("ck_events_override_key",
                    "(series_event_id IS NULL) = (original_instance_key IS NULL)");
                t.HasCheckConstraint("ck_events_status", "status IN ('CONFIRMED','TENTATIVE','CANCELLED')");
                t.HasCheckConstraint("ck_events_visibility", "visibility IN ('DEFAULT','PRIVATE')");
            });
            Synced(e);
            e.Property(x => x.Title).HasMaxLength(300);
            e.Property(x => x.Description).HasMaxLength(10000);
            e.Property(x => x.Location).HasMaxLength(500);
            e.Property(x => x.Url).HasMaxLength(2000);
            e.Property(x => x.TimezoneId).HasMaxLength(64);
            e.Property(x => x.CategoryName).HasMaxLength(60);
            e.Property(x => x.CategoryColorHex).HasMaxLength(7);
            e.Property(x => x.ColorOverrideHex).HasMaxLength(7);
            e.Property(x => x.RecurrenceRule).HasMaxLength(500);
            e.Property(x => x.OriginalInstanceKey).HasMaxLength(40);
            e.Property(x => x.Status).HasMaxLength(16);
            e.Property(x => x.Visibility).HasMaxLength(16);
            e.HasIndex(x => new { x.CalendarId, x.StartAtUtc });
            e.HasIndex(x => new { x.CalendarId, x.StartDate });
            e.HasIndex(x => new { x.SeriesEventId, x.OriginalInstanceKey })
                .IsUnique()
                .HasFilter("series_event_id IS NOT NULL AND deleted_at IS NULL");
            e.HasOne<Calendar>().WithMany().HasForeignKey(x => x.CalendarId).OnDelete(DeleteBehavior.Restrict);
            e.HasOne<CalendarEvent>().WithMany().HasForeignKey(x => x.SeriesEventId).OnDelete(DeleteBehavior.Restrict);
            e.HasOne<Category>().WithMany().HasForeignKey(x => x.CategoryId).OnDelete(DeleteBehavior.SetNull);
            e.HasMany(x => x.Reminders).WithOne().HasForeignKey(r => r.EventId).OnDelete(DeleteBehavior.Cascade);
        });

        modelBuilder.Entity<Reminder>(e =>
        {
            e.ToTable("reminders", t =>
            {
                t.HasCheckConstraint("ck_reminders_minutes", "minutes_before >= 0");
                t.HasCheckConstraint("ck_reminders_channel", "channel IN ('PUSH_LOCAL','EMAIL','IN_APP')");
            });
            e.Property(r => r.Channel).HasMaxLength(16);
            e.HasIndex(r => r.EventId);
        });

        modelBuilder.Entity<EventExclusion>(e =>
        {
            e.ToTable("event_exclusions");
            Synced(e);
            e.Property(x => x.OriginalInstanceKey).HasMaxLength(40);
            e.HasIndex(x => new { x.SeriesEventId, x.OriginalInstanceKey })
                .IsUnique()
                .HasFilter("deleted_at IS NULL");
            e.HasOne<CalendarEvent>().WithMany().HasForeignKey(x => x.SeriesEventId).OnDelete(DeleteBehavior.Restrict);
        });

        modelBuilder.Entity<TaskItem>(e =>
        {
            e.ToTable("tasks", t => t.HasCheckConstraint("ck_tasks_priority", "priority IN ('LOW','NORMAL','HIGH')"));
            Synced(e);
            e.HasIndex(x => x.UserId);
            e.Property(x => x.Title).HasMaxLength(300);
            e.Property(x => x.Notes).HasMaxLength(10000);
            e.Property(x => x.TimezoneId).HasMaxLength(64);
            e.Property(x => x.Priority).HasMaxLength(16);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Restrict);
            e.HasOne<Calendar>().WithMany().HasForeignKey(x => x.CalendarId).OnDelete(DeleteBehavior.Restrict);
        });

        modelBuilder.Entity<CalendarInvitation>(e =>
        {
            e.ToTable("calendar_invitations", t => t.HasCheckConstraint(
                "ck_calendar_invitations_role", "role IN ('EDITOR','VIEWER')"));
            e.Property(x => x.InvitedEmail).HasMaxLength(320);
            e.Property(x => x.Role).HasMaxLength(16);
            e.HasIndex(x => x.InvitedEmail);
            e.HasIndex(x => x.CalendarId);
            e.HasOne<Calendar>().WithMany().HasForeignKey(x => x.CalendarId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.InvitedByUserId).OnDelete(DeleteBehavior.Cascade);
        });

        modelBuilder.Entity<ImportJob>(e =>
        {
            e.ToTable("import_jobs", t =>
            {
                t.HasCheckConstraint("ck_import_jobs_provider", "provider IN ('ICS','GOOGLE')");
                t.HasCheckConstraint("ck_import_jobs_status", "status IN ('PREVIEW','RUNNING','COMPLETED','FAILED')");
            });
            e.Property(x => x.Provider).HasMaxLength(16);
            e.Property(x => x.Status).HasMaxLength(16);
            e.Property(x => x.SourceCalendarName).HasMaxLength(300);
            e.Property(x => x.SummaryJson).HasColumnType("jsonb");
            e.HasIndex(x => x.UserId);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Calendar>().WithMany().HasForeignKey(x => x.TargetCalendarId).OnDelete(DeleteBehavior.Cascade);
        });

        modelBuilder.Entity<ImportedEventSource>(e =>
        {
            e.ToTable("imported_event_sources");
            e.Property(x => x.Provider).HasMaxLength(16);
            e.Property(x => x.ProviderCalendarId).HasMaxLength(500);
            e.Property(x => x.ProviderEventId).HasMaxLength(1100);
            e.HasIndex(x => new { x.Provider, x.ProviderCalendarId, x.ProviderEventId, x.TargetCalendarId }).IsUnique();
            e.HasOne<CalendarEvent>().WithMany().HasForeignKey(x => x.EventId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<ImportJob>().WithMany().HasForeignKey(x => x.ImportJobId).OnDelete(DeleteBehavior.Cascade);
        });

        modelBuilder.Entity<GoogleConnection>(e =>
        {
            e.ToTable("google_connections");
            e.HasIndex(x => x.StateHash).IsUnique();
            e.HasIndex(x => x.UserId);
            e.Property(x => x.AccessToken).HasMaxLength(4096);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        modelBuilder.Entity<SyncMutation>(e =>
        {
            e.ToTable("sync_mutations");
            e.HasIndex(x => new { x.UserId, x.ClientMutationId }).IsUnique();
            e.Property(x => x.EntityType).HasMaxLength(32);
            e.Property(x => x.Operation).HasMaxLength(32);
            e.Property(x => x.ResultJson).HasColumnType("jsonb");
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        modelBuilder.Entity<SyncChange>(e =>
        {
            e.ToTable("sync_changes", t =>
            {
                t.HasCheckConstraint("ck_sync_changes_scope", "scope_type IN ('USER','CALENDAR')");
                t.HasCheckConstraint("ck_sync_changes_operation", "operation IN ('UPSERT','DELETE')");
            });
            e.HasKey(x => x.Cursor);
            e.Property(x => x.Cursor).UseIdentityAlwaysColumn();
            e.Property(x => x.ScopeType).HasMaxLength(16);
            e.Property(x => x.EntityType).HasMaxLength(32);
            e.Property(x => x.Operation).HasMaxLength(16);
            e.HasIndex(x => new { x.ScopeType, x.ScopeId, x.Cursor });
            e.HasIndex(x => x.ChangedAt);
        });

        modelBuilder.Entity<SyncState>(e =>
        {
            e.ToTable("sync_state");
            e.Property(x => x.Id).ValueGeneratedNever();
            e.HasData(new SyncState { Id = 1, PurgedThroughCursor = 0 });
        });

        base.OnModelCreating(modelBuilder);
        SnakeCase(modelBuilder);
    }

    /// <summary>
    /// snake_case for our own tables, columns, keys and indexes. Done here rather than with a
    /// global naming convention so EF's migrations history table keeps its standard columns
    /// (databases created by earlier versions already have it).
    /// </summary>
    private static void SnakeCase(ModelBuilder modelBuilder)
    {
        foreach (var entity in modelBuilder.Model.GetEntityTypes())
        {
            var table = entity.GetTableName()!;
            foreach (var property in entity.GetProperties())
            {
                property.SetColumnName(Snake(property.Name));
            }

            foreach (var key in entity.GetKeys())
            {
                key.SetName(key.IsPrimaryKey() ? $"pk_{table}" : $"ak_{table}_{string.Join("_", key.Properties.Select(p => Snake(p.Name)))}");
            }

            foreach (var fk in entity.GetForeignKeys())
            {
                fk.SetConstraintName($"fk_{table}_{fk.PrincipalEntityType.GetTableName()}_{string.Join("_", fk.Properties.Select(p => Snake(p.Name)))}");
            }

            foreach (var index in entity.GetIndexes())
            {
                index.SetDatabaseName($"ix_{table}_{string.Join("_", index.Properties.Select(p => Snake(p.Name)))}");
            }
        }
    }

    private static string Snake(string name)
    {
        var sb = new System.Text.StringBuilder(name.Length + 8);
        for (var i = 0; i < name.Length; i++)
        {
            var c = name[i];
            if (char.IsUpper(c))
            {
                if (i > 0 && (char.IsLower(name[i - 1]) || (i + 1 < name.Length && char.IsLower(name[i + 1]) && char.IsUpper(name[i - 1]))))
                {
                    sb.Append('_');
                }

                sb.Append(char.ToLowerInvariant(c));
            }
            else
            {
                sb.Append(c);
            }
        }

        return sb.ToString();
    }

    private static void Synced<T>(EntityTypeBuilder<T> e)
        where T : SyncedEntity
    {
        // Concurrency token: a concurrent writer that read an older version fails instead of
        // silently overwriting (the API also compares If-Match before writing).
        e.Property(x => x.Version).IsConcurrencyToken();
    }
}
