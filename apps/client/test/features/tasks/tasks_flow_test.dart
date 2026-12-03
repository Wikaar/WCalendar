import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support.dart';

void main() {
  testWidgets('quick add, complete and see a task under Completed', (
    tester,
  ) async {
    final db = await pumpApp(tester);

    await tester.tap(find.text('Задачи'));
    await tester.pumpAndSettle();
    expect(find.text('Задач пока нет'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Новая задача'),
      'Купить хлеб',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(find.text('Купить хлеб'), findsOneWidget);
    expect((await db.select(db.tasks).get()).single.title, 'Купить хлеб');

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect((await db.select(db.tasks).get()).single.completedAt, isNotNull);

    await tester.ensureVisible(find.text('Выполненные'));
    await tester.tap(find.text('Выполненные'));
    await tester.pumpAndSettle();
    expect(find.text('Купить хлеб'), findsOneWidget);
  });
}
