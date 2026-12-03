import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import 'app.dart';
import 'core/storage/preferences.dart';
import 'core/storage/token_vault.dart';
import 'core/theme/tokens.dart';
import 'core/time/zone.dart';
import 'data/db/database.dart';
import 'data/db/seed.dart';
import 'data/providers.dart';
import 'features/calendar/presentation/calendar_labels.dart';
import 'l10n/generated/app_localizations.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Plain paths on web, so email links (`/verify-email?token=…`) route.
  usePathUrlStrategy();
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString('assets/fonts/inter/OFL.txt');
    yield LicenseEntryWithLineBreaks(const ['Inter'], text);
  });
  await initializeDateFormatting('ru');
  initTimeZones();
  final zoneId = await _deviceTimeZone();
  tz.setLocalLocation(locationOf(zoneId));

  final preferences = await SharedPreferences.getInstance();
  final tokenVault = await SecureTokenVault.open();
  final l10n = lookupAppLocalizations(const Locale('ru'));
  final database = AppDatabase(
    driftDatabase(
      name: 'wcalendar',
      web: DriftWebOptions(
        sqlite3Wasm: Uri.parse('sqlite3.wasm'),
        driftWorker: Uri.parse('drift_worker.js'),
      ),
    ),
    seed: SeedData(
      calendarName: l10n.defaultCalendarName,
      categoryNames: {for (final c in WCategory.values) c: c.label(l10n)},
      now: DateTime.now().toUtc(),
    ),
  );

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        tokenVaultProvider.overrideWithValue(tokenVault),
        databaseProvider.overrideWithValue(database),
        displayTimeZoneIdProvider.overrideWithValue(zoneId),
      ],
      child: const WCalendarApp(),
    ),
  );
}

/// IANA id of the device zone; UTC when the platform cannot tell.
Future<String> _deviceTimeZone() async {
  try {
    final id = (await FlutterTimezone.getLocalTimezone()).identifier;
    if (locationOf(id).name == id) return id;
  } on Object catch (error) {
    debugPrint('Time zone lookup failed: $error');
  }
  return 'UTC';
}
