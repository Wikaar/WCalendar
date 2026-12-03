import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

void main() {
  testWidgets('compact width uses bottom navigation with Russian labels', (
    tester,
  ) async {
    await pumpApp(tester);

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.text('Календарь'), findsOneWidget);
    expect(find.text('Здесь появится Календарь.'), findsOneWidget);
  });

  testWidgets('wide width uses navigation rail', (tester) async {
    await pumpApp(tester, size: const Size(1280, 800));

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('selecting Tasks switches the section', (tester) async {
    await pumpApp(tester);

    await tester.tap(find.text('Задачи'));
    await tester.pumpAndSettle();

    expect(find.text('Здесь появится Задачи.'), findsOneWidget);
  });
}
