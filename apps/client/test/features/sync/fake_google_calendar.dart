import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:wcalendar/features/sync/data/api_client.dart';
import 'package:wcalendar/features/sync/google/google_api.dart';

typedef GJ = Map<String, Object?>;

/// An in-memory Google Calendar API v3 with the behavior the sync relies
/// on: client-chosen event ids (409 when taken), PATCH merge semantics,
/// ETags with `If-Match` (412), instances of series (`<id>_<suffix>`),
/// cancelled events kept for `showDeleted`, `syncToken` (410 when expired)
/// and `move`.
final class FakeGoogleCalendar {
  FakeGoogleCalendar() {
    calendars[primaryId] = {
      'id': primaryId,
      'summary': primaryId,
      'primary': true,
      'accessRole': 'owner',
      'backgroundColor': '#9fe1e7',
      'timeZone': 'Europe/Berlin',
      'defaultReminders': [
        {'method': 'popup', 'minutes': 30},
      ],
    };
  }

  static const primaryId = 'anna@gmail.test';
  static final base = Uri.parse('https://google.test/calendar/v3');

  /// calendarList entries by id.
  final calendars = <String, GJ>{};

  /// Events by calendar id, then event id (cancelled ones included).
  final events = <String, Map<String, GJ>>{};
  final _changedAt = <String, int>{};
  var _clock = 0;
  var _etag = 0;
  var _newCalendar = 0;

  /// `METHOD path` of every request.
  final requests = <String>[];

  /// Body of the last request, by `METHOD path`.
  final bodies = <String, GJ>{};

  /// Next listing with a sync token answers 410.
  bool expireTokens = false;

  http.Client get httpClient => MockClient(_handle);

  GoogleApi api() => GoogleApi(
    client: httpClient,
    tokens: AuthTokens(
      accessToken: 'g-token',
      accessTokenExpiresAt: DateTime.utc(2100),
      refreshToken: 'g-refresh',
    ),
    refresh: (_) async => throw const ApiException(401, 'INVALID_GRANT', ''),
    base: base,
  );

  GJ? event(String calendarId, String id) => events[calendarId]?[id];

  /// Someone changes an event in Google (or creates it).
  GJ put(String calendarId, GJ event) {
    final id = event['id']! as String;
    final stored = {
      'kind': 'calendar#event',
      'status': 'confirmed',
      'created': '2026-12-01T10:00:00.000Z',
      ...event,
      'etag': '"${++_etag}"',
      'updated': '2026-12-0${(_etag % 9) + 1}T10:00:00.000Z',
    };
    events.putIfAbsent(calendarId, () => {})[id] = stored;
    _changedAt['$calendarId/$id'] = ++_clock;
    return stored;
  }

  /// Someone edits fields of an event in Google.
  GJ edit(String calendarId, String id, GJ fields) =>
      put(calendarId, {...event(calendarId, id)!, ...fields});

  /// Someone deletes an event in Google.
  GJ cancel(String calendarId, String id) =>
      edit(calendarId, id, {'status': 'cancelled'});

  Future<http.Response> _handle(http.Request request) async {
    final segments = request.url.pathSegments.skip(2).toList();
    requests.add('${request.method} /${segments.join('/')}');
    final body = request.body.isEmpty
        ? const <String, Object?>{}
        : jsonDecode(request.body) as GJ;
    final m = request.method;
    bodies['$m /${segments.join('/')}'] = body;
    try {
      if (segments case ['users', 'me', 'calendarList']) {
        return _json({
          'items': [
            for (final c in calendars.values)
              if (c['deleted'] != true) c,
          ],
        });
      }
      if (segments case ['users', 'me', 'calendarList', final id]) {
        final c = calendars[id] ?? (throw _error(404, 'notFound'));
        if (m == 'DELETE') {
          calendars.remove(id);
          return http.Response('', 204);
        }
        calendars[id] = _merge(c, body);
        return _json(calendars[id]!);
      }
      if (segments case ['calendars'] when m == 'POST') {
        final id = 'cal${++_newCalendar}@group.calendar.google.test';
        calendars[id] = {
          'id': id,
          'summary': body['summary'],
          'accessRole': 'owner',
          'backgroundColor': '#a4bdfc',
          'timeZone': body['timeZone'],
        };
        return _json({'id': id, 'summary': body['summary']});
      }
      if (segments case ['calendars', final id]) {
        final c = calendars[id] ?? (throw _error(404, 'notFound'));
        if (m == 'DELETE') {
          calendars.remove(id);
          events.remove(id);
          return http.Response('', 204);
        }
        calendars[id] = _merge(c, body);
        return _json(calendars[id]!);
      }
      if (segments case ['calendars', final cal, 'events']) {
        if (!calendars.containsKey(cal)) throw _error(404, 'notFound');
        if (m == 'POST') {
          final id = body['id']! as String;
          if (event(cal, id) != null) throw _error(409, 'duplicate');
          return _json(put(cal, body));
        }
        return _list(cal, request.url.queryParameters);
      }
      if (segments case ['calendars', final cal, 'events', final id, 'move']) {
        final destination = request.url.queryParameters['destination']!;
        final e = event(cal, id) ?? (throw _error(404, 'notFound'));
        cancel(cal, id);
        return _json(put(destination, {...e}..remove('status')));
      }
      if (segments case ['calendars', final cal, 'events', final id]) {
        var e = event(cal, id) ?? _instance(cal, id);
        if (e == null) throw _error(404, 'notFound');
        final ifMatch = request.headers['If-Match'];
        if (ifMatch != null && ifMatch != e['etag']) {
          throw _error(412, 'conditionNotMet');
        }
        switch (m) {
          case 'GET':
            return _json(e);
          case 'DELETE':
            if (e['status'] == 'cancelled') throw _error(410, 'deleted');
            put(cal, {...e, 'status': 'cancelled'});
            return http.Response('', 204);
          case 'PATCH':
            e = put(cal, _merge(e, body));
            return _json(e);
        }
      }
      throw _error(400, 'badRequest');
    } on http.Response catch (r) {
      return r;
    }
  }

  /// A not yet materialized instance `<master>_<suffix>` of a series.
  GJ? _instance(String cal, String id) {
    final cut = id.lastIndexOf('_');
    if (cut < 0) return null;
    final master = event(cal, id.substring(0, cut));
    if (master == null || master['recurrence'] == null) return null;
    final suffix = id.substring(cut + 1);
    final GJ original;
    if (suffix.contains('T')) {
      final s = suffix;
      original = {
        'dateTime':
            '${s.substring(0, 4)}-${s.substring(4, 6)}-${s.substring(6, 8)}'
            'T${s.substring(9, 11)}:${s.substring(11, 13)}:'
            '${s.substring(13, 15)}Z',
      };
    } else {
      original = {
        'date':
            '${suffix.substring(0, 4)}-${suffix.substring(4, 6)}-'
            '${suffix.substring(6, 8)}',
      };
    }
    return {
      ...master,
      'id': id,
      'recurringEventId': master['id'],
      'originalStartTime': original,
      'etag': master['etag'],
    }..remove('recurrence');
  }

  http.Response _list(String cal, Map<String, String> query) {
    final token = query['syncToken'];
    if (token != null && expireTokens) {
      expireTokens = false;
      throw _error(410, 'fullSyncRequired');
    }
    final after = token == null ? 0 : int.parse(token.substring(4));
    final items = [
      for (final MapEntry(key: id, value: e)
          in (events[cal] ?? const <String, GJ>{}).entries)
        if ((_changedAt['$cal/$id'] ?? 0) > after &&
            (token != null || e['status'] != 'cancelled'))
          e,
    ];
    return _json({'items': items, 'nextSyncToken': 'tok-$_clock'});
  }

  static GJ _merge(GJ target, GJ patch) {
    final result = {...target};
    for (final MapEntry(:key, :value) in patch.entries) {
      if (value == null) {
        result.remove(key);
      } else if (value is Map && result[key] is Map) {
        result[key] = _merge(
          (result[key]! as Map).cast<String, Object?>(),
          value.cast<String, Object?>(),
        );
      } else {
        result[key] = value;
      }
    }
    return result;
  }

  static http.Response _error(int status, String reason) => http.Response(
    jsonEncode({
      'error': {
        'code': status,
        'message': reason,
        'errors': [
          {'reason': reason},
        ],
      },
    }),
    status,
  );

  static http.Response _json(Object value) => http.Response(
    jsonEncode(value),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}
