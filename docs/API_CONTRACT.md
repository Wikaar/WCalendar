# WCalendar — Initial API Contract

Base path: `/api/v1`. JSON over HTTPS. All timestamps ISO 8601 (UTC instants end in `Z`; all-day dates are `YYYY-MM-DD`). Authenticated endpoints require `Authorization: Bearer <access-token>`.

## Common rules for mutations

These apply to **every** create/update/delete of a synced entity (calendars, members, categories, events, exclusions, tasks), whether sent directly or through `POST /sync/mutations`:

- `clientMutationId` (UUID, client-generated) is required. The server stores it in `SyncMutation`; a repeated request with the same id returns the stored result and does not apply the change again. Sent as the `Idempotency-Key` header on REST calls or as a field in sync batches.
- `baseVersion` is required on update and delete. Sent as `If-Match: "<version>"` on REST calls or as a field in sync batches. If it does not equal the current server version the server returns `409 VERSION_CONFLICT` with the current entity.
- Successful responses return the canonical entity including its new `version`.
- REST: a missing `Idempotency-Key` → `422 IDEMPOTENCY_KEY_REQUIRED`; the same key for a different operation → `422 IDEMPOTENCY_KEY_REUSED`; a missing `If-Match` on update/delete → `428 PRECONDITION_REQUIRED`. Failed requests are not stored, so they can be retried with the same key.
- Auth endpoints that do not require sign-in are rate-limited per IP (`429`).

## Health
- `GET /health/live` — process is up (no dependencies checked).
- `GET /health/ready` — database reachable and migrations applied.

## Authentication
- `POST /auth/register` `{ email, password, displayName, deviceName?, timezone?, locale? }` → `201` with the same body as login (the account can be used before the email is verified); `409 EMAIL_TAKEN` for a registered email. Creates the default calendar "Личный" and the default categories.
- `POST /auth/verify-email` `{ token }` (token from the emailed link `{PUBLIC_BASE_URL}/verify-email?token=…`; valid 3 days, single use)
- `POST /auth/verify-email/resend` (authenticated)
- `POST /auth/login` `{ email, password, deviceName }` → `{ accessToken, accessTokenExpiresAt, refreshToken, refreshTokenExpiresAt, user }`
- `POST /auth/refresh` `{ refreshToken }` — rotates the refresh token. Presenting an already rotated token revokes the whole session (`401 REFRESH_TOKEN_REUSED`).
- `POST /auth/logout` `{ refreshToken }`
- `POST /auth/password/forgot` `{ email }` → always `202` (does not reveal whether the email exists)
- `POST /auth/password/reset` `{ token, newPassword }` → `204`; signs out every session (link `{PUBLIC_BASE_URL}/reset-password?token=…`, valid 1 hour)
- `GET /auth/me`
- `GET /auth/sessions` (`current: true` marks the caller's session)
- `DELETE /auth/sessions/{sessionId}`

## Calendars
- `GET /calendars`
- `POST /calendars` `{ name, colorHex, timezone? }`
- `GET /calendars/{id}`
- `PATCH /calendars/{id}`
- `DELETE /calendars/{id}` (archive by default; `?permanent=true` is owner-only and requires the calendar to be archived first, `422 NOT_ARCHIVED`; the default calendar cannot be archived or deleted, `422 DEFAULT_CALENDAR`). `PATCH`/`DELETE` are owner-only.

## Categories
- `GET /categories`
- `POST /categories` `{ name, colorHex, iconKey?, sortOrder? }`
- `PATCH /categories/{id}`
- `DELETE /categories/{id}` (events keep their snapshot name/color; `category_id` becomes null)
- `POST /categories/reorder` `{ items: [{ id, baseVersion, sortOrder }] }`

## Events
- `GET /events?calendarIds=&from=&to=` — returns `{ events, exclusions }`: series masters starting before `to`, single events and overrides intersecting the range, and all overrides/exclusions of the returned masters; the client expands instances.
- `POST /events`
- `GET /events/{id}`
- `PATCH /events/{id}?scope=series|instance|following&instanceKey=` — `instance` creates or updates an override row; `following` splits the series.
- `DELETE /events/{id}?scope=series|instance|following&instanceKey=` — `instance` creates an `EventExclusion` and returns it (`200`); deleting an override row does the same for its instance; `following` returns the shortened master.
- `PATCH …?scope=following` returns `201` with the new series master. An unknown `instanceKey` → `422 INSTANCE_NOT_FOUND`. Instance keys: `yyyy-MM-ddTHH:mm:ss.fffZ` (timed) or `yyyy-MM-dd` (all-day).
- Writes need EDITOR or OWNER; an archived calendar rejects them with `422 CALENDAR_ARCHIVED`. `PRIVATE` events created by another member are returned with an empty title and no details or reminders.
- `POST /events/{id}/duplicate`

Event payload fields: `title`, `calendarId`, `categoryId`, `startAt`, `endAt`, `timezoneId`, `isAllDay`, `startDate`, `endDateExclusive`, `location`, `description`, `url`, `recurrenceRule`, `reminders` (full list, replaces existing), `colorOverrideHex`, `status`, `visibility`.

Response adds: `id`, `version`, `seriesEventId`, `originalInstanceKey`, `categoryName`, `categoryColorHex`, `createdByUserId`, `updatedByUserId`, `createdAt`, `updatedAt`.

## Tasks
- `GET /tasks?status=&from=&to=`
- `POST /tasks`
- `PATCH /tasks/{id}`
- `DELETE /tasks/{id}`
- `POST /tasks/{id}/complete` (optional body `{ completed: false }` reopens)
- `POST /tasks/{id}/convert-to-event` `{ calendarId, startAt, endAt, timezoneId, …event fields }` — title/description default to the task's; returns the event (`201`) and removes the task.

## Sharing
- `POST /calendars/{id}/invitations` `{ email, role }` (owner only; inviter's email must be verified)
- `GET /calendars/{id}/members`
- `PATCH /calendars/{id}/members/{userId}` `{ role }` (owner only)
- `GET /invitations`
- `POST /invitations/{id}/accept`
- `POST /invitations/{id}/decline`
- `DELETE /calendars/{id}/members/{userId}`
- `DELETE /calendars/{id}/invitations/{invitationId}`

## Import / Export
- `POST /imports/ics` multipart file + target calendar → creates job in `PREVIEW` state with summary
- `POST /imports/{jobId}/commit`
- `POST /imports/google/connect` returns OAuth URL
- `GET /imports/google/callback`
- `POST /imports/google/jobs` `{ sourceCalendarIds, targetCalendarId, rangeStart?, rangeEnd? }`
- `GET /imports/{jobId}`
- `GET /calendars/{id}/export.ics?from=&to=`

## Sync
- `GET /sync/changes?afterCursor=&limit=` — returns `{ changes: [...entities with operation], nextCursor, hasMore }` for the user's USER scope and every calendar the user is a member of (see `DATA_MODEL.md` → SyncChange). Returns `410 CURSOR_EXPIRED` if the cursor is older than tombstone retention; client then performs a full resync.
- `GET /sync/calendars/{id}/snapshot?pageToken=` — paged full contents of one calendar; used after gaining access to a shared calendar and for full resync.
- `POST /sync/mutations` batch of queued mutations `{ mutations: [{ clientMutationId, entityType, entityId, operation, baseVersion?, scope?, instanceKey?, payload }] }`. Each mutation gets its own result (`applied`, `duplicate`, `conflict`, `forbidden`, `invalid`); one failure does not abort the batch.
- `WS /api/v1/realtime` authenticated connection; server sends invalidation messages:
  `{ "type":"entity.changed", "cursor":12345, "entityType":"event", "entityId":"..." }`
- WebSocket messages are hints; client fetches canonical data through REST.

## Error format
```json
{
  "code": "VERSION_CONFLICT",
  "message": "This item changed on another device.",
  "traceId": "...",
  "current": { }
}
```
Use stable machine-readable `code`; localize message on client. `current` is present only on 409. Return 409 for version conflicts, 403 for permission failures, 404 for entities the user cannot see, 410 for expired sync cursors, 422 for validation, 429 for rate limits.
