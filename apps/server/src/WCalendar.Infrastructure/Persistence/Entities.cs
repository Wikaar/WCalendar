namespace WCalendar.Infrastructure.Persistence;

// Entities follow docs/DATA_MODEL.md. Enumerations are stored as their
// upper-case wire values (see Codes) so the database, the API and the
// client share one spelling.

/// <summary>Common columns of every synced record.</summary>
public abstract class SyncedEntity
{
    public Guid Id { get; set; }
    public DateTime CreatedAt { get; set; }
    public DateTime UpdatedAt { get; set; }

    /// <summary>Incremented by the server on every change; used for optimistic concurrency.</summary>
    public long Version { get; set; }

    /// <summary>Tombstone; synced records are never hard-deleted by the API.</summary>
    public DateTime? DeletedAt { get; set; }
}

public sealed class User
{
    public Guid Id { get; set; }

    /// <summary>Trimmed, lower-case; unique.</summary>
    public string Email { get; set; } = "";
    public string PasswordHash { get; set; } = "";
    public DateTime? EmailVerifiedAt { get; set; }
    public string DisplayName { get; set; } = "";
    public string? AvatarUrl { get; set; }
    public string Timezone { get; set; } = "UTC";
    public string Locale { get; set; } = "ru";
    public DateTime CreatedAt { get; set; }
    public DateTime UpdatedAt { get; set; }
}

/// <summary>One refresh token. Rotation creates a new row and links the old one to it.</summary>
public sealed class RefreshSession
{
    public Guid Id { get; set; }
    public Guid UserId { get; set; }
    public string TokenHash { get; set; } = "";
    public string? DeviceName { get; set; }
    public DateTime ExpiresAt { get; set; }
    public DateTime? RevokedAt { get; set; }
    public Guid? ReplacedBySessionId { get; set; }
    public DateTime CreatedAt { get; set; }

    /// <summary>When the device first signed in (kept across rotations).</summary>
    public DateTime SignedInAt { get; set; }
}

/// <summary>Single-use tokens sent by email (verification, password reset).</summary>
public sealed class UserToken
{
    public Guid Id { get; set; }
    public Guid UserId { get; set; }
    public string Purpose { get; set; } = "";
    public string TokenHash { get; set; } = "";
    public DateTime ExpiresAt { get; set; }
    public DateTime? UsedAt { get; set; }
    public DateTime CreatedAt { get; set; }
}

public sealed class Calendar : SyncedEntity
{
    public Guid OwnerUserId { get; set; }
    public string Name { get; set; } = "";
    public string? Description { get; set; }
    public string ColorHex { get; set; } = "";
    public string? Timezone { get; set; }
    public bool IsDefault { get; set; }
    public bool IsArchived { get; set; }
}

public sealed class CalendarMember : SyncedEntity
{
    public Guid CalendarId { get; set; }
    public Guid UserId { get; set; }
    public string Role { get; set; } = Roles.Viewer;
    public DateTime JoinedAt { get; set; }
}

public sealed class Category : SyncedEntity
{
    public Guid UserId { get; set; }
    public string Name { get; set; } = "";
    public string ColorHex { get; set; } = "";
    public string? IconKey { get; set; }
    public int SortOrder { get; set; }
    public bool IsDefault { get; set; }
}

public sealed class CalendarEvent : SyncedEntity
{
    public Guid CalendarId { get; set; }
    public Guid CreatedByUserId { get; set; }
    public Guid UpdatedByUserId { get; set; }
    public string Title { get; set; } = "";
    public string? Description { get; set; }
    public string? Location { get; set; }
    public string? Url { get; set; }
    public DateTime? StartAtUtc { get; set; }
    public DateTime? EndAtUtc { get; set; }
    public DateOnly? StartDate { get; set; }
    public DateOnly? EndDateExclusive { get; set; }
    public string TimezoneId { get; set; } = "UTC";
    public bool IsAllDay { get; set; }
    public Guid? CategoryId { get; set; }
    public string? CategoryName { get; set; }
    public string? CategoryColorHex { get; set; }
    public string? ColorOverrideHex { get; set; }
    public string? RecurrenceRule { get; set; }
    public Guid? SeriesEventId { get; set; }
    public string? OriginalInstanceKey { get; set; }
    public string Status { get; set; } = EventStatuses.Confirmed;
    public string Visibility { get; set; } = EventVisibilities.Default;
    public List<Reminder> Reminders { get; set; } = [];
}

/// <summary>Part of the Event aggregate; versioned through its event.</summary>
public sealed class Reminder
{
    public Guid Id { get; set; }
    public Guid EventId { get; set; }
    public int MinutesBefore { get; set; }
    public string Channel { get; set; } = ReminderChannels.PushLocal;
    public bool IsEnabled { get; set; } = true;
}

public sealed class EventExclusion : SyncedEntity
{
    public Guid SeriesEventId { get; set; }
    public string OriginalInstanceKey { get; set; } = "";
}

public sealed class TaskItem : SyncedEntity
{
    public Guid UserId { get; set; }
    public Guid? CalendarId { get; set; }
    public string Title { get; set; } = "";
    public string? Notes { get; set; }
    public DateTime? DueAtUtc { get; set; }

    /// <summary>False: only the date of <see cref="DueAtUtc"/> in <see cref="TimezoneId"/> matters.</summary>
    public bool DueHasTime { get; set; }
    public string TimezoneId { get; set; } = "UTC";
    public string Priority { get; set; } = TaskPriorities.Normal;
    public DateTime? CompletedAt { get; set; }
}

/// <summary>An invitation of an email address to a calendar (docs/DATA_MODEL.md).</summary>
public sealed class CalendarInvitation
{
    public Guid Id { get; set; }
    public Guid CalendarId { get; set; }

    /// <summary>Trimmed, lower-case.</summary>
    public string InvitedEmail { get; set; } = "";
    public Guid InvitedByUserId { get; set; }

    /// <summary>EDITOR or VIEWER.</summary>
    public string Role { get; set; } = Roles.Viewer;
    public DateTime ExpiresAt { get; set; }
    public DateTime? AcceptedAt { get; set; }
    public DateTime? DeclinedAt { get; set; }
    public DateTime? RevokedAt { get; set; }
    public DateTime CreatedAt { get; set; }
}

/// <summary>A one-time import into a calendar (Google Calendar).</summary>
public sealed class ImportJob
{
    public Guid Id { get; set; }
    public Guid UserId { get; set; }
    public string Provider { get; set; } = ImportProviders.Google;
    public string Status { get; set; } = ImportStatuses.Running;
    public Guid TargetCalendarId { get; set; }
    public string? SourceCalendarName { get; set; }
    public DateTime StartedAt { get; set; }
    public DateTime? CompletedAt { get; set; }

    /// <summary>JSON: counts of created, updated, skipped and failed items, with errors.</summary>
    public string? SummaryJson { get; set; }
}

/// <summary>Where an imported event came from; a repeated import updates instead of duplicating.</summary>
public sealed class ImportedEventSource
{
    public Guid Id { get; set; }
    public Guid EventId { get; set; }
    public string Provider { get; set; } = ImportProviders.Google;
    public string ProviderCalendarId { get; set; } = "";
    public string ProviderEventId { get; set; } = "";
    public Guid TargetCalendarId { get; set; }
    public Guid ImportJobId { get; set; }
}

/// <summary>
/// A short-lived Google authorization of one user for a one-time import. Only an access
/// token is kept (no refresh token is requested); it expires within an hour.
/// </summary>
public sealed class GoogleConnection
{
    public Guid Id { get; set; }
    public Guid UserId { get; set; }

    /// <summary>SHA-256 of the OAuth <c>state</c> sent to Google.</summary>
    public string StateHash { get; set; } = "";
    public string? AccessToken { get; set; }
    public DateTime? AccessTokenExpiresAt { get; set; }
    public DateTime CreatedAt { get; set; }
}

public static class ImportProviders
{
    public const string Ics = "ICS";
    public const string Google = "GOOGLE";
}

public static class ImportStatuses
{
    public const string Running = "RUNNING";
    public const string Completed = "COMPLETED";
    public const string Failed = "FAILED";
}

/// <summary>Idempotency log: the stored result of each client mutation.</summary>
public sealed class SyncMutation
{
    public Guid Id { get; set; }
    public Guid UserId { get; set; }
    public Guid ClientMutationId { get; set; }
    public string EntityType { get; set; } = "";
    public Guid? EntityId { get; set; }
    public string Operation { get; set; } = "";
    public int ResultStatus { get; set; }
    public string? ResultJson { get; set; }
    public DateTime CreatedAt { get; set; }
}

/// <summary>
/// One row per change of a synced entity (docs/DATA_MODEL.md → SyncChange). Written by
/// <see cref="WCalendarDbContext"/> in the same transaction as the change.
/// </summary>
public sealed class SyncChange
{
    public long Cursor { get; set; }
    public string ScopeType { get; set; } = "";
    public Guid ScopeId { get; set; }
    public string EntityType { get; set; } = "";
    public Guid EntityId { get; set; }
    public string Operation { get; set; } = "";
    public long EntityVersion { get; set; }
    public DateTime ChangedAt { get; set; }
}

/// <summary>Single row (id 1): the highest cursor removed by tombstone retention.</summary>
public sealed class SyncState
{
    public int Id { get; set; }
    public long PurgedThroughCursor { get; set; }
    public DateTime? LastPurgeAt { get; set; }
}

public static class SyncScopes
{
    public const string User = "USER";
    public const string Calendar = "CALENDAR";
}

public static class SyncOperations
{
    public const string Upsert = "UPSERT";
    public const string Delete = "DELETE";
}

public static class EntityTypes
{
    public const string Calendar = "calendar";
    public const string Member = "calendarMember";
    public const string Category = "category";
    public const string Event = "event";
    public const string Exclusion = "exclusion";
    public const string Task = "task";
}

public static class Roles
{
    public const string Owner = "OWNER";
    public const string Editor = "EDITOR";
    public const string Viewer = "VIEWER";
}

public static class EventStatuses
{
    public const string Confirmed = "CONFIRMED";
    public const string Tentative = "TENTATIVE";
    public const string Cancelled = "CANCELLED";
    public static readonly string[] All = [Confirmed, Tentative, Cancelled];
}

public static class EventVisibilities
{
    public const string Default = "DEFAULT";
    public const string Private = "PRIVATE";
    public static readonly string[] All = [Default, Private];
}

public static class ReminderChannels
{
    public const string PushLocal = "PUSH_LOCAL";
    public const string Email = "EMAIL";
    public const string InApp = "IN_APP";
    public static readonly string[] All = [PushLocal, Email, InApp];
}

public static class TaskPriorities
{
    public const string Low = "LOW";
    public const string Normal = "NORMAL";
    public const string High = "HIGH";
    public static readonly string[] All = [Low, Normal, High];
}

public static class TokenPurposes
{
    public const string VerifyEmail = "VERIFY_EMAIL";
    public const string ResetPassword = "RESET_PASSWORD";
}
