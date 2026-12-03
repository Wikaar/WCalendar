import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

void main() {
  group('phone', () {
    testWidgets('bottom navigation with calendar views and day title', (
      tester,
    ) async {
      await pumpApp(tester);

      expect(find.byType(NavigationBar), findsOneWidget);
      for (final label in ['День', 'Неделя', 'Месяц', 'Задачи', 'Ещё']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('Четверг, 3 декабря 2026'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsOneWidget);
    });

    testWidgets('Week tab switches the view; arrows move by a week', (
      tester,
    ) async {
      await pumpApp(tester);

      await tester.tap(find.text('Неделя'));
      await tester.pumpAndSettle();
      expect(find.text('30 ноября – 6 декабря 2026'), findsOneWidget);

      await tester.tap(find.byTooltip('Вперёд'));
      await tester.pumpAndSettle();
      expect(find.text('7–13 декабря 2026'), findsOneWidget);

      await tester.tap(find.byTooltip('Сегодня'));
      await tester.pumpAndSettle();
      expect(find.text('30 ноября – 6 декабря 2026'), findsOneWidget);
    });

    testWidgets('More opens reminders, shared calendars and settings', (
      tester,
    ) async {
      await pumpApp(tester);

      await tester.tap(find.text('Ещё'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();

      expect(find.text('Оформление'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
    });

    testWidgets('create button explains that events come next', (tester) async {
      await pumpApp(tester);

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pump();

      expect(
        find.text('Создание событий появится в следующей версии.'),
        findsOneWidget,
      );
    });
  });

  testWidgets('tablet uses a navigation rail', (tester) async {
    await pumpApp(tester, size: tabletSize);

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  group('desktop', () {
    testWidgets('sidebar, view selector and right rail', (tester) async {
      await pumpApp(tester, size: desktopSize);

      expect(find.byType(NavigationRail), findsNothing);
      expect(find.text('Создать событие'), findsOneWidget);
      expect(find.text('Категории'), findsOneWidget);
      expect(find.text('Спорт'), findsOneWidget);
      expect(find.byType(SegmentedButton<Object>), findsNothing);
      expect(find.text('Повестка дня'), findsOneWidget);
      expect(find.text('Декабрь 2026'), findsOneWidget);
    });

    testWidgets('view selector changes the title', (tester) async {
      await pumpApp(tester, size: desktopSize);

      await tester.tap(find.text('Месяц'));
      await tester.pumpAndSettle();

      // Toolbar title and mini calendar header both show the month.
      expect(find.text('Декабрь 2026'), findsNWidgets(2));
    });

    testWidgets('mini calendar selects a day', (tester) async {
      await pumpApp(tester, size: desktopSize);

      await tester.tap(find.bySemanticsLabel(RegExp('^вторник, 15 декабря')));
      await tester.pumpAndSettle();

      expect(find.text('Вторник, 15 декабря 2026'), findsOneWidget);
    });

    testWidgets('keyboard shortcuts navigate', (tester) async {
      await pumpApp(tester, size: desktopSize);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('Пятница, 4 декабря 2026'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyY);
      await tester.pumpAndSettle();
      expect(find.text('2026'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await tester.pumpAndSettle();
      expect(find.text('Четверг, 3 декабря 2026'), findsOneWidget);
    });

    testWidgets('theme switch to dark is remembered', (tester) async {
      await pumpApp(tester, size: desktopSize);

      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Тёмная'));
      await tester.pumpAndSettle();

      final context = tester.element(find.text('Оформление'));
      expect(Theme.of(context).brightness, Brightness.dark);
    });
  });
}
