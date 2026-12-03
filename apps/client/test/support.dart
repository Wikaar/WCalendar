import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wcalendar/features/home_widgets/home_widgets.dart';
import 'package:wcalendar/app.dart';
import 'package:wcalendar/core/storage/preferences.dart';
import 'package:wcalendar/core/theme/tokens.dart';
import 'package:wcalendar/core/time/clock.dart';
import 'package:wcalendar/core/time/zone.dart';
import 'package:wcalendar/data/db/database.dart';
import 'package:wcalendar/data/db/seed.dart';
import 'package:wcalendar/data/providers.dart';
import 'package:wcalendar/features/reminders/application/notifications.dart';
import 'package:wcalendar/features/reminders/platform/notification_service.dart';
import 'package:wcalendar/features/sync/application/account_controller.dart';

/// Fixed "now" for deterministic tests: Thursday, 3 December 2026, 10:00.
final testNow = DateTime.utc(2026, 12, 3, 10);

const phoneSize = Size(400, 800);
const tabletSize = Size(800, 1000);
const desktopSize = Size(1440, 900);

/// A seeded in-memory database (default calendar "Личный" and categories).
AppDatabase testDatabase() {
  initTimeZones();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  return AppDatabase(
    NativeDatabase.memory(),
    seed: SeedData(
      calendarName: 'Личный',
      categoryNames: const {
        WCategory.work: 'Работа',
        WCategory.personal: 'Личное',
        WCategory.family: 'Семья',
        WCategory.health: 'Здоровье',
        WCategory.sport: 'Спорт',
        WCategory.leisure: 'Досуг',
        WCategory.meeting: 'Встречи',
        WCategory.important: 'Важное',
      },
      now: testNow,
    ),
  );
}

/// Pumps the whole app at [size] with in-memory preferences, an in-memory
/// database ([database] or a fresh one) and [overrides].
Future<AppDatabase> pumpApp(
  WidgetTester tester, {
  Size size = phoneSize,
  Map<String, Object> preferences = const {},
  List<Override> overrides = const [],
  AppDatabase? database,
  NotificationService notifications = const NoNotifications(),
}) async {
  await initializeDateFormatting('ru');
  final db = database ?? testDatabase();
  // Unmount first so Drift stream queries are cancelled, then close the
  // database outside FakeAsync (closing waits on real I/O and timers).
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(db.close);
  });
  // Open (create + seed) the database with real async before the app runs.
  await tester.runAsync(() => db.customSelect('SELECT 1').get());
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(preferences);
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        clockProvider.overrideWithValue(() => testNow),
        databaseProvider.overrideWithValue(db),
        notificationServiceProvider.overrideWithValue(notifications),
        homeWidgetBridgeProvider.overrideWithValue(null),
        realtimeConnectorProvider.overrideWithValue(null),
        ...overrides,
      ],
      child: const WCalendarApp(),
    ),
  );
  await tester.pumpAndSettle();
  return db;
}
