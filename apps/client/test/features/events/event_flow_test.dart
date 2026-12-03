import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wcalendar/features/events/domain/event_draft.dart';

import '../../support.dart';

void main() {
  testWidgets('create an event, open its details and delete with undo', (
    tester,
  ) async {
    final db = await pumpApp(tester, size: desktopSize);

    await tester.tap(find.text('Создать событие'));
    await tester.pumpAndSettle();
    expect(find.text('Новое событие'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Название'),
      'Стоматолог',
    );
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();

    expect(find.text('Событие создано'), findsOneWidget);
    final rows = await db.select(db.events).get();
    expect(rows.single.title, 'Стоматолог');
    // Next full hour after 10:00 on the focused day, one hour long.
    expect(rows.single.startAtUtc!.toUtc(), DateTime.utc(2026, 12, 3, 11));
    expect(rows.single.endAtUtc!.toUtc(), DateTime.utc(2026, 12, 3, 12));

    // Shown in the timeline and in the agenda of the right rail.
    expect(find.text('Стоматолог'), findsNWidgets(2));

    await tester.tap(find.text('Стоматолог').first);
    await tester.pumpAndSettle();
    expect(find.text('Изменить'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(find.text('Удалить событие?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Удалить'));
    await tester.pumpAndSettle();

    expect(find.text('Стоматолог'), findsNothing);
    expect(find.text('Событие удалено'), findsOneWidget);

    await tester.tap(find.text('Отменить'));
    await tester.pumpAndSettle();
    expect(find.text('Стоматолог'), findsNWidgets(2));
  });

  testWidgets('editor refuses an empty title', (tester) async {
    final db = await pumpApp(tester, size: desktopSize);

    await tester.tap(find.text('Создать событие'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();

    expect(find.text('Новое событие'), findsOneWidget);
    expect(await db.select(db.events).get(), isEmpty);
  });

  test('draft validation', () {
    final draft = EventDraft(
      title: ' ',
      isAllDay: false,
      start: DateTime.utc(2026, 12, 3, 10),
      end: DateTime.utc(2026, 12, 3, 9),
      calendarId: 'c',
    );
    expect(draft.validate(), isNotNull);
    draft
      ..title = 'Встреча'
      ..end = DateTime.utc(2026, 12, 3, 11);
    expect(draft.validate(), isNull);
  });
}
