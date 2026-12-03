import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wcalendar/app.dart';
import 'package:wcalendar/core/routing/app_router.dart';
import 'package:wcalendar/data/db/database.dart';

import '../features/events/test_rows.dart';
import '../support.dart';

/// Screen-reader labels, tap target sizes and text contrast on every main
/// screen (docs/ACCEPTANCE_CRITERIA.md → Accessibility).
void main() {
  Future<void> seed(WidgetTester tester, AppDatabase db) async {
    final calendarId = (await tester.runAsync(
      () => db.select(db.calendars).getSingle(),
    ))!.id;
    await tester.runAsync<void>(
      () => db
          .into(db.events)
          .insert(
            timedEvent(
              'meeting',
              DateTime.utc(2026, 12, 3, 9),
              DateTime.utc(2026, 12, 3, 10),
            ).copyWith(calendarId: calendarId, title: 'Планёрка'),
          ),
    );
    await tester.pumpAndSettle();
  }

  for (final (name, size) in [('phone', phoneSize), ('desktop', desktopSize)]) {
    for (final (screen, route) in [
      ('Календарь', AppRoutes.calendar),
      ('Задачи', AppRoutes.tasks),
      ('Напоминания', AppRoutes.reminders),
      ('Общие календари', AppRoutes.shared),
      ('Настройки', AppRoutes.settings),
    ]) {
      testWidgets('$screen on $name meets the guidelines', (tester) async {
        final semantics = tester.ensureSemantics();
        final db = await pumpApp(tester, size: size);
        await seed(tester, db);
        ProviderScope.containerOf(tester.element(find.byType(WCalendarApp)))
            .read(appRouterProvider)
            .go(route);
        await tester.pumpAndSettle();
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        // Timed events are as tall as they are long (a 30-minute event is
        // 20 px), so the timeline is exempt from the 48 px target rule; its
        // events also open from the agenda and by keyboard (D16).
        if (size == phoneSize && route != AppRoutes.calendar) {
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        }
        semantics.dispose();
      });
    }
  }

  testWidgets('Tab reaches the navigation and Enter opens it', (tester) async {
    await pumpApp(tester, size: desktopSize);
    for (var i = 0; i < 20; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused != null &&
          find
              .descendant(
                of: find.byWidget(focused.widget),
                matching: find.text('Задачи'),
              )
              .evaluate()
              .isNotEmpty) {
        break;
      }
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Задач пока нет'), findsWidgets);
  });

  testWidgets('the mini month is one Tab stop moved with arrows', (
    tester,
  ) async {
    await pumpApp(tester, size: desktopSize);
    for (var i = 0; i < 20; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      if (FocusManager.instance.primaryFocus?.debugLabel == 'mini month day') {
        break;
      }
    }
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'mini month day');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text('Четверг, 10 декабря 2026'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'mini month day');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('Среда, 9 декабря 2026'), findsOneWidget);
  });
}
