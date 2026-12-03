# WCalendar — Codex handoff package

> Original package README (v1.0), kept for reference. Paths below were updated to the repository layout: `backend/` → `infra/`, `docs/` and `design/` unchanged. Corrections made in v1.1 are listed in `docs/SPEC_CHANGES.md`.

**Product name:** WCalendar  
**Platforms:** Android, Windows, Web  
**Sync model:** self-hosted server  
**Account model:** email + password  
**Themes:** dark + light  
**Extra features:** family calendars, Google Calendar import, ICS import/export, Android widgets

This package is the product brief and implementation handoff for Codex. It defines the MVP, UX, visual system, architecture, data model, API contract, acceptance criteria, and a phased implementation plan.

## Product principle

WCalendar is a calendar first, not a task manager with a calendar attached. Its primary surface is a readable hourly timeline. Every event has a category color, clear time range, and predictable editing behavior. The same account and data must be available on Android, Windows, and Web through a self-hosted server.

## Recommended stack

- **Monorepo:** Flutter workspace for Android, Windows, and Web clients.
- **Client state:** Riverpod.
- **Navigation:** go_router.
- **Local persistence:** Drift (SQLite).
- **Networking:** Dio + WebSocket channel.
- **Backend:** ASP.NET Core Web API (or NestJS if the team explicitly prefers TypeScript); use one backend only.
- **Database:** PostgreSQL.
- **Realtime:** WebSocket events; REST remains the source of truth.
- **Deployment:** Docker Compose, reverse proxy, PostgreSQL, API.
- **Authentication:** email/password, Argon2id password hashing, short-lived access token + rotating refresh token.
- **Android widgets:** native Android Glance widget module bridged to Flutter data through a shared local database or app-group-like repository; do not assume Flutter widgets alone are sufficient.

The default implementation recommendation is **Flutter + ASP.NET Core + PostgreSQL**. Keep the API contract language-neutral so the backend can be swapped without rewriting clients.

## Package map

- `docs/PRODUCT_SPEC.md` — product requirements and behavior.
- `docs/UX_SPEC.md` — screens, interactions, responsive behavior.
- `docs/ARCHITECTURE.md` — application and sync architecture.
- `docs/DATA_MODEL.md` — entities and database rules.
- `docs/API_CONTRACT.md` — initial REST and realtime contract.
- `docs/ACCEPTANCE_CRITERIA.md` — testable definition of done.
- `docs/ROADMAP.md` — staged delivery plan.
- `design/DESIGN_SYSTEM.md` — tokens, components, typography, spacing.
- `design/tokens.json` — machine-readable design tokens.
- `design/wcalendar-logo.svg` — editable vector mark.
- `design/desktop-calendar-wireframe.svg` — editable desktop concept wireframe.
- `design/mobile-calendar-wireframe.svg` — editable mobile concept wireframe.
- `infra/docker-compose.yml` — self-hosted services (API, PostgreSQL, optional Caddy).
- `infra/.env.example` — environment variable template.
- `prompts/CODEX_MASTER_PROMPT.md` — paste into Codex after opening the repository.

## Important implementation rules

1. Do not build fake sync. Persist locally first, queue mutations, then sync with server.
2. Use server-generated IDs (UUID) and client-generated mutation IDs for idempotency.
3. Preserve offline edits and resolve conflicts explicitly; never silently discard user changes.
4. Store event times as UTC instants plus the event's IANA timezone. All-day events are date-based, not midnight UTC timestamps.
5. Recurring events must be represented by recurrence rules and exceptions, not by generating infinite rows.
6. Category colors are user-configurable and must maintain sufficient text contrast.
7. Do not hard-code Russian strings. Use localization from the beginning; Russian is the initial locale, German and English should be easy to add.
8. Keep the UI responsive: desktop has navigation/sidebar + timeline + mini calendar; mobile prioritizes the timeline and bottom navigation.
9. Treat family sharing as an authorization feature, not just a visual toggle.
10. Google Calendar integration starts with one-way import. Two-way sync is a later milestone and requires OAuth and conflict rules.

## Getting started

1. Create a Git repository.
2. Copy this package into the repository root.
3. Give Codex `prompts/CODEX_MASTER_PROMPT.md`.
4. Ask Codex to implement Phase 0 (repo scaffold, linting, CI, app shell) first.
5. Review architecture and API decisions before generating large amounts of code.
