# Specification changes — v1.0 → v1.1

The original handoff package (v1.0) had contradictions and gaps found during review. This file lists every correction so reviewers can check them against the original.

| # | Problem in v1.0 | Fix in v1.1 | Files |
|---|---|---|---|
| 1 | Phase numbering differed: `ROADMAP.md` Phase 1 = local calendar, master prompt Phase 1 = design system; later phases shifted too. | Master prompt numbering (0–6) is canonical; roadmap rewritten to match. | `docs/ROADMAP.md`, `prompts/CODEX_MASTER_PROMPT.md` |
| 2 | Seeded categories: spec listed 7, tokens had 8 (`meeting` extra). | Spec now lists all 8 including Meeting. | `docs/PRODUCT_SPEC.md` |
| 3 | Grid: spec said "30-minute grid", tokens said snap 15 / major 60 without a minor value. | Snap step (15) and visible minor grid (30) are separate settings; `minorGridMinutes: 30` added to tokens. | `design/tokens.json`, `design/DESIGN_SYSTEM.md`, `docs/PRODUCT_SPEC.md`, `docs/UX_SPEC.md` |
| 4 | Family `#8A55E8` and Sport `#7A4BE0` were nearly identical (ΔE ≈ 5) and both close to `primary`. | Family → `#B14FD8`, Sport → `#8FA61C`. Smallest category distance is now ΔE ≈ 25 (Health/Important). Added stripe-contrast rule for the light theme. | `design/tokens.json`, `design/DESIGN_SYSTEM.md` |
| 5 | Data model said all mutable records are versioned, but Category, Reminder, CalendarMember had no `version`/`deleted_at`; categories had no `baseVersion`/`clientMutationId` in the API. | Category, CalendarMember, EventExclusion versioned with tombstones. Reminders belong to the Event aggregate (versioned through the event). Common mutation rules apply to every synced entity. | `docs/DATA_MODEL.md`, `docs/API_CONTRACT.md` |
| 6 | `SyncChange` keyed by a single `user_id`: changes to a shared calendar had no defined path to the other members. | Change feed uses scopes (USER / CALENDAR). A user's feed = own USER scope ∪ calendars they are a member of. Access granted → paged calendar snapshot; access removed → local purge. | `docs/DATA_MODEL.md`, `docs/API_CONTRACT.md`, `docs/ARCHITECTURE.md` |
| 7 | Recurrence overrides were linked twice: `Event.recurrence_parent_id` and `EventException.overridden_event_id`. | Single source of truth: overrides are Event rows with `series_event_id` + `original_instance_key`; deleted instances are `EventExclusion` rows. "This and following" splits the series. | `docs/DATA_MODEL.md`, `docs/API_CONTRACT.md`, `docs/ARCHITECTURE.md` |
| 8 | Categories are per user, but shared-calendar members could not see the creator's category name/color. | Event stores a snapshot `category_name` / `category_color_hex`. | `docs/DATA_MODEL.md` |
| 9 | Compose example: no worker although architecture listed one, no API health check, missing `Caddyfile`, placeholder image `ghcr.io/YOUR_ORG/...`. | Worker explicitly runs in-process for the MVP. API built from source by default with health check; `Caddyfile` added; API bound to loopback unless proxied. | `infra/docker-compose.yml`, `infra/Caddyfile`, `docs/ARCHITECTURE.md` |
| 10 | No tombstone retention or expired-cursor behavior. | 90-day default retention; `410 CURSOR_EXPIRED` triggers full resync. | `docs/DATA_MODEL.md`, `docs/API_CONTRACT.md` |
| 11 | Health endpoints mentioned but not specified. | `GET /api/v1/health/live` and `/health/ready`. | `docs/API_CONTRACT.md` |
| 12 | Inter font source unspecified; Flutter web loads CanvasKit from Google's CDN by default — both conflict with self-hosting/no third-party requests. | Fonts bundled; web built with `--no-web-resources-cdn`. | `design/DESIGN_SYSTEM.md`, `docs/DECISIONS.md` |
| 13 | Acceptance criteria did not cover shared-calendar propagation or category sync. | Criteria added. | `docs/ACCEPTANCE_CRITERIA.md` |
