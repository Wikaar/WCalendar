import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../data/api_client.dart';

/// Gets a new access token for a refresh token (`GoogleOAuth.refresh`).
typedef TokenRefresher = Future<AuthTokens> Function(String refreshToken);

/// HTTP client of the Google Calendar API v3. Errors are the same
/// [ApiException] / [NetworkException] as with the WCalendar server, so the
/// sync loop treats both alike. The access token is refreshed before it
/// expires and once after a 401; a refused refresh (`INVALID_GRANT`) drops
/// the tokens and surfaces as a 401 (sign in again).
final class GoogleApi {
  GoogleApi({
    required this._client,
    required this._tokens,
    required TokenRefresher refresh,
    this.onTokens,
    DateTime Function()? clock,
    Uri? base,
  }) : _refresher = refresh,
       _clock = clock ?? DateTime.now,
       base = base ?? defaultBase;

  static final defaultBase = Uri.parse(
    'https://www.googleapis.com/calendar/v3',
  );

  final Uri base;
  final http.Client _client;
  final TokenRefresher _refresher;
  final DateTime Function() _clock;

  /// Called after a refresh, or with null when the grant ended.
  final void Function(AuthTokens? tokens)? onTokens;

  AuthTokens? _tokens;
  Future<void>? _refreshing;

  AuthTokens? get tokens => _tokens;

  static const _timeout = Duration(seconds: 30);

  /// Reasons Google gives (with 403) when a quota or rate limit is hit;
  /// reported as 429 so callers simply retry later.
  static const _rateLimited = {
    'rateLimitExceeded',
    'userRateLimitExceeded',
    'quotaExceeded',
    'dailyLimitExceeded',
  };

  Uri url(List<String> segments, [Map<String, String>? query]) => base.replace(
    pathSegments: [...base.pathSegments, ...segments],
    queryParameters: query == null || query.isEmpty ? null : query,
  );

  Future<Object?> get(List<String> path, {Map<String, String>? query}) =>
      _send('GET', path, query: query);

  Future<Object?> post(
    List<String> path, {
    Map<String, String>? query,
    Object? body,
  }) => _send('POST', path, query: query, body: body);

  /// PATCH semantics: only the given fields change, `null` clears one.
  /// [ifMatch] (an ETag) makes Google answer 412 when the event changed.
  Future<Object?> patch(
    List<String> path, {
    Map<String, String>? query,
    Object? body,
    String? ifMatch,
  }) => _send('PATCH', path, query: query, body: body, ifMatch: ifMatch);

  Future<Object?> delete(List<String> path) => _send('DELETE', path);

  Future<void> _ensureFresh() async {
    final tokens = _tokens;
    if (tokens == null) {
      throw const ApiException(401, 'UNAUTHORIZED', 'Not signed in.');
    }
    final soon = _clock().toUtc().add(const Duration(seconds: 60));
    if (tokens.accessTokenExpiresAt.isBefore(soon)) await refresh();
  }

  /// Gets a new access token. Concurrent callers share one request.
  Future<void> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    final tokens = _tokens;
    if (tokens == null) {
      throw const ApiException(401, 'UNAUTHORIZED', 'Not signed in.');
    }
    try {
      final next = await _refresher(tokens.refreshToken);
      _tokens = next;
      onTokens?.call(next);
    } on ApiException catch (e) {
      if (e.isUnauthorized) {
        _tokens = null;
        onTokens?.call(null);
      }
      rethrow;
    }
  }

  Future<Object?> _send(
    String method,
    List<String> path, {
    Map<String, String>? query,
    Object? body,
    String? ifMatch,
    bool retried = false,
  }) async {
    await _ensureFresh();
    final request = http.Request(method, url(path, query))
      ..headers['Accept'] = 'application/json'
      ..headers['Authorization'] = 'Bearer ${_tokens!.accessToken}';
    if (ifMatch != null) request.headers['If-Match'] = ifMatch;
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
    final status = response.statusCode;
    if (status >= 200 && status < 300) return json;

    if (status == 401 && !retried) {
      await refresh();
      return _send(
        method,
        path,
        query: query,
        body: body,
        ifMatch: ifMatch,
        retried: true,
      );
    }
    throw googleError(status, json);
  }

  /// Converts Google's error body
  /// (`{"error": {"code", "message", "status", "errors": [{"reason"}]}}`).
  static ApiException googleError(int status, Object? json) {
    final error = json is Map<String, Object?> ? json['error'] : null;
    final details = error is Map<String, Object?>
        ? error
        : const <String, Object?>{};
    final reasons = details['errors'];
    final reason = reasons is List && reasons.isNotEmpty && reasons.first is Map
        ? (reasons.first as Map)['reason'] as String?
        : null;
    final code = reason ?? details['status'] as String? ?? 'HTTP_$status';
    return ApiException(
      status == 403 && _rateLimited.contains(reason) ? 429 : status,
      code,
      details['message'] as String? ?? 'Google Calendar request failed.',
    );
  }
}
