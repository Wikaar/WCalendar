import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// A response of the WCalendar server that is not a success
/// (docs/API_CONTRACT.md → Error format).
final class ApiException implements Exception {
  const ApiException(this.status, this.code, this.message, {this.errors});

  final int status;

  /// Stable machine-readable code (`VERSION_CONFLICT`, `INVALID_CREDENTIALS`…).
  final String code;
  final String message;
  final Map<String, Object?>? errors;

  bool get isUnauthorized => status == 401;

  @override
  String toString() => 'ApiException($status $code: $message)';
}

/// The server could not be reached (offline, DNS, TLS, timeout).
final class NetworkException implements Exception {
  const NetworkException(this.cause);
  final Object cause;
  @override
  String toString() => 'NetworkException: $cause';
}

/// Tokens of a signed-in device (docs/DECISIONS.md D13).
final class AuthTokens {
  const AuthTokens({
    required this.accessToken,
    required this.accessTokenExpiresAt,
    required this.refreshToken,
  });

  factory AuthTokens.fromJson(Map<String, Object?> json) => AuthTokens(
    accessToken: json['accessToken']! as String,
    accessTokenExpiresAt: DateTime.parse(
      json['accessTokenExpiresAt']! as String,
    ),
    refreshToken: json['refreshToken']! as String,
  );

  final String accessToken;
  final DateTime accessTokenExpiresAt;
  final String refreshToken;

  Map<String, Object?> toJson() => {
    'accessToken': accessToken,
    'accessTokenExpiresAt': accessTokenExpiresAt.toUtc().toIso8601String(),
    'refreshToken': refreshToken,
  };
}

/// Normalizes what the user typed as the server address: adds `https://`
/// when no scheme is given and drops a trailing slash or `/api/v1`.
Uri? parseServerUrl(String input) {
  var text = input.trim();
  if (text.isEmpty) return null;
  if (!text.contains('://')) text = 'https://$text';
  final uri = Uri.tryParse(text);
  if (uri == null ||
      !(uri.scheme == 'https' || uri.scheme == 'http') ||
      uri.host.isEmpty) {
    return null;
  }
  var path = uri.path;
  if (path.endsWith('/')) path = path.substring(0, path.length - 1);
  if (path.endsWith('/api/v1')) path = path.substring(0, path.length - 7);
  return uri.replace(path: path, query: null, fragment: null);
}

/// HTTP client of the WCalendar API. Refreshes the access token when it is
/// about to expire or the server answers 401, once per request.
final class ApiClient {
  ApiClient({
    required this.server,
    required this._client,
    this._tokens,
    this.onTokens,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Uri server;
  final http.Client _client;
  final DateTime Function() _clock;

  /// Called after the tokens changed (sign-in, refresh) or were dropped
  /// (`null`: the session ended on the server; sign in again).
  final void Function(AuthTokens? tokens)? onTokens;

  AuthTokens? _tokens;
  Future<void>? _refreshing;

  AuthTokens? get tokens => _tokens;

  static const _timeout = Duration(seconds: 30);

  Uri url(String path, [Map<String, String>? query]) => server.replace(
    path: '${server.path}/api/v1$path',
    queryParameters: query == null || query.isEmpty ? null : query,
  );

  /// The realtime WebSocket address with the current access token.
  Future<Uri> realtimeUrl() async {
    await _ensureFresh();
    final http = url('/realtime', {'access_token': _tokens!.accessToken});
    return http.replace(scheme: http.scheme == 'https' ? 'wss' : 'ws');
  }

  Future<Object?> get(String path, {Map<String, String>? query}) =>
      _send('GET', path, query: query);

  Future<Object?> post(
    String path, {
    Object? body,
    Map<String, String>? headers,
    bool auth = true,
  }) => _send('POST', path, body: body, headers: headers, auth: auth);

  Future<Object?> patch(String path, {Object? body}) =>
      _send('PATCH', path, body: body);

  Future<Object?> delete(String path) => _send('DELETE', path);

  /// Signs in or registers ([path] `/auth/login` or `/auth/register`) and
  /// keeps the returned tokens. Returns the response (tokens and `user`).
  Future<Map<String, Object?>> authenticate(
    String path,
    Map<String, Object?> body,
  ) async {
    final json = await _send(
      'POST',
      path,
      body: body,
      auth: false,
    ) as Map<String, Object?>;
    _setTokens(AuthTokens.fromJson(json));
    return json;
  }

  void _setTokens(AuthTokens? tokens) {
    _tokens = tokens;
    onTokens?.call(tokens);
  }

  Future<void> _ensureFresh() async {
    final tokens = _tokens;
    if (tokens == null) {
      throw const ApiException(401, 'UNAUTHORIZED', 'Not signed in.');
    }
    final soon = _clock().toUtc().add(const Duration(seconds: 30));
    if (tokens.accessTokenExpiresAt.isBefore(soon)) await refresh();
  }

  /// Rotates the refresh token. Concurrent callers share one request.
  Future<void> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    final tokens = _tokens;
    if (tokens == null) {
      throw const ApiException(401, 'UNAUTHORIZED', 'Not signed in.');
    }
    try {
      final json = await _send(
        'POST',
        '/auth/refresh',
        body: {'refreshToken': tokens.refreshToken},
        auth: false,
      ) as Map<String, Object?>;
      _setTokens(AuthTokens.fromJson(json));
    } on ApiException catch (e) {
      if (e.isUnauthorized) _setTokens(null);
      rethrow;
    }
  }

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    Map<String, String>? headers,
    bool auth = true,
    bool retried = false,
  }) async {
    if (auth) await _ensureFresh();
    final request = http.Request(method, url(path, query))
      ..headers['Accept'] = 'application/json';
    if (headers != null) request.headers.addAll(headers);
    if (auth) {
      request.headers['Authorization'] = 'Bearer ${_tokens!.accessToken}';
    }
    if (body != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.body = jsonEncode(body);
    }

    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await _client.send(request).timeout(_timeout),
      ).timeout(_timeout);
    } on TimeoutException catch (e) {
      throw NetworkException(e);
    } on http.ClientException catch (e) {
      throw NetworkException(e);
    }

    final text = response.bodyBytes.isEmpty
        ? ''
        : utf8.decode(response.bodyBytes, allowMalformed: true);
    Object? json;
    if (text.isNotEmpty) {
      try {
        json = jsonDecode(text);
      } on FormatException {
        json = null;
      }
    }
    if (response.statusCode >= 200 && response.statusCode < 300) return json;

    if (response.statusCode == 401 && auth && !retried) {
      await refresh();
      return _send(
        method,
        path,
        query: query,
        body: body,
        headers: headers,
        auth: auth,
        retried: true,
      );
    }
    final error = json is Map<String, Object?>
        ? json
        : const <String, Object?>{};
    throw ApiException(
      response.statusCode,
      error['code'] as String? ?? 'HTTP_${response.statusCode}',
      error['message'] as String? ?? 'Request failed.',
      errors: error['errors'] as Map<String, Object?>?,
    );
  }
}
