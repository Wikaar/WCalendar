import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:wcalendar/features/sync/data/api_client.dart';

typedef Json = Map<String, Object?>;

/// An in-memory stand-in for the sync API (docs/API_CONTRACT.md → Sync) with
/// the same rules as the server: client ids, versions, idempotent mutation
/// ids, a cursor feed and snapshots.
final class FakeSyncServer {
  FakeSyncServer() {
    // A new account has a default calendar and categories.
    _write('calendar', {
      'id': defaultCalendarId,
      'name': 'Личный',
      'colorHex': '#20A66A',
      'isDefault': true,
      'isArchived': false,
      'role': 'OWNER',
    });
    for (var i = 0; i < 8; i++) {
      _write('category', {
        'id': 'server-category-$i',
        'name': 'Категория $i',
        'colorHex': '#2878F0',
        'sortOrder': i,
        'isDefault': true,
      });
    }
  }

  static const userId = 'user-1';
  static const defaultCalendarId = 'server-calendar';

  /// Current rows by `type:id` (deleted rows have `deleted: true`).
  final rows = <String, Json>{};
  final _feed = <(int, String, String)>[];
  final _mutations = <String, Json>{};
  var _cursor = 0;

  /// Requests received, as `METHOD path`.
  final requests = <String>[];

  /// When set, the next mutation batch is applied but the response is lost.
  bool loseNextResponse = false;

  /// Extra endpoints by `METHOD /path` (without `/api/v1`): return the JSON
  /// body, or throw an [http.Response] to answer with an error.
  final routes = <String, Object? Function(http.Request request)>{};

  /// When set, every request fails as if offline.
  bool offline = false;

  /// The HTTP client of the app talking to this server.
  http.Client get httpClient => MockClient(_handle);

  ApiClient client() => ApiClient(
    server: Uri.parse('https://calendar.test'),
    client: httpClient,
    tokens: AuthTokens(
      accessToken: 'token',
      accessTokenExpiresAt: DateTime.utc(2100),
      refreshToken: 'refresh',
    ),
  );

  Json? row(String type, String id) => rows['$type:$id'];

  /// Another device (or member) changes a row on the server.
  Json edit(String type, String id, Json fields) {
    final current = rows['$type:$id']!;
    return _write(type, {...current, ...fields});
  }

  Json create(String type, Json fields) => _write(type, fields);

  void delete(String type, String id) =>
      _write(type, {...rows['$type:$id']!, 'deleted': true});

  Json _write(String type, Json fields) {
    final key = '$type:${fields['id']}';
    final old = rows[key];
    final now = DateTime.utc(2026, 12, 3, 12).toIso8601String();
    final row = <String, Object?>{
      ...fields,
      'version': ((old?['version'] as int?) ?? 0) + 1,
      'createdAt': old?['createdAt'] ?? now,
      'updatedAt': now,
    };
    rows[key] = row;
    _feed.add((++_cursor, type, fields['id']! as String));
    return row;
  }

  Future<http.Response> _handle(http.Request request) async {
    requests.add('${request.method} ${request.url.path}');
    if (offline) throw http.ClientException('offline');
    final path = request.url.path.replaceFirst('/api/v1', '');
    final query = request.url.queryParameters;
    final route = routes['${request.method} $path'];
    if (route != null) {
      try {
        return _json(route(request) ?? const <String, Object?>{});
      } on http.Response catch (error) {
        return error;
      }
    }
    if (request.method == 'POST' &&
        (path == '/auth/login' || path == '/auth/register')) {
      final body = jsonDecode(request.body) as Json;
      return _json({
        'user': {
          'id': userId,
          'email': body['email'],
          'displayName': 'Анна',
          'emailVerified': true,
        },
        'accessToken': 'token',
        'accessTokenExpiresAt': '2100-01-01T00:00:00Z',
        'refreshToken': 'refresh',
      });
    }
    if (request.method == 'POST' && path == '/auth/logout') {
      return http.Response('', 204);
    }
    if (request.method == 'GET' && path == '/sync/changes') {
      return _json(_changes(int.parse(query['afterCursor'] ?? '0')));
    }
    if (request.method == 'GET' && path == '/sync/snapshot') {
      return _json({
        'items': [
          for (final MapEntry(:key, :value) in rows.entries)
            if (value['deleted'] != true)
              {'entityType': key.split(':').first, 'entity': value},
        ],
        'cursor': _cursor,
        'nextPageToken': null,
      });
    }
    if (request.method == 'POST' && path == '/sync/mutations') {
      final body = jsonDecode(request.body) as Json;
      final results = [
        for (final m in (body['mutations']! as List<Object?>).cast<Json>())
          _mutate(m),
      ];
      if (loseNextResponse) {
        loseNextResponse = false;
        throw http.ClientException('connection reset');
      }
      return _json({'results': results});
    }
    return http.Response('{"code":"NOT_FOUND"}', 404);
  }

  Json _changes(int after) {
    final latest = <String, (int, String, String)>{};
    for (final c in _feed.where((c) => c.$1 > after)) {
      latest['${c.$2}:${c.$3}'] = c;
    }
    final ordered = latest.values.toList()..sort((a, b) => a.$1 - b.$1);
    return {
      'changes': [
        for (final (cursor, type, id) in ordered)
          {
            'cursor': cursor,
            'entityType': type,
            'entityId': id,
            'operation': rows['$type:$id']!['deleted'] == true
                ? 'DELETE'
                : 'UPSERT',
            'entity': rows['$type:$id']!['deleted'] == true
                ? null
                : rows['$type:$id'],
          },
      ],
      'nextCursor': ordered.isEmpty ? after : ordered.last.$1,
      'hasMore': false,
    };
  }

  Json _mutate(Json m) {
    final key = m['clientMutationId']! as String;
    final stored = _mutations[key];
    if (stored != null) return {...stored, 'status': 'duplicate'};
    final type = m['entityType']! as String;
    final id = m['entityId']! as String;
    final op = m['operation']! as String;
    final current = rows['$type:$id'];
    Json result;
    if (op == 'CREATE') {
      if (current != null) {
        return {
          'clientMutationId': key,
          'status': 'conflict',
          'current': current,
        };
      }
      if (type == 'exclusion') {
        final payload = m['payload']! as Json;
        final other = rows.values.where(
          (r) =>
              r['seriesEventId'] == payload['seriesEventId'] &&
              r['originalInstanceKey'] == payload['originalInstanceKey'] &&
              r['deleted'] != true &&
              rows['exclusion:${r['id']}'] == r,
        );
        if (other.isNotEmpty) {
          return {
            'clientMutationId': key,
            'status': 'conflict',
            'current': other.first,
          };
        }
      }
      result = _write(type, {
        'id': id,
        ...(m['payload']! as Json),
        if (type == 'calendar') ...{'role': 'OWNER', 'isDefault': false},
      });
    } else {
      if (current == null) {
        return {
          'clientMutationId': key,
          'status': 'notFound',
          'error': {'code': 'NOT_FOUND', 'message': 'Not found.'},
        };
      }
      if (current['deleted'] == true) {
        if (op == 'DELETE') {
          result = current;
        } else {
          return {
            'clientMutationId': key,
            'status': 'conflict',
            'current': current,
          };
        }
      } else if (current['version'] != m['baseVersion']) {
        return {
          'clientMutationId': key,
          'status': 'conflict',
          'current': current,
          'error': {'code': 'VERSION_CONFLICT', 'message': 'Changed.'},
        };
      } else {
        result = op == 'DELETE'
            ? _write(type, {...current, 'deleted': true})
            : _write(type, {...current, ...(m['payload']! as Json)});
      }
    }
    final response = {
      'clientMutationId': key,
      'entityId': id,
      'status': 'applied',
      'entity': result['deleted'] == true
          ? {'id': id, 'version': result['version'], 'deleted': true}
          : result,
    };
    _mutations[key] = response;
    return response;
  }

  static http.Response _json(Object value) => http.Response(
    jsonEncode(value),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}
