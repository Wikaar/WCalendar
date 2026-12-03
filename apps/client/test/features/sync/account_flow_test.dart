import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wcalendar/features/sync/application/account_controller.dart';

import '../../support.dart';
import '../events/test_rows.dart';
import 'fake_sync_server.dart';

void main() {
  testWidgets('sign in, merge local data, see it synced, sign out', (
    tester,
  ) async {
    final server = FakeSyncServer();
    final db = await pumpApp(
      tester,
      size: desktopSize,
      overrides: [syncHttpClientProvider.overrideWithValue(server.httpClient)],
    );
    expect(find.text('Только на этом устройстве'), findsOneWidget);
    // An event of this device before signing in.
    await db
        .into(db.events)
        .insert(
          timedEvent(
            'local',
            DateTime.utc(2026, 12, 3, 9),
            DateTime.utc(2026, 12, 3, 10),
          ).copyWith(
            calendarId: (await db.select(db.calendars).getSingle()).id,
          ),
        );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Настройки').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Войти или создать аккаунт'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), 'calendar.test');
    await tester.enterText(find.byType(TextField).at(1), 'anna@example.test');
    await tester.enterText(find.byType(TextField).at(2), 'correct horse');
    await tester.tap(find.widgetWithText(FilledButton, 'Войти'));
    // The button spins while the dialog is open: no pumpAndSettle here.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // This device has its own event: merge it into the account.
    expect(find.text('На этом устройстве уже есть данные'), findsOneWidget);
    await tester.tap(find.text('Объединить с аккаунтом'));
    await tester.pumpAndSettle();

    expect(find.text('Аккаунт и синхронизация'), findsOneWidget);
    expect(find.text('Анна'), findsOneWidget);
    expect(find.text('Синхронизировано'), findsOneWidget); // sidebar badge
    expect(server.requests, contains('GET /api/v1/sync/snapshot'));
    final calendars = await db.select(db.calendars).get();
    expect(calendars.single.id, FakeSyncServer.defaultCalendarId);
    expect(
      server.row('event', 'local')!['calendarId'],
      FakeSyncServer.defaultCalendarId,
    );

    await tester.tap(find.text('Выйти'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Выйти'));
    await tester.pumpAndSettle();
    expect(find.text('Только на этом устройстве'), findsOneWidget);
    expect(server.requests, contains('POST /api/v1/auth/logout'));
    final after = await db.select(db.calendars).get();
    expect(after.single.id, isNot(FakeSyncServer.defaultCalendarId));
  });
}
