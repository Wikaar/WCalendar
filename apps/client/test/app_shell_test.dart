import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wcalendar/app.dart';

Future<void> pumpAppAt(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const ProviderScope(child: WCalendarApp()));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('compact width uses bottom navigation with Russian labels', (
    tester,
  ) async {
    await pumpAppAt(tester, const Size(400, 800));

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.text('Календарь'), findsOneWidget);
    expect(find.text('Здесь появится Календарь.'), findsOneWidget);
  });

  testWidgets('wide width uses navigation rail', (tester) async {
    await pumpAppAt(tester, const Size(1280, 800));

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('selecting Tasks switches the section', (tester) async {
    await pumpAppAt(tester, const Size(400, 800));

    await tester.tap(find.text('Задачи'));
    await tester.pumpAndSettle();

    expect(find.text('Здесь появится Задачи.'), findsOneWidget);
  });
}
