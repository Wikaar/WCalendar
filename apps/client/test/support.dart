import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wcalendar/app.dart';
import 'package:wcalendar/core/storage/preferences.dart';
import 'package:wcalendar/core/time/clock.dart';

/// Fixed "now" for deterministic tests: Thursday, 3 December 2026, 10:00.
final testNow = DateTime(2026, 12, 3, 10);

const phoneSize = Size(400, 800);
const tabletSize = Size(800, 1000);
const desktopSize = Size(1440, 900);

/// Pumps the whole app at [size] with in-memory preferences and [overrides].
Future<void> pumpApp(
  WidgetTester tester, {
  Size size = phoneSize,
  Map<String, Object> preferences = const {},
  List<Override> overrides = const [],
}) async {
  await initializeDateFormatting('ru');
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
        ...overrides,
      ],
      child: const WCalendarApp(),
    ),
  );
  await tester.pumpAndSettle();
}
