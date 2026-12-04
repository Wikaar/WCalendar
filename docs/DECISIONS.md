# Architecture decisions

Short records of decisions taken during implementation. Newest last.

## D1 — .NET 10 (LTS) for the server — Phase 0
.NET 11 is available but is a short-term-support release. A self-hosted product benefits from the 3-year LTS window. EF Core 10 + Npgsql 10. SDK pinned in `apps/server/global.json` (roll forward within 10.0 feature bands).

## D2 — Tests use xUnit v3 on Microsoft.Testing.Platform — Phase 0
The .NET 10 SDK no longer runs VSTest-based test projects through `dotnet test` with MTP-based frameworks; `global.json` opts into Microsoft.Testing.Platform. Tests needing PostgreSQL run when `WCAL_TEST_DATABASE` is set (CI provides a service container) and are skipped otherwise.

## D3 — Migrations applied on API start, configurable — Phase 0
`Database:MigrateOnStartup` (default `true`) keeps single-instance self-hosting simple. Operators running several API replicas set it to `false` and run migrations as a separate step. Schema `wcal`, history table `wcal.__ef_migrations_history`.

## D4 — Container health check without curl — Phase 0
The ASP.NET runtime image has no curl/wget. The API binary accepts `--healthcheck [url]` and exits 0/1, used by the Dockerfile `HEALTHCHECK` and Compose.

## D5 — Flutter 3.50 with `material_ui` — Phase 0
Since Flutter 3.47 the Material library is the separate `material_ui` package (and Cupertino is `cupertino_ui`). The client imports `package:material_ui/material_ui.dart`, not `package:flutter/material.dart`. Localization uses `GlobalMaterialLocalizations.delegates` from `material_ui`, which also registers Widgets/Cupertino delegates.

## D6 — Flutter web is fully self-hosted — Phase 0
By default Flutter web downloads CanvasKit from `www.gstatic.com`, which breaks offline use and the "no third-party requests" privacy requirement. Web builds use `--no-web-resources-cdn`. Phase 1 must also bundle Inter and configure font fallback so no font is fetched from Google at runtime (verify with a network log).

## D7 — Localization — Phase 0
`flutter gen-l10n` with `app_ru.arb` as template, output to `lib/l10n/generated/` (generated at build time, not committed). German/English are added by creating `app_de.arb`/`app_en.arb` and extending `supportedLocales` (automatic). The locale is fixed to Russian until the language setting is implemented (Phase 1 settings).

## D8 — Android SDK not available in the authoring environment — Phase 0
Android and Windows builds are verified in CI (`android` and `windows` jobs), not locally.

## D9 — In-app updates from GitHub Releases — Phase 0
Requested by the product owner. Release = tag `vX.Y.Z`; `release.yml` publishes a signed APK and an Inno Setup installer. The client checks `releases/latest` of the repository passed via `--dart-define=WCAL_UPDATE_REPO` (no hard-coded URL; dev builds have updates disabled). Downloads are verified by size and the SHA-256 digest GitHub publishes. Android installs via `ACTION_VIEW` + FileProvider (`REQUEST_INSTALL_PACKAGES`); only files from the app's own `cache/updates` may be installed. Windows installs per user (no UAC), so a silent installer replaces the running app. Automatic check on start is a user setting (default on) because it contacts GitHub — this is the one documented exception to "no third-party requests by default". Android `applicationId` is `io.github.wikaar.wcalendar` and must never change.

## D10 — Design system implementation — Phase 1
- Tokens live in `apps/client/lib/core/theme/tokens.dart`; `test/core/theme/tokens_test.dart` compares them with `design/tokens.json`, so the two cannot drift (single palette rule).
- Semantic colors without a token (danger, success, warning) are taken from category colors (Important, Personal, Meeting) and contrast-adjusted to 4.5:1; no extra palette.
- Category stripes are contrast-adjusted to 3:1 on the current surface (`CategoryColors.stripe`), which also applies to future custom colors.
- Inter (Regular/Medium/SemiBold/Bold, OFL) is bundled in `assets/fonts/inter`; tests load it via `test/flutter_test_config.dart`, so widget and golden tests use production text metrics.
- Golden tests (`test/goldens`) allow 0.5 % differing pixels to absorb anti-aliasing differences between machines. Regenerate with `flutter test --update-goldens test/goldens` after intended visual changes.
- Control height: 48 px on Android, 40 px on desktop/web (design system).
- Compact layout navigation is Day / Week / Month / Tasks / More (UX spec); Reminders, Shared calendars and Settings are under More.
- Calendar keyboard shortcuts on desktop: ←/→ period, T today, D/W/M/Y view.

## D11 — Local calendar data and time handling — Phase 2
- Local storage is Drift over SQLite (native on Android/Windows; on the web `sqlite3.wasm` + `drift_worker.js`, committed in `apps/client/web/` and pinned to sqlite3 3.9.2 / drift 2.35.4, so nothing is fetched from a CDN). Every table carries the sync columns (`version`, `deleted_at`, `is_dirty`) so Phase 4 sync can start from the existing rows; deletes are tombstones.
- The UI works with naive wall values (`DateTime.utc(...)` used as "date + time on the clock", no zone). `ZoneConverter` converts them to instants in the display zone (device zone via `flutter_timezone`). Timed events store UTC instants plus `timezone_id`; all-day events store ISO dates with an exclusive end; reminders and recurrence are evaluated in the event's zone, so DST shifts keep wall times.
- Recurrence: the RRULE subset DAILY/WEEKLY/MONTHLY/YEARLY with INTERVAL, BYDAY (weekly), COUNT or UNTIL. Monthly/yearly rules skip months without the start day (31st, 29 February), as RFC 5545 does. The series start is always the first instance.
- Edit scopes: "this event" writes an override row (or an exclusion when deleting); "this and following" ends the series (COUNT split or UNTIL just before the split) and starts a new one, moving later overrides only when timing is unchanged; "all events" edits the master and drops overrides/exclusions when the timing or rule changed (their instance keys would no longer match).
- Drag/resize of a recurring instance moves that instance only (override); the scope dialog is only shown in the editor. This keeps a slip of the mouse from rewriting a whole series.
- Undo: each mutation records the previous rows in a `Journal` and returns an undo action that writes them back (creations are undone as tombstones). Shown as a snackbar "Отменить".
- Riverpod 3 pauses stream providers nobody listens to; one-shot reads therefore query the repository (`calendars()`), not `provider.future`.

## D12 — Local reminders — Phase 2
- Android/Windows: `flutter_local_notifications` with `zonedSchedule`. The schedule is rebuilt (cancel all, schedule again) on every data change and on start, for the next 30 days and at most 100 notifications (Android caps pending alarms per app). Android uses exact alarms when allowed (`USE_EXACT_ALARM` on 13+, `SCHEDULE_EXACT_ALARM` before), otherwise inexact; notification permission is requested only when the user first saves an event with a reminder.
- All-day events remind relative to 09:00 of their first day.
- Web: browser notifications only while a WCalendar tab is open (a timer checks every 20 s); there is no push server before Phase 4+. The Reminders screen says so.
- "Notifications on this device" is a device setting (not synced).

## D13 — Server identity and API — Phase 3
- Passwords: Argon2id (19 MiB, 2 iterations, 1 lane; PHC string), 8–128 characters. Unknown emails are checked against a dummy hash so login timing does not reveal accounts.
- Access tokens: JWT HS256, 15 minutes, claims `sub`, `sid`, `email`, `name`; signing key from `Jwt:SigningKey` (≥ 32 bytes, checked at start). Revoking a session stops refreshes immediately; an access token already issued stays valid until it expires (≤ 15 min) — accepted for the MVP.
- Refresh tokens: opaque, only the SHA-256 hash is stored, 60 days, rotated on every refresh. A rotated token presented again revokes the session chain (theft detection).
- Email links point to `{PublicBaseUrl}/verify-email` and `/reset-password`. The client routes `/verify-email` and `/reset-password` (Phase 4) need the web client served at `PublicBaseUrl` (Caddy, `infra/web`). Without `Smtp:Host` emails are not sent; `Smtp:LogLinks=true` logs them for local development only.
- Registration answers `409 EMAIL_TAKEN` for a registered email: the account-enumeration risk is accepted for a clearer sign-up; forgot-password never reveals it. Auth endpoints are rate-limited per IP; behind Caddy set `ForwardedHeaders:Enabled`.
- Idempotency: every mutation stores its result in `sync_mutations` in the same transaction, so a retried request returns the original response. `If-Match` versions protect against lost updates; conflicts return the current entity.
- Authorization reads only `calendar_members`: no membership → 404 (the calendar's existence is not revealed), lower role → 403.
- Database naming is snake_case, mapped explicitly in `WCalendarDbContext` (not with a naming-convention package) so the EF migrations history table keeps its standard columns and existing databases keep migrating.
- Recurrence expansion is ported to C# (`Events/Recurrence.cs`) with the same rules and instance keys as the client (D11), so both sides agree on which instance an override or exclusion refers to.
- Calendar sharing (invitations) is not exposed yet; memberships for the role tests are created directly. Invitations come with Phase 5.


## D14 — Offline-first sync — Phase 4
- Sync is row-level, not command-level: the client owns ids, sends the whole row with `baseVersion`, and the server answers per row (`applied`, `duplicate`, `conflict`, …). Recurrence scopes ("this and following") are resolved on the client into plain row changes, so the server never has to replay client logic.
- Outbox: SQLite triggers on calendars, categories, events, exclusions and tasks add a row to `outbox` whenever the app writes a dirty row (`is_dirty = 1`). Rows written from server data are clean and are not queued, so there is no feedback loop. Queued entries of one entity are coalesced until sent; the `clientMutationId` is assigned on the first send and kept across retries and restarts, so a lost response is never applied twice.
- Change feed: `SaveChanges` writes a `sync_changes` row per changed entity and scope in the same transaction, under a transaction-level advisory lock so cursors become visible in order and no change is skipped by a reader. Scopes: calendars, members, events and exclusions → CALENDAR; categories, tasks and own memberships → USER (tasks are personal even when linked to a shared calendar).
- Retention: after `Sync:RetentionDays` (90) feed rows and idempotency records are purged and older cursors get `410 CURSOR_EXPIRED`. Tombstoned entity rows are kept, so a long-offline device still learns about deletions from the snapshot.
- Conflicts: a local row with unsent changes is never overwritten by pull. A version conflict or a deletion on the server becomes a `sync_conflicts` row; the user keeps their version (sent again on top of the server version, or recreated as a copy if deleted) or takes the server's. Changes the server rejects (forbidden, invalid) appear in the same list. Duplicate exclusions of one instance are merged silently.
- Realtime: one WebSocket per device, authenticated with the access token in the query string; the broadcaster polls `sync_changes` once a second and sends hints only. The client also syncs 2 s after local changes, every 5 minutes and on reconnect.
- Linking a device: if it has its own data, the user chooses "merge" (the local default calendar and categories are mapped onto the account's, everything else is uploaded) or "replace". Signing out deletes the account's data from the device and starts again with a fresh local calendar.
- Session tokens are stored in SharedPreferences (`account.session`). Platform secure storage is deferred to Phase 6.
- Editors cannot change someone else's PRIVATE event through sync (the server returns `forbidden`), matching the REST API.


## D15 — Sharing, imports and widgets — Phase 5
- Invitations are addressed to an email; only a signed-in user whose email is verified and equal to the invited one sees and accepts them. The email carries no token, only a link to `{PublicBaseUrl}/shared`, so a forwarded email grants nothing. Inviting requires a verified email too. Invitations expire after 14 days; a calendar has at most 50 members plus pending invitations.
- Sharing endpoints are online-only (no outbox, no `Idempotency-Key`): they are rare, need an answer from the server, and are naturally idempotent (accepting twice is fine). Accepting creates or revives the membership; devices then get the calendar through the sync feed (D14). The owner cannot leave or be demoted; ownership transfer is out of scope.
- ICS import/export runs on the device, not on the server as the contract first planned: it works offline and signed out, and imported rows are ordinary local changes that sync like edits. Event ids are derived from the calendar and the ICS UID (UUID v5), so importing the same file again updates instead of duplicating. Unsupported RRULE parts import a single event with a warning; RDATE is ignored with a warning; VTIMEZONE blocks are not read — TZID must be an IANA or Windows zone name, otherwise the event uses the device zone. Export writes IANA TZIDs without VTIMEZONE, which Google, Apple and Outlook accept.
- Google import runs on the server with the read-only scope and `access_type=online`: no refresh token is stored, the access token lives one hour and is used only for the import. The job runs synchronously within the request (≤ 20 000 events). `imported_event_sources` remembers which Google event became which WCalendar event, so a repeated import updates, and events deleted in Google are deleted here. Cancelled instances become exclusions, moved instances overrides.
- Android widgets do not read the database: the app renders the next 14 days and the month grid into plain JSON (`lib/features/home_widgets`) and sends it over the `wcalendar/widgets` channel after every change and at midnight; the widgets only lay it out and hide past days. A widget therefore shows the state of the last app run; tapping a day opens it in the app.

## D16 — Release hardening — Phase 6
- Tokens: the account session (server, user) stays in SharedPreferences, the tokens move to `flutter_secure_storage` (Android Keystore, Windows Credential Manager, WebCrypto on web). They are read once at start, so the account controller stays synchronous. Sessions saved by older versions are migrated on first start. Without platform storage the tokens live in memory and the user signs in again after a restart.
- Rate limits (per fixed window): sign-in/registration/reset and the Google callback per IP (`RateLimiting:AuthPerMinute`, 10/min); every signed-in request per user (`ApiPerMinute`, 600/min); invitation emails per user (`InvitationsPerHour`, 30/h). Rejections are `429` with `Retry-After`.
- Headers: the API sets `nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer` and `Cache-Control: no-store`; Caddy adds HSTS, a strict CSP (`'self'` only, `'wasm-unsafe-eval'` for the Flutter engine, `connect-src https: wss:` so the web client can reach another server) and `Permissions-Policy`.
- DST: an ambiguous wall time (clocks going back) resolves to its first occurrence and a time in a spring gap moves forward, on client and server alike; the same cases are tested on both sides so instance keys agree. Before 0.6 the client took the second occurrence.
- Accessibility: every main screen is tested for labelled tap targets, WCAG AA text contrast (muted text darkened to ≥ 4.5:1) and, on phones, 48 px targets. Timeline event blocks are exempt from the size rule (their height is their duration); free-slot tapping is hidden from screen readers, which use "Создать событие". The mini month is one Tab stop moved with arrow keys.
- Backups: `infra/backup.sh` (pg_dump custom format, checked with pg_restore, rotation) and `restore.sh` (recreates the database); CI runs `test-backup-restore.sh`, which wipes the volume and restores. The scripts read `.env` without executing it.
- Distribution: releases push `ghcr.io/<owner>/wcalendar-api:<version>` and attach `wcalendar-server-<version>.tar.gz` (compose without build, Caddyfile, scripts, setup guide).

## D19 — Google Calendar as a sync backend ("Sign in with Google")
- A second way to sign in: the device syncs straight with the user's Google Calendar, no WCalendar server. The local database, the outbox triggers, conflicts and the whole UI are shared; only the backend differs. `SyncBackend` (meta, sync, hasLocalData, link, resolve) is implemented by `SyncEngine` (server) and `GoogleSyncEngine`. `AccountSession.provider` (`server`/`google`, sessions saved before default to `server`) picks the engine. In Google mode there is no realtime channel: sync on start, 2 s after local changes and every 5 minutes; `AccountController.api` is null (sharing, invitations and the server Google import are hidden).
- OAuth: installed-app flow with PKCE and a loopback redirect (`http://127.0.0.1:<random port>`, `dart:io` `HttpServer`), `access_type=offline`, `prompt=consent`, scopes `openid email profile https://www.googleapis.com/auth/calendar`; no new packages (http, url_launcher, crypto). The client id and secret of a "Desktop app" client come from `--dart-define=WCAL_GOOGLE_CLIENT_ID/SECRET` (GitHub Secrets in `release.yml`); without them, and on the web (no loopback, conditional import), the button is hidden. Google tokens use the same `TokenVault` and `AuthTokens` format; `invalid_grant` becomes a 401 ("sign in again"). Sign-out revokes the grant. Setup: `docs/GOOGLE_SIGN_IN.md`.
- Mapping: calendars = `calendarList` (owner → OWNER, writer → EDITOR, reader → VIEWER, freeBusyReader skipped); the device's default calendar becomes the primary one (keeping its local name). Events: summary, description, location, start/end (`dateTime` + `timeZone`, or `date`), recurrence (RRULE + EXDATE from exclusions; EXDATE written with TZID and wall time), popup reminders (at most 5; `useDefault` reads the calendar's defaults), status, visibility. Category, color override and URL live in `extendedProperties.private` (`wcCategoryId/Name/Color`, `wcColor`, `wcUrl`, `wcStatus` for CANCELLED); `colorId` is the nearest Google color, and the `colorId` WCalendar set is remembered (`wcColorId`) so a color picked in Google wins. Changed instances are events with `recurringEventId` + `originalStartTime` → overrides keyed like `instanceKeyFor`; instance ids for PATCH are `<master>_YYYYMMDDTHHMMSSZ` / `<master>_YYYYMMDD`. Cancelled instances and EXDATE become exclusions. A series outside the supported RRULE subset is shown as one event and its recurrence is never sent back (flag in `google_links`). Categories and tasks stay on the device (their outbox entries are marked clean).
- Ids: a new event's Google id is the local UUID without dashes (valid base32hex), so another device restores the same local id; 409 on insert → PATCH. Other Google ids map to a UUID v5 of calendar + id. Links live in `google_links` (entity_type, local_id, google_id, calendar_id, etag, flags), created with `CREATE TABLE IF NOT EXISTS` outside the Drift schema so the generated code is unchanged; `clearLocalData` drops it.
- Push walks the outbox in order and uses PATCH only (never PUT: attendees, conferencing and attachments set in Google survive) with `If-Match` on the stored ETag; moving to another calendar uses `events.move`. 412 → `VERSION_CONFLICT` (Google's title kept for the dialog), 404/410 → `DELETED_ON_SERVER`, 400/403 → conflict with Google's reason; 401, 429, 5xx and quota errors (403 rate-limit reasons are reported as 429) leave the outbox for a later retry.
- Pull: `events.list` with `showDeleted=true` and a `syncToken` per calendar; 410 → full reload that removes clean local rows Google no longer has. Unsent local changes win until they are pushed. A row is written only when it really changed (same ETag, or the same fields compared as JSON) — every write to a synced table schedules another sync, so writing unchanged rows would loop forever.
