import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wcalendar/features/sync/application/account_controller.dart';
import 'package:wcalendar/features/sync/google/google_oauth.dart';
import 'package:wcalendar/features/sync/google/loopback_receiver.dart';

import '../../support.dart';
import '../events/test_rows.dart';
import 'fake_google_calendar.dart';

/// The browser side of the sign-in: answers the redirect at once.
final class _FakeLoopback implements LoopbackReceiver {
  final _result = Completer<Map<String, String>>();

  @override
  Uri get redirectUri => Uri.parse('http://127.0.0.1:43210');

  @override
  Future<Map<String, String>> get result => _result.future;

  void redirect(Map<String, String> query) => _result.complete(query);

  @override
  Future<void> close() async {}
}

void main() {
  testWidgets('sign in with Google, keep local data, see it in Google, '
      'sign out', (tester) async {
    final google = FakeGoogleCalendar();
    final oauthRequests = <String>[];
    String? verifier;
    final client = MockClient((request) async {
      final url = request.url;
      if (url.host == 'oauth2.googleapis.com') {
        oauthRequests.add(url.path);
        if (url.path == '/revoke') return http.Response('', 200);
        final form = Uri.splitQueryString(request.body);
        verifier = form['code_verifier'];
        expect(form['code'], 'auth-code');
        expect(form['redirect_uri'], 'http://127.0.0.1:43210');
        return http.Response(
          jsonEncode({
            'access_token': 'g-token',
            'expires_in': 3599,
            'refresh_token': 'g-refresh',
            'scope': GoogleOAuth.scopes.join(' '),
          }),
          200,
        );
      }
      if (url.host == 'openidconnect.googleapis.com') {
        return http.Response(
          jsonEncode({'sub': '42', 'email': 'anna@gmail.test', 'name': 'Анна'}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return google.handle(request);
    });
    late _FakeLoopback loopback;
    Uri? authUrl;
    final oauth = GoogleOAuth(
      clientId: 'client-id',
      clientSecret: 'client-secret',
      client: client,
      launch: (url) async {
        authUrl = url;
        loopback.redirect({
          'code': 'auth-code',
          'state': url.queryParameters['state']!,
        });
        return true;
      },
      openLoopback: ({required successPage, required failurePage}) async =>
          loopback = _FakeLoopback(),
    );

    final db = await pumpApp(
      tester,
      size: desktopSize,
      overrides: [
        syncHttpClientProvider.overrideWithValue(client),
        googleOAuthProvider.overrideWithValue(oauth),
        googleApiBaseProvider.overrideWithValue(FakeGoogleCalendar.base),
      ],
    );
    await db
        .into(db.events)
        .insert(
          timedEvent(
            '0b0c7a52-6d34-4c1e-9a55-0d6f5e0a1b2c',
            DateTime.utc(2026, 12, 3, 9),
            DateTime.utc(2026, 12, 3, 10),
          ).copyWith(
            calendarId: (await db.select(db.calendars).getSingle()).id,
            title: 'Своё событие',
          ),
        );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Настройки').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Войти через Google'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final query = authUrl!.queryParameters;
    expect(query['access_type'], 'offline');
    expect(query['prompt'], 'consent');
    expect(query['code_challenge_method'], 'S256');
    expect(
      query['scope'],
      contains('https://www.googleapis.com/auth/calendar'),
    );
    expect(verifier, isNotNull);

    expect(find.text('На этом устройстве уже есть данные'), findsOneWidget);
    await tester.tap(find.text('Объединить с аккаунтом'));
    await tester.pumpAndSettle();

    expect(find.text('Анна'), findsOneWidget);
    expect(find.textContaining('Google Календарь'), findsWidgets);
    expect(find.text('Импорт из Google Календаря'), findsNothing);
    expect(
      google.event(
        FakeGoogleCalendar.primaryId,
        '0b0c7a526d344c1e9a550d6f5e0a1b2c',
      )?['summary'],
      'Своё событие',
    );

    // Sharing is managed in Google Calendar.
    await tester.tap(find.text('Общие календари').first);
    await tester.pumpAndSettle();
    expect(find.text('Открыть Google Календарь'), findsOneWidget);

    await tester.tap(find.text('Настройки').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Выйти'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Выйти'));
    await tester.pumpAndSettle();
    expect(oauthRequests, contains('/revoke'));
    expect(find.text('Войти через Google'), findsOneWidget);
    final events = await db.select(db.events).get();
    expect(events, isEmpty);
  });
}
