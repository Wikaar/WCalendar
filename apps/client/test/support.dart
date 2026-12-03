import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wcalendar/app.dart';
import 'package:wcalendar/features/updates/application/update_controller.dart';

/// Pumps the whole app at [size] with in-memory preferences and [overrides].
Future<void> pumpApp(
  WidgetTester tester, {
  Size size = const Size(400, 800),
  Map<String, Object> preferences = const {},
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(preferences);
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        ...overrides,
      ],
      child: const WCalendarApp(),
    ),
  );
  await tester.pumpAndSettle();
}
