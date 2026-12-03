import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:wcalendar/features/ics/domain/ics.dart';
import 'package:wcalendar/features/ics/presentation/import_export_section.dart';
import 'package:wcalendar/features/sync/application/account_controller.dart';
import 'package:wcalendar/l10n/generated/app_localizations.dart';

import '../../support.dart';
import '../sync/fake_sync_server.dart';

Map<String, Object> signedIn() => {
  'account.session': jsonEncode({
    'server': 'https://calendar.test',
    'user': {
      'id': FakeSyncServer.userId,
      'email': 'anna@example.test',
      'displayName': 'Анна',
      'emailVerified': true,
    },
    'tokens': {
      'accessToken': 'token',
      'accessTokenExpiresAt': '2100-01-01T00:00:00.000Z',
      'refreshToken': 'refresh',
    },
  }),
};

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('accept an invitation, invite a member, change a role', (
    tester,
  ) async {
    final server = FakeSyncServer();
    var invitations = <Map<String, Object?>>[
      {
        'id': 'inv-1',
        'calendarId': 'family',
        'calendarName': 'Семья',
        'calendarColorHex': '#E5484D',
        'invitedEmail': 'anna@example.test',
        'role': 'EDITOR',
        'invitedByName': 'Борис',
        'invitedByEmail': 'boris@example.test',
        'expiresAt': '2026-12-17T10:00:00Z',
        'createdAt': '2026-12-03T10:00:00Z',
      },
    ];
    final members = <Map<String, Object?>>[
      {
        'id': 'm-1',
        'userId': FakeSyncServer.userId,
        'email': 'anna@example.test',
        'displayName': 'Анна',
        'role': 'OWNER',
        'joinedAt': '2026-12-01T10:00:00Z',
      },
      {
        'id': 'm-2',
        'userId': 'user-2',
        'email': 'vera@example.test',
        'displayName': 'Вера',
        'role': 'EDITOR',
        'joinedAt': '2026-12-01T10:00:00Z',
      },
    ];
    final pending = <Map<String, Object?>>[];
    Map<String, Object?> body(http.Request request) =>
        jsonDecode(request.body) as Map<String, Object?>;
    const base = '/calendars/${FakeSyncServer.defaultCalendarId}';
    final routes = server.routes;
    routes['GET /invitations'] = (_) => invitations;
    routes['POST /invitations/inv-1/accept'] = (_) {
      invitations = [];
      return null;
    };
    routes['GET $base/members'] = (_) => members;
    routes['GET $base/invitations'] = (_) => pending;
    routes['POST $base/invitations'] = (r) {
      final b = body(r);
      pending.add({
        'id': 'inv-2',
        'invitedEmail': b['email'],
        'role': b['role'],
      });
      return pending.last;
    };
    routes['PATCH $base/members/user-2'] = (r) {
      members[1] = {...members[1], ...body(r)};
      return members[1];
    };

    server.edit('calendar', FakeSyncServer.defaultCalendarId, {'name': 'Дом'});
    await pumpApp(
      tester,
      size: desktopSize,
      preferences: signedIn(),
      overrides: [syncHttpClientProvider.overrideWithValue(server.httpClient)],
    );
    await settle(tester);

    await tester.tap(find.text('Общие календари').first);
    await settle(tester);
    expect(find.text('Семья'), findsWidgets);
    expect(find.textContaining('Приглашает Борис'), findsOneWidget);

    await tester.tap(find.byTooltip('Принять'));
    await settle(tester);
    expect(server.requests, contains('POST /api/v1/invitations/inv-1/accept'));
    expect(find.text('Новых приглашений нет'), findsOneWidget);

    await tester.tap(find.text('Дом').last);
    await settle(tester);
    expect(find.text('Анна (вы)'), findsOneWidget);
    expect(find.text('Вера'), findsOneWidget);

    await tester.tap(find.text('Пригласить'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'gleb@example.test');
    await tester.tap(find.text('Читатель'));
    await tester.pump();
    await tester.tap(find.text('Отправить'));
    await settle(tester);
    expect(pending.single['role'], 'VIEWER');
    expect(find.text('gleb@example.test'), findsOneWidget);

    await tester.tap(find.byTooltip('Действия'));
    await settle(tester);
    await tester.tap(find.text('Сделать: Читатель'));
    await settle(tester);
    expect(members[1]['role'], 'VIEWER');
  });

  testWidgets('ICS preview shows counts and problems', (tester) async {
    final db = await pumpApp(tester);
    final calendars = await tester.runAsync(
      () => db.select(db.calendars).get(),
    );
    final parsed = parseIcs(
      [
        'BEGIN:VCALENDAR',
        'X-WR-CALNAME:Школа',
        'BEGIN:VEVENT',
        'UID:a',
        'SUMMARY:Уроки',
        'DTSTART;TZID=Europe/Moscow:20261207T083000',
        'DTEND;TZID=Europe/Moscow:20261207T140000',
        'RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR',
        'END:VEVENT',
        'BEGIN:VEVENT',
        'UID:b',
        'SUMMARY:Без даты',
        'END:VEVENT',
        'END:VCALENDAR',
      ].join('\r\n'),
      defaultZone: 'Europe/Moscow',
    );
    String? chosen;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('ru'),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => chosen = await showDialog<String>(
              context: context,
              builder: (_) =>
                  IcsPreviewDialog(parsed: parsed, calendars: calendars!),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Школа'), findsOneWidget);
    expect(find.text('Событий: 1, из них повторяющихся: 1'), findsOneWidget);
    expect(find.text('Будут пропущены: 1'), findsOneWidget);
    await tester.tap(find.text('Импортировать'));
    await tester.pumpAndSettle();
    expect(chosen, calendars!.single.id);
  });
}
