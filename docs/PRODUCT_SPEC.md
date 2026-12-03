# WCalendar — Product Requirements Specification

## 1. Product summary

WCalendar is a cross-platform personal and family calendar for Android, Windows, and Web. Users sign in with one email account. Events created or edited on any device synchronize through a self-hosted server. The primary view is an hourly schedule with color-coded event blocks.

## 2. Goals

- Make it immediately obvious what is happening and when.
- Make day and week planning fast on touch and desktop input.
- Keep the same calendars and events consistent across devices.
- Remain useful without an internet connection.
- Allow users to host their own service and retain control over their data.
- Support personal calendars and shared family calendars.

## 3. Non-goals for MVP

- Public social network or event discovery.
- Payments, subscriptions, ads.
- Full two-way Google Calendar synchronization.
- Enterprise resource scheduling.
- Complex project management, kanban, or time tracking.
- End-to-end encrypted shared calendars in the first release (design for future encryption, but do not claim it).

## 4. Personas and primary use cases

### Personal user
Creates appointments, work blocks, reminders, and recurring events from phone or PC.

### Family organizer
Creates a shared family calendar, invites family members, and chooses whether each member can view or edit.

### Self-hosting administrator
Deploys the server with Docker Compose, configures domain/HTTPS, backups, and updates.

## 5. Functional requirements

### 5.1 Account and authentication
- Register using email and password.
- Verify email before enabling invitations and account recovery.
- Sign in, sign out, refresh session, change password.
- Password reset via expiring, single-use token.
- Revoke active sessions/devices.
- Optional display name and avatar.
- Never store plaintext passwords or refresh tokens.

### 5.2 Calendar management
- Create, rename, recolor, archive, and delete calendars.
- Calendar visibility toggle.
- Default calendars: Personal.
- Optional seeded categories: Work, Personal, Family, Health, Sport, Leisure, Meeting, Important (colors in `design/tokens.json`).
- A calendar and an event category are separate concepts: calendar controls ownership/sharing; category controls visual classification.

### 5.3 Event management
Each event supports:
- Title (required).
- Start and end.
- Timezone.
- All-day toggle.
- Calendar.
- Category/color.
- Optional location and description.
- Optional URL.
- Reminder(s).
- Recurrence rule.
- Visibility (default/private/shared according to calendar permissions).
- Created/updated metadata.
- Event status: confirmed, tentative, cancelled.

Interactions:
- Create by tapping/clicking an empty time slot.
- Drag an event to move it (desktop and supported touch devices).
- Resize event edges to change duration.
- Open event detail by selecting the event block.
- Duplicate event.
- Delete with confirmation; recurring event deletion offers this event / this and following / entire series.
- Detect overlaps and render events side-by-side without hiding either event.
- Support 15-, 30-, and 60-minute grid intervals; default 30-minute visible grid with hour labels.
- Drag, resize and slot creation snap to 15 minutes by default (configurable 5/15/30/60). Snap step and visible grid are separate settings.

### 5.4 Calendar views
- Day: vertical hourly timeline.
- Week: seven day columns with shared vertical time axis.
- Month: month grid with compact event bars/dots; selecting a day opens day view.
- Year: 12-month overview and date navigation.
- Today button.
- Previous/next navigation.
- Date picker.
- Configurable week start (Monday/Sunday).
- Configurable visible hours and default scroll position.
- Current-time indicator on day/week views.

### 5.5 Color categories
- Each category has a name, color, and optional icon.
- Users can create, edit, reorder, and delete categories. Categories are synced between devices and versioned like other entities.
- Events can inherit category color or use a custom override.
- Color must not be the only information cue: show title, time, and optional icon.
- Provide accessible text contrast and a non-color indicator for category identity.

### 5.6 Tasks
- Lightweight task list with title, due date/time, completion, priority, and optional calendar association.
- Tasks can be converted into scheduled events.
- MVP tasks are simple; no subtasks or dependencies required.

### 5.7 Reminders and notifications
- Multiple reminders per event (e.g. at time, 5 minutes, 15 minutes, 1 day before).
- Local notifications on Android.
- Web/Windows notifications where platform permission is granted.
- Reminder delivery must account for timezone and recurring-event instances.
- Notification preferences per device.

### 5.8 Family/shared calendars
- Create shared calendar and invite existing WCalendar users by email.
- Roles: Owner, Editor, Viewer.
- Owner can manage membership and delete/archive calendar.
- Editor can create/update/delete events.
- Viewer can read events only.
- Invitation expires and can be revoked.
- Membership changes are enforced by backend authorization on every request.
- Show shared calendar owner and members in calendar settings.

### 5.9 Import/export
- Import ICS files.
- Export a calendar or selected date range to ICS.
- Import Google Calendar through OAuth using Google Calendar API read scope initially.
- Preview import before committing; report skipped/invalid items.
- Map source calendar colors/categories where possible.
- Avoid duplicate imports using provider event IDs and import batch IDs.
- Do not claim ongoing Google sync in MVP.

### 5.10 Android home-screen widgets
- At minimum: agenda widget (next events) and compact month widget.
- Widget tap opens relevant date/event in app.
- Widget updates after sync and local event edits.
- Respect calendar visibility and widget-specific calendar filters.
- Provide light/dark/system appearance.

### 5.10a In-app updates (Android, Windows)
- Settings → Updates shows the installed version and a "Check for updates" button.
- Optional automatic check on app start (setting, default on; it contacts GitHub).
- If a newer release exists: show version and release notes; "Update" downloads, verifies and installs it. User data is preserved.
- Web clients update with the server deployment. Details: `docs/RELEASING.md`.

### 5.11 Offline mode and synchronization
- All reads come from local database first.
- Mutations are written locally and added to an outbox.
- Sync worker sends queued mutations when connectivity returns.
- Server broadcasts change notifications over WebSocket; clients then fetch authoritative deltas.
- Use cursor-based incremental sync.
- Idempotency key on every mutation.
- Conflicts are detected using entity version/ETag. For ordinary event edits, present a conflict resolution UI if both sides changed the same fields.
- Never silently drop local changes.
- Display sync state: Synced, Syncing, Offline, Needs attention.

## 6. Non-functional requirements

- Accessibility: keyboard navigation, screen-reader labels, scalable text, WCAG AA contrast target.
- Performance: day view should remain smooth with at least 500 visible events in a loaded range.
- Reliability: local edits survive app restart and device reboot.
- Security: HTTPS in production; secure token storage; rate limiting; audit log for membership changes.
- Privacy: self-hosted deployment; no telemetry by default. Optional anonymous diagnostics must be opt-in.
- Localization: Russian first; architecture ready for German and English.
- Time correctness: DST transitions and timezone changes must be covered by tests.
- Backups: documented PostgreSQL backup and restore.
- Observability: structured server logs, health endpoint, metrics endpoint protected for admin use.

## 7. MVP release scope

Must ship:
- Email registration/login.
- Self-hosted backend and Docker deployment.
- Local-first day/week/month views.
- Calendar and category management.
- Event CRUD, recurring events, reminders.
- Offline outbox and sync.
- Family calendar roles and invitations.
- ICS import/export.
- Google Calendar one-way import.
- Android agenda and month widgets.
- Dark/light themes.
- Windows and Web builds.

Can ship after MVP:
- Two-way Google synchronization.
- CalDAV support.
- Shared task lists.
- End-to-end encryption.
- Advanced analytics and availability scheduling.
