# WCalendar

Calendar for Android, Windows and Web: hourly timeline, color categories, family calendars, offline-first sync — with your own WCalendar server or straight with Google Calendar ("Sign in with Google").

**Status:** Phases 0–6 complete, plus Google Calendar sync. See `docs/ROADMAP.md`.

## Repository layout

```text
apps/client/   Flutter app (Android, Windows, Web) — Riverpod, go_router, gen-l10n
apps/server/   ASP.NET Core 10 API + EF Core/PostgreSQL migrations + tests
infra/         Docker Compose (API, PostgreSQL, optional Caddy HTTPS proxy)
docs/          Product spec, UX, architecture, data model, API contract, decisions
design/        Design tokens, design system, logo and wireframes
prompts/       Implementation brief for coding agents
```

Start with `docs/PRODUCT_SPEC.md`. Corrections to the original handoff are in `docs/SPEC_CHANGES.md`; implementation decisions in `docs/DECISIONS.md`.

## Prerequisites

| Tool | Version |
|---|---|
| Flutter | 3.50.1 stable |
| .NET SDK | 10.0 |
| Docker + Compose | for the self-hosted stack |
| PostgreSQL | 16 (or use Docker) |
| Android SDK + JDK 17 | Android builds |
| Visual Studio 2022+ with "Desktop development with C++" | Windows builds (on Windows) |

## Server

```bash
cd apps/server
dotnet tool restore                 # dotnet-ef
dotnet build
dotnet test                         # DB test skipped unless WCAL_TEST_DATABASE is set
dotnet format --verify-no-changes

# Run against a local PostgreSQL
export ConnectionStrings__Default="Host=localhost;Database=wcalendar;Username=wcalendar;Password=<local password>"
dotnet run --project src/WCalendar.Api
curl http://localhost:5000/api/v1/health/ready

# Integration test against a real database
WCAL_TEST_DATABASE="Host=localhost;Database=wcal_test;Username=wcal_test;Password=<password>" dotnet test

# New migration
dotnet ef migrations add <Name> --project src/WCalendar.Infrastructure \
  --startup-project src/WCalendar.Api --output-dir Persistence/Migrations
```

Endpoints: `GET /api/v1/health/live` (process up), `GET /api/v1/health/ready` (database reachable, no pending migrations).

## Client

```bash
cd apps/client
flutter pub get
flutter gen-l10n
dart format lib test
flutter analyze
flutter test
flutter test --update-goldens test/goldens   # after intended visual changes

flutter run -d chrome
flutter build web --release --no-web-resources-cdn   # always: no Google CDN at runtime
flutter build apk --debug                            # needs Android SDK
flutter build windows --release                      # on Windows
```

Strings live in `lib/l10n/app_ru.arb` (Russian is the template locale). Never hard-code UI text.

## Self-hosted stack

```bash
cd infra
cp .env.example .env        # set POSTGRES_PASSWORD, JWT_SIGNING_KEY, PUBLIC_BASE_URL
docker compose up -d --build
curl http://127.0.0.1:8080/api/v1/health/ready

# Public HTTPS via Caddy (set WCALENDAR_DOMAIN in .env, DNS must point here)
docker compose --profile proxy up -d --build
```

The API listens on loopback only; expose it publicly through the Caddy profile.

## Sign in with Google

Without a server, Android and Windows builds can sync with the user's Google Calendar. It needs a Google Cloud "Desktop app" OAuth client passed at build time (`--dart-define=WCAL_GOOGLE_CLIENT_ID=…`, `--dart-define=WCAL_GOOGLE_CLIENT_SECRET=…`; GitHub Secrets of the same names for releases). Step-by-step setup in Russian: `docs/GOOGLE_SIGN_IN.md`; design: `docs/DECISIONS.md` D19.

## Releases and in-app updates

Tag `vX.Y.Z` → `.github/workflows/release.yml` publishes the Android APK and Windows installer to GitHub Releases; installed apps offer the update from Settings. See `docs/RELEASING.md` (one-time signing-key setup required).

## CI

`.github/workflows/ci.yml` runs on every push, on pull requests and on demand:
server format/build/test against PostgreSQL, Docker image build and Compose validation, client format/analyze/test/web build, Android APK build, Windows build.
