# WCalendar — Architecture

## 1. System overview

```text
Flutter clients (Android / Windows / Web)
  ├─ Presentation (screens, widgets, design system)
  ├─ Application (use cases, validation, orchestration)
  ├─ Domain (entities, policies, recurrence, permissions)
  ├─ Data (Drift local DB, repositories, outbox)
  ├─ Sync engine (REST delta sync + WebSocket invalidation)
  └─ Platform adapters (notifications, Android widgets, file picker)

Self-hosted deployment
  ├─ Reverse proxy (Caddy or Traefik; HTTPS)
  ├─ WCalendar API (ASP.NET Core)
  ├─ PostgreSQL
  ├─ Background worker (reminders, invitations, import jobs)
  └─ Optional SMTP relay (verification and password reset)
```

## 2. Client architecture

Use feature-first clean architecture:
- `core/`: networking, errors, auth session, theme, localization, database, sync.
- `features/calendar/`: day/week/month/year.
- `features/events/`: event CRUD, recurrence, details.
- `features/tasks/`
- `features/reminders/`
- `features/calendars/`
- `features/sharing/`
- `features/import_export/`
- `features/settings/`
- `features/auth/`

Each feature separates `presentation`, `application`, `domain`, and `data` where complexity warrants it. Avoid empty abstractions and premature generic frameworks.

## 3. Backend modules

- Identity: registration, verification, login, refresh, reset, sessions.
- Users: profile and preferences.
- Calendars: ownership, visibility, archive.
- Events: CRUD, recurrence, exceptions, versioning.
- Categories: user-defined color labels.
- Tasks: lightweight task records.
- Reminders: scheduling and delivery jobs.
- Sharing: invitations, roles, membership.
- Sync: delta cursor, mutation idempotency, WebSocket notifications.
- ImportExport: ICS parser/generator, Google OAuth import jobs.
- Admin: health, readiness, backup guidance.

## 4. Sync design

Local-first write flow:
1. Validate command in client.
2. Commit local entity change and outbox mutation in one SQLite transaction.
3. Update UI immediately.
4. Sync worker sends mutation with `clientMutationId`, `baseVersion`, and payload.
5. Server checks permission and idempotency.
6. Server stores authoritative version and returns canonical entity.
7. Client reconciles local row and marks outbox item complete.
8. Server publishes `entity.changed` notification.
9. Other clients fetch changes after their last cursor.

### Change feed scopes
Each change is written once to the feed with a scope: `USER` (personal entities) or `CALENDAR` (everything inside a calendar). A client's feed is the union of its own USER scope and every calendar it is currently a member of, so shared-calendar changes reach all members without per-recipient fan-out. Gaining access to a calendar triggers a paged snapshot of that calendar; losing access triggers a local purge. See `DATA_MODEL.md` → SyncChange.

Do not send full database snapshots. Use cursor-based deltas and pagination.

### Conflict policy
- Server stores monotonically increasing entity version.
- If `baseVersion` is stale, return HTTP 409 with current server entity and conflict metadata.
- Client compares changed fields. If non-overlapping, offer safe merge; if overlapping, show a conflict dialog.
- Deletion is a tombstone until all active sync windows have passed retention.
- Idempotency key prevents duplicate creation after retries.

### Google Calendar backend
Instead of the WCalendar server a device can sync with the user's Google Calendar (`GoogleSyncEngine`, same outbox and conflict list; see `DECISIONS.md` D19).

## 5. Time and recurrence

- Store timed events as UTC start/end plus IANA timezone identifier.
- Preserve original local wall-clock time for recurring series.
- All-day events use local dates with exclusive end date.
- Use RFC 5545-compatible RRULE subset initially: DAILY, WEEKLY, MONTHLY, YEARLY, INTERVAL, BYDAY, COUNT, UNTIL.
- Overrides are Event rows linked by `series_event_id` + `original_instance_key`; deleted instances are `EventExclusion` rows. See `DATA_MODEL.md` → Recurrence.
- Test DST gaps and overlaps (spring-forward and fall-back).

## 6. Security

- HTTPS required outside local development.
- Password hashing: Argon2id.
- Access tokens short-lived; refresh tokens rotated and stored hashed.
- Rate-limit login, registration, password reset, and invitation endpoints.
- Enforce calendar membership permissions server-side.
- Validate uploaded ICS size and content; reject dangerous embedded content.
- Secrets only via environment variables/secret store.
- CORS allowlist configured by deployment owner.
- No default public admin credentials.

## 7. Deployment

Docker Compose services:
- `api`
- `worker` — in the MVP the background jobs (reminders, invitations, imports) run as hosted services inside the `api` process; there is no separate container. Split into a `worker` service only when load requires it.
- `db`
- `caddy` (optional profile)
Persistent volume for PostgreSQL. Provide health checks (`/api/v1/health/live`, `/api/v1/health/ready`), migrations applied on API start (opt-out via config), backup/restore scripts, and versioned images. Compose files live in `infra/`.
