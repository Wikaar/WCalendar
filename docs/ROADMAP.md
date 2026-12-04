# WCalendar — Delivery Roadmap

Phase numbers here are the same as in `prompts/CODEX_MASTER_PROMPT.md`, which holds the detailed task list for each phase. (v1.0 of this file used a different numbering; it was aligned in v1.1.)

## Phase 0 — Repository audit and scaffold
- Monorepo layout (`apps/client`, `apps/server`, `infra`, `docs`), lint/format/test commands, CI.
- Flutter app targets: Android, Windows, Web — minimal shell compiles on each.
- Backend skeleton, PostgreSQL migration framework, health endpoints, Docker Compose.

## Phase 1 — Design system and app shell
- Light/dark/system themes from `design/tokens.json`, bundled Inter font.
- Reusable components, responsive desktop/mobile shells, routing.
- Localization (Russian first; German and English ready).
- Golden tests for key components.

## Phase 2 — Local calendar experience (done, v0.3.0)
- SQLite/Drift schema and repositories.
- Day/week/month/year UI, overlap layout, snapping, current-time indicator.
- Calendar, category and event CRUD; event editor and details.
- Drag/resize on desktop; long-press drag on Android.
- Tasks and local reminders.

## Phase 3 — Backend and identity (done)
- Registration, email verification, login, refresh sessions, password reset.
- PostgreSQL entities and migrations; calendar/category/event/task API.
- Owner/Editor/Viewer authorization tests.

## Phase 4 — Offline-first sync (done, v0.4.0)
- Outbox, idempotent mutations, cursor delta sync with USER/CALENDAR scopes.
- WebSocket invalidation.
- Conflict detection and resolution UI.
- Sign-in, account and sync status in the client; web client served by Caddy for email links.

## Phase 5 — Family, imports, widgets (done, v0.5.0)
- Shared calendar invitations, roles, membership management.
- ICS import/export (on the device); Google Calendar one-time import (through the server).
- Android agenda/month widgets.

## Phase 6 — Release hardening (done, v0.6.0)
- DST and recurrence edge cases, the same cases on client and server.
- Accessibility guideline tests, keyboard navigation, dense-calendar performance budgets.
- Security review: rate limits, security headers, tokens in the platform keystore; backup/restore round trip in CI.
- Android signing, Windows installer, Web build, server image on ghcr.io and server bundle in every release; docs/SERVER_SETUP.md.

## Google Calendar sync (done)
- "Sign in with Google" (Android, Windows): events sync straight with the user's Google Calendar, no WCalendar server needed (docs/DECISIONS.md D19). Calendars and sharing come from Google; categories and tasks stay on the device. Setup: docs/GOOGLE_SIGN_IN.md.
