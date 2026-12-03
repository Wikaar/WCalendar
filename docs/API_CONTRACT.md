# WCalendar — Initial API Contract

Base path: `/api/v1`. JSON over HTTPS. All timestamps ISO 8601 (UTC instants end in `Z`; all-day dates are `YYYY-MM-DD`). Authenticated endpoints require `Authorization: Bearer <access-token>`.

## Common rules for mutations

These apply to **every** create/update/delete of a synced entity (calendars, members, categories, events, exclusions, tasks), whether sent directly or through `POST /sync/mutations`:

- `clientMutationId` (UUID, client-generated) is required. The server stores it in `SyncMutation`; a repeated request with the same id returns the stored result and does not apply the change again. Sent as the `Idempotency-Key` header on REST calls or as a field in sync batches.
- `baseVersion` is required on update and delete. Sent as `If-Match: "<version>"` on REST calls or as a field in sync batches. If it does not equal the current server version the server returns `409 VERSION_CONFLICT` with the current entity.
- Successful responses return the canonical entity including its new `version`.

## Health
- `GET /health/live` — process is up (no dependencies checked).
- `GET /health/ready` — database reachable and migrations applied.

## Authentication
- `POST /auth/register` `{ email, password, displayName }`
- `POST /auth/verify-email` `{ token }`
- `POST /auth/login` `{ email, password, deviceName }`
- `POST /auth/refresh` `{ refreshToken }`
- `POST /auth/logout` `{ refreshToken }`
- `POST /auth/password/forgot` `{ email }`
- `POST /auth/password/reset` `{ token, newPassword }`
- `GET /auth/sessions`
- `DELETE /auth/sessions/{sessionId}`

## Calendars
- `GET /calendars`
- `POST /calendars` `{ name, colorHex, timezone? }`
- `GET /calendars/{id}`
- `PATCH /calendars/{id}`
- `DELETE /calendars/{id}` (archive by default; `?permanent=true` is owner-only and requires the calendar to be archived first)

## Categories
- `GET /categories`
- `POST /categories` `{ name, colorHex, iconKey?, sortOrder? }`
- `PATCH /categories/{id}`
- `DELETE /categories/{id}` (events keep their snapshot name/color; `category_id` becomes null)
- `POST /categories/reorder` `{ items: [{ id, baseVersion, sortOrder }] }`

## Events
- `GET /events?calendarIds=&from=&to=` — returns series masters intersecting the range, overrides and exclusions; the client expands instances.
- `POST /events`
- `GET /events/{id}`
- `PATCH /events/{id}?scope=series|instance|following&instanceKey=` — `instance` creates or updates an override row; `following` splits the series.
- `DELETE /events/{id}?scope=series|instance|following&instanceKey=` — `instance` creates an `EventExclusion`.
- `POST /events/{id}/duplicate`

Event payload fields: `title`, `calendarId`, `categoryId`, `startAt`, `endAt`, `timezoneId`, `isAllDay`, `startDate`, `endDateExclusive`, `location`, `description`, `url`, `recurrenceRule`, `reminders` (full list, replaces existing), `colorOverrideHex`, `status`, `visibility`.

Response adds: `id`, `version`, `seriesEventId`, `originalInstanceKey`, `categoryName`, `categoryColorHex`, `createdByUserId`, `updatedByUserId`, `createdAt`, `updatedAt`.

## Tasks
- `GET /tasks?status=&from=&to=`
- `POST /tasks`
- `PATCH /tasks/{id}`
- `DELETE /tasks/{id}`
- `POST /tasks/{id}/complete`
- `POST /tasks/{id}/convert-to-event` `{ calendarId, startAt, endAt, timezoneId }`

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
