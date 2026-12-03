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
