import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:wcalendar/features/ics/presentation/google_import_page.dart';
import 'package:wcalendar/features/sync/application/account_controller.dart';

import '../../support.dart';
import '../sharing/sharing_flow_test.dart' show settle, signedIn;
import '../sync/fake_sync_server.dart';

void main() {
  testWidgets('connect, pick calendars, import; a failed import is an error', (
    tester,
  ) async {
    final server = FakeSyncServer();
    var connected = false;
    var googleDown = false;
    final launched = <Uri>[];
    Object? job;
    final routes = server.routes;
    routes['GET /imports/google/status'] = (_) => {
      'configured': true,
      'connected': connected,
    };
    routes['POST /imports/google/connect'] = (_) => {
      'authUrl': 'https://accounts.google.test/auth',
    };
    routes['GET /imports/google/calendars'] = (_) => [
      {'id': 'work', 'summary': 'Работа', 'primary': true},
      {'id': 'hobby', 'summary': 'Хобби', 'primary': false},
    ];
    routes['POST /imports/google/jobs'] = (r) {
      if (googleDown) {
        throw http.Response(
          jsonEncode({
            'code': 'GOOGLE_UNAVAILABLE',
            'message': 'Google Calendar did not answer.',
          }),
          502,
        );
      }
      job = jsonDecode(r.body);
      return {
        'id': 'job-1',
        'status': 'COMPLETED',
        'summary': {
          'created': 3,
          'updated': 0,
          'deleted': 0,
          'skipped': 1,
          'warnings': ['Сложный повтор упрощён'],
        },
      };
    };

    await pumpApp(
      tester,
      size: desktopSize,
      preferences: signedIn(),
      overrides: [
        syncHttpClientProvider.overrideWithValue(server.httpClient),
        urlLauncherProvider.overrideWithValue((url) async {
          launched.add(url);
          return true;
        }),
      ],
    );
    await settle(tester);

    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(
            MaterialPageRoute<void>(builder: (_) => const GoogleImportPage()),
          ),
    );
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Подключите Google'), findsOneWidget);

    await tester.tap(find.text('Открыть Google'));
    await settle(tester);
    expect(launched.single.host, 'accounts.google.test');

    connected = true;
    await tester.tap(find.text('Продолжить'));
    await settle(tester);
    expect(find.text('Работа'), findsOneWidget);
    expect(find.text('Хобби'), findsOneWidget);

    // Google fails mid-import: the error is shown and the choice stays.
    googleDown = true;
    await tester.tap(find.text('Импортировать'));
    await settle(tester);
    expect(
      find.text('Google сейчас не отвечает. Попробуйте позже.'),
      findsOneWidget,
    );
    expect(find.text('Работа'), findsOneWidget);

    googleDown = false;
    await tester.tap(find.text('Хобби'));
    await tester.pump();
    await tester.tap(find.text('Импортировать'));
    await settle(tester);
    expect(
      (job! as Map)['sourceCalendarIds'],
      unorderedEquals(['work', 'hobby']),
    );
    expect((job! as Map)['targetCalendarId'], FakeSyncServer.defaultCalendarId);
    expect(find.text('! Сложный повтор упрощён'), findsOneWidget);
  });
}
