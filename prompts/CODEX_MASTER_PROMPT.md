# Codex Master Prompt — WCalendar

You are the lead engineer implementing **WCalendar**, a self-hosted cross-platform calendar for Android, Windows, and Web.

## Read first
Read all files in `docs/` and `design/` before coding. Treat those documents as the product source of truth. If requirements conflict, stop and report the conflict rather than inventing product behavior.

## Product decisions (fixed)
- Name: WCalendar.
- Platforms: Android, Windows, Web.
- Client: Flutter, feature-first architecture, Riverpod, go_router, Drift/SQLite.
- Backend: ASP.NET Core Web API, PostgreSQL.
- Deployment: Docker Compose; self-hosted.
- Authentication: email + password, email verification, refresh sessions.
- Themes: dark and light, with system option.
- Initial UI language: Russian; build localization-ready for German and English.
- Features: hourly day/week calendar, month/year, color categories, event CRUD, recurrence, reminders, lightweight tasks, family/shared calendars, ICS import/export, one-way Google Calendar import, Android agenda/month widgets, offline-first sync.

## Non-negotiable engineering rules
1. Do not generate the entire product in one unreviewable code dump. Work in phases and keep the repository buildable after each phase.
2. Begin by inspecting the repository. Preserve existing code and conventions unless there is a clear reason to change them.
3. Create a concise implementation plan and list assumptions before editing.
4. Use strict typing, formatting, linting, unit tests, and meaningful error handling.
5. Never hard-code secrets, production URLs, user IDs, or credentials.
6. Never store plaintext passwords or refresh tokens.
7. Enforce all permissions on the server.
8. Use local-first writes with transactional outbox and cursor-based delta sync.
9. Do not silently overwrite conflicting offline changes.
10. Store timed event instants in UTC with IANA timezone; all-day events are date-based with exclusive end date.
11. Cover daylight-saving transitions and recurring event exceptions.
12. Use category color as a visual cue but maintain text contrast and non-color labels.
13. Do not fake Google integration. Implement a real OAuth import flow or mark it clearly as not implemented.
14. Android widgets must be native Android widgets (Jetpack Glance or equivalent) and must refresh from persisted app data.
15. Keep the UI responsive: desktop sidebar + main timeline + optional mini calendar; mobile timeline + bottom navigation.
16. Use the exact design tokens in `design/tokens.json`; do not invent a second palette.

## Required workflow
Phase numbers below are canonical; `docs/ROADMAP.md` uses the same numbering.

### Phase 0 — Repository audit and scaffold
- Inspect repository files, current branch, toolchain, and existing app.
- Report detected constraints.
- Create/adjust monorepo structure:
  - `apps/client/`
  - `apps/server/`
  - `infra/`
  - `docs/`
- Set up Flutter targets Android, Windows, Web.
- Set up server solution and PostgreSQL migration framework.
- Add formatting/lint/test commands and CI.
- Add README with local developer setup.
- Ensure all targets compile with a minimal app shell.
- Do not implement calendar business logic yet.

### Phase 1 — Design system and app shell
- Implement light/dark themes from tokens.
- Add typography, spacing, reusable buttons, fields, dialogs, chips, navigation.
- Build desktop and mobile responsive shells.
- Implement localization files, Russian first.
- Add screenshot/golden tests for key components.
- Match the design direction: deep navy, restrained purple/blue accents, readable surfaces, clear color-coded event blocks.

### Phase 2 — Local calendar experience
- Implement local Drift schema and repositories.
- Build Day, Week, Month, Year views.
- Implement event/category/calendar CRUD.
- Implement event editor and details.
- Implement overlap layout, grid snapping, current-time indicator.
- Add task list and local reminders.
- Include sample/demo data behind a development-only flag.

### Phase 3 — Backend and identity
- Implement auth, verification, password reset, sessions.
- Implement PostgreSQL entities and migrations.
- Implement calendar/event/category/task endpoints.
- Add authorization tests for Owner/Editor/Viewer.
- Add Docker Compose and health checks.

### Phase 4 — Offline-first sync
- Add outbox table and transactional mutation queue.
- Add idempotent mutation API and cursor delta sync.
- Add WebSocket invalidation.
- Add conflict detection and conflict resolution UI.
- Test offline create/update/delete, app restart, duplicate retry, concurrent edits.

### Phase 5 — Family, imports, widgets
- Shared calendar invitations and roles.
- ICS import/export with preview and validation.
- Google Calendar OAuth one-time import.
- Android agenda and month widgets.
- Add integration tests and deployment docs.

### Phase 6 — Release hardening
- DST and recurrence test suite.
- Accessibility and keyboard navigation.
- Performance profiling with dense calendars.
- Security review, rate limiting, backup/restore test.
- Android release build, Windows installer/package, Web production build.

## Deliverables after each phase
1. Changed-file summary.
2. Architecture decisions and assumptions.
3. Commands run and their results.
4. Tests/builds run and failures.
5. Known limitations.
6. Next recommended phase.

## Start now
First inspect the repository and report what exists. Then propose the exact Phase 0 plan. Do not skip ahead to Phase 2. Wait for approval if a major architecture decision or destructive migration is required.
