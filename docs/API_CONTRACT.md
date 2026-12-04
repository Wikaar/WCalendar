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
Online-only: these endpoints take no `Idempotency-Key` or `If-Match`; membership changes reach devices through the sync feed (D15).
Errors: `EMAIL_NOT_VERIFIED` 403, `ALREADY_MEMBER` 409, `TOO_MANY_MEMBERS` 409 (50 members and pending invitations), `INVITATION_EXPIRED` 410, `OWNER_ROLE` / `OWNER_CANNOT_LEAVE` 409.
Invitations live 14 days; inviting the same email again renews the pending invitation.
- `GET /calendars/{id}/invitations` (owner only) — pending invitations
- `POST /calendars/{id}/invitations` `{ email, role }` (owner only; inviter's email must be verified)
- `GET /calendars/{id}/members`
- `PATCH /calendars/{id}/members/{userId}` `{ role }` (owner only)
- `GET /invitations` — pending invitations to the signed-in user's verified email
- `POST /invitations/{id}/accept`
- `POST /invitations/{id}/decline`
- `DELETE /calendars/{id}/members/{userId}` (owner removes a member, or a member leaves)
- `DELETE /calendars/{id}/invitations/{invitationId}`

## Import / Export
ICS import (with preview) and export run on the device, without the server (D15); the planned `POST /imports/ics`, `POST /imports/{jobId}/commit` and `GET /calendars/{id}/export.ics` are not implemented.

Google Calendar one-time import (needs `Google:ClientId` / `Google:ClientSecret`, otherwise `501 GOOGLE_NOT_CONFIGURED`):
- `GET /imports/google/status` → `{ configured, connected }`
- `POST /imports/google/connect` → `{ authUrl }` (open in a browser; read-only scope)
- `GET /imports/google/callback?code=&state=` (unauthenticated, Google redirects here: `{PublicBaseUrl}/api/v1/imports/google/callback`) → HTML page
- `GET /imports/google/calendars` → `[{ id, summary, primary, backgroundColor, timeZone }]` (`409 GOOGLE_NOT_CONNECTED` after the 1-hour access expires)
- `POST /imports/google/jobs` `{ sourceCalendarIds, targetCalendarId, rangeStart?, rangeEnd? }` → job (runs synchronously, ≤ 20 000 events). If the import stops (`IMPORT_TOO_LARGE`, `GOOGLE_NOT_CONNECTED`, `GOOGLE_UNAVAILABLE`), the request fails with that error; the job is kept as `FAILED`, and calendars already copied stay (importing again updates them)
- `GET /imports/{jobId}` → `{ id, provider, status, targetCalendarId, sourceCalendarName, startedAt, completedAt, summary: { created, updated, deleted, skipped, warnings } }`

## Sync
Sync is row-level: the client creates ids (UUID) for new rows and sends each changed row with its current fields. Entity types: `calendar`, `calendarMember` (read-only through sync), `category`, `event`, `exclusion`, `task`. Deleted rows stay as tombstones `{ "id", "version", "deletedAt", "deleted": true }`.

- `GET /sync/changes?afterCursor=&limit=` → `{ changes: [{ cursor, entityType, entityId, operation: "UPSERT"|"DELETE", entity }], nextCursor, hasMore }` for the user's USER scope (categories, tasks, own memberships) and every calendar the user is a member of. One entry per entity with its current state; `entity` is null for DELETE, except for `calendarMember`, which carries the membership so the client knows which calendar it lost. `410 CURSOR_EXPIRED` when `afterCursor` is older than retention (`Sync:RetentionDays`, 90): the client downloads a snapshot.
- `GET /sync/snapshot?pageToken=&limit=` → `{ items: [{ entityType, entity }], cursor, nextPageToken }`: every live row the user can see, at most 500 per page. Continue from `cursor` with `/sync/changes` after the last page.
- `GET /sync/calendars/{id}/snapshot?pageToken=&limit=` — the same for one calendar (after gaining access to it).
- `POST /sync/mutations` `{ mutations: [{ clientMutationId, entityType, entityId, operation: "CREATE"|"UPDATE"|"DELETE", baseVersion?, payload? }] }`, at most 100 per batch. Each mutation runs in its own transaction and gets its own result `{ clientMutationId, entityId, status, entity?, current?, error? }`:
  - `applied` — `entity` is the new state (a tombstone after DELETE); `duplicate` — this `clientMutationId` was applied before, the stored result is returned;
  - `conflict` — `current` is the server state: `baseVersion` is old, the row was deleted (tombstone), a CREATE id already exists, or the exclusion/override for that instance already exists;
  - `forbidden` (role too low, or someone else's PRIVATE event), `notFound`, `invalid` (with `error.code` and `error.errors`).
  Deleting a deleted row is `applied`. A task linked to a calendar the user cannot see is stored without the link. Deleting a category through sync only deletes the category (events keep their copied category name and colour).
- `WS /api/v1/realtime?access_token=<jwt>` (browsers cannot set headers on WebSockets). Server messages: `{ "type":"hello", "cursor":12345 }` on connect, `{ "type":"entity.changed", "cursor":12346, "entityType":"event", "entityId":"..." }` for changes the user can see. The client sends `ping` and gets `pong`. Messages are hints only; the client fetches data through `/sync/changes`.

## Limits
`429 Too Many Requests` with `Retry-After`: sign-in, registration, password reset and the Google callback per IP; every signed-in request per user; invitation emails per user (D16).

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
