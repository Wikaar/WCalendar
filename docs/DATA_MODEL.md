# WCalendar — Data Model

Use UUID primary keys. Every **synced** record (Calendar, CalendarMember, Category, Event, EventExclusion, Task) includes `created_at`, `updated_at`, `version` (BIGINT, incremented by the server on every change) and optional `deleted_at` tombstone. Reminders are part of the Event aggregate and are versioned through their event (see below).

Non-synced server-only records (User credentials, RefreshSession, CalendarInvitation, SyncMutation, SyncChange, ImportJob) do not need tombstones.

## Core entities

### User
- id UUID
- email normalized unique
- password_hash (Argon2id)
- email_verified_at nullable
- display_name
- avatar_url nullable
- timezone (IANA)
- locale
- created_at, updated_at

### RefreshSession
- id UUID
- user_id
- token_hash
- device_name nullable
- expires_at
- revoked_at nullable
- replaced_by_session_id nullable (rotation chain; reuse of a rotated token revokes the chain)
- created_at

### Calendar
- id UUID
- owner_user_id
- name
- description nullable
- color_hex
- timezone nullable (inherits user preference when null)
- is_default
- is_archived
- created_at, updated_at, version, deleted_at

### CalendarMember
- calendar_id
- user_id
- role enum: OWNER, EDITOR, VIEWER
- joined_at
- created_at, updated_at, version, deleted_at (removal is a tombstone so other members' clients learn about it through sync)
- unique(calendar_id, user_id)

The owner always has exactly one OWNER membership row. Authorization reads the membership table only; `Calendar.owner_user_id` is a denormalized reference kept equal to the OWNER row in the same transaction.

### CalendarInvitation
- id UUID
- calendar_id
- invited_email (normalized)
- invited_by_user_id
- role enum: EDITOR, VIEWER
- (no token: only the signed-in user with the verified invited email can accept, D15)
- expires_at
- accepted_at nullable
- declined_at nullable
- revoked_at nullable
- created_at

### Category
- id UUID
- user_id
- name
- color_hex
- icon_key nullable
- sort_order
- is_default
- created_at, updated_at, version, deleted_at

Categories are per user. On a shared calendar each member sees an event's category through the event's own `category_id` resolved against the creator's category snapshot fields `category_name`/`category_color_hex` stored on the event (see Event), because other members do not own that category.

### Event
- id UUID
- calendar_id
- created_by_user_id
- updated_by_user_id
- title
- description nullable
- location nullable
- url nullable
- start_at_utc nullable (null for all-day)
- end_at_utc nullable
- start_date nullable (all-day only)
- end_date_exclusive nullable (all-day only)
- timezone_id (IANA; for recurring events this is the zone whose wall-clock time is preserved)
- is_all_day
- category_id nullable
- category_name nullable, category_color_hex nullable (snapshot for shared viewers; updated when the creator edits the event)
- color_override_hex nullable
- recurrence_rule nullable (RRULE subset, only on series masters)
- series_event_id nullable — set only on an **override** row: the series master this row replaces one instance of
- original_instance_key nullable — set together with `series_event_id`: the original start of the replaced instance (UTC instant for timed series, date for all-day series)
- status enum: CONFIRMED, TENTATIVE, CANCELLED
- visibility enum: DEFAULT, PRIVATE
- created_at, updated_at, version, deleted_at
- reminders: owned collection (see Reminder)
- unique(series_event_id, original_instance_key) where series_event_id is not null
- check: (is_all_day and start_date/end_date_exclusive not null and start_at_utc/end_at_utc null) or (not is_all_day and the reverse)
- check: series_event_id and recurrence_rule are never both set

### EventExclusion
Instances removed from a series ("delete this event" on a recurring event).
- id UUID
- series_event_id
- original_instance_key
- created_at, updated_at, version, deleted_at (deleting an exclusion restores the instance)
- unique(series_event_id, original_instance_key)

### Recurrence — single source of truth
- **Series master**: Event row with `recurrence_rule`.
- **Moved/edited instance**: separate Event row with `series_event_id` + `original_instance_key`. This is the only link from an override to its series.
- **Deleted instance**: EventExclusion row. Deleting an override row of an instance also creates an exclusion for its key.
- **"This and following"**: set `UNTIL` on the old master to just before the split instance, create a new master starting at that instance, and move later overrides/exclusions to the new master in the same transaction.
- **"Entire series"**: tombstone master, overrides and exclusions.
- Instance expansion happens on the client for the visible range and on the server for reminders/export; instances are never stored as rows.

### Reminder
- id UUID
- event_id
- minutes_before (0 means at event time)
- channel enum: PUSH_LOCAL, EMAIL (future), IN_APP
- is_enabled

Reminders belong to the Event aggregate: they are sent and returned inside the event payload, replaced as a whole on each event update, and covered by the event's `version`. Per-device notification preferences are local client settings, not server rows.

### Task
- id UUID
- user_id
- calendar_id nullable
- title
- notes nullable
- due_at_utc nullable
- timezone_id
- priority enum: LOW, NORMAL, HIGH
- completed_at nullable
- created_at, updated_at, version, deleted_at

### SyncMutation (idempotency log)
- id UUID
- user_id
- client_mutation_id, unique(user_id, client_mutation_id)
- entity_type
- entity_id
- operation
- payload_json
- result_status
- result_json
- created_at

### SyncChange (change feed)
- cursor BIGINT sequence (global, monotonically increasing)
- scope_type enum: USER, CALENDAR
- scope_id UUID (user id for personal entities — Category, Task without calendar, own profile; calendar id for Calendar, CalendarMember, Event, EventExclusion, Task with calendar)
- entity_type
- entity_id
- operation (UPSERT, DELETE)
- entity_version
- changed_at
- index(scope_type, scope_id, cursor)

One row is written per change, not per recipient. A user's feed is:
`cursor > :after AND ((scope_type = USER AND scope_id = :me) OR (scope_type = CALENDAR AND scope_id IN calendars where :me has a live membership))`.

Membership changes are also written to the **USER** scope of the affected user:
- Access granted → client receives `CalendarMember` UPSERT and downloads that calendar with a paged snapshot (`GET /sync/calendars/{id}/snapshot`), then continues with the normal feed. This is required because older CALENDAR-scope changes have cursors below the user's current cursor.
- Access removed → client receives `CalendarMember` DELETE and purges the calendar and its events locally.

### ImportJob
- id UUID
- user_id
- provider enum: ICS, GOOGLE
- status enum: RUNNING, COMPLETED, FAILED (only Google imports are server jobs; ICS is imported on the device, D15)
- target_calendar_id
- source_calendar_name
- started_at, completed_at
- summary_json

### ImportedEventSource
- event_id
- provider enum: ICS, GOOGLE
- provider_calendar_id nullable
- provider_event_id (ICS `UID` or Google event id)
- import_job_id
- unique(provider, provider_calendar_id, provider_event_id, target calendar) — duplicate detection

### GoogleConnection (server only)
- user_id, state_hash (SHA-256 of the OAuth `state`, 15 minutes), access_token (1 hour, read-only scope, never a refresh token), created_at

## Important constraints
- Membership table is the authorization source; see CalendarMember.
- An event's calendar must be accessible to its creator with OWNER or EDITOR role.
- Viewer cannot mutate events.
- All-day event end date is exclusive (e.g. one-day event: start 2026-12-03, end_exclusive 2026-12-04).
- Use database constraints for unique normalized email and membership.
- Never cascade-delete shared event history unexpectedly; use soft delete/tombstones and explicit retention cleanup. Tombstones are kept for at least 90 days (configurable); a client whose cursor is older than the retention window must do a full resync.
