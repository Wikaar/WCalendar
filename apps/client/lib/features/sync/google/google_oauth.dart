import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../data/api_client.dart';
import 'loopback.dart' as loopback;
import 'loopback_receiver.dart';

typedef OAuthJson = Map<String, Object?>;

/// Opens [url] in the system browser.
typedef UrlLauncher = Future<bool> Function(Uri url);

/// A finished Google sign-in: tokens and the profile from `userinfo`.
final class GoogleSignInResult {
  const GoogleSignInResult({required this.tokens, required this.user});

  final AuthTokens tokens;

  /// `id` (`google:<sub>`), `email`, `displayName`, `emailVerified`.
  final OAuthJson user;
}

/// OAuth 2.0 for installed apps with PKCE and a loopback redirect
/// (docs/DECISIONS.md D19): the system browser signs in, Google redirects
/// to `http://127.0.0.1:<port>`, and the app exchanges the code for tokens.
/// The client id and secret of a "Desktop app" client are not secret in
/// this flow (Google documents that); they come from `--dart-define`.
final class GoogleOAuth {
  GoogleOAuth({
    required this.clientId,
    required this.clientSecret,
    required this._client,
    required this._launch,
    LoopbackOpener? openLoopback,
    DateTime Function()? clock,
    Random? random,
  }) : _openLoopback = openLoopback ?? loopback.openLoopback,
       _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure();

  /// Null when the build has no client id (development builds) or the
  /// platform cannot receive a loopback redirect (web).
  static GoogleOAuth? fromEnvironment({
    required http.Client client,
    required UrlLauncher launch,
    DateTime Function()? clock,
  }) {
    if (!loopback.loopbackSupported || _envClientId.isEmpty) return null;
    return GoogleOAuth(
      clientId: _envClientId,
      clientSecret: _envClientSecret,
      client: client,
      launch: launch,
      clock: clock,
    );
  }

  static const _envClientId = String.fromEnvironment('WCAL_GOOGLE_CLIENT_ID');
  static const _envClientSecret = String.fromEnvironment(
    'WCAL_GOOGLE_CLIENT_SECRET',
  );

  static final authEndpoint = Uri.parse(
    'https://accounts.google.com/o/oauth2/v2/auth',
  );
  static final tokenEndpoint = Uri.parse('https://oauth2.googleapis.com/token');
  static final revokeEndpoint = Uri.parse(
    'https://oauth2.googleapis.com/revoke',
  );
  static final userInfoEndpoint = Uri.parse(
    'https://openidconnect.googleapis.com/v1/userinfo',
  );
  static const scopes = [
    'openid',
    'email',
    'profile',
    'https://www.googleapis.com/auth/calendar',
  ];

  final String clientId;
  final String clientSecret;
  final http.Client _client;
  final UrlLauncher _launch;
  final LoopbackOpener _openLoopback;
  final DateTime Function() _clock;
  final Random _random;

  static const _timeout = Duration(seconds: 30);

  /// Runs the browser sign-in. Throws [ApiException] (`ACCESS_DENIED` when
  /// the user declined), [NetworkException], or [TimeoutException] when no
  /// answer came within [wait].
  Future<GoogleSignInResult> signIn({
    required String successPage,
    required String failurePage,
    Duration wait = const Duration(minutes: 5),
  }) async {
    final verifier = _randomString(64);
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');
    final state = _randomString(24);
    final receiver = await _openLoopback(
      successPage: successPage,
      failurePage: failurePage,
    );
    try {
      final redirect = receiver.redirectUri.toString();
      final url = authEndpoint.replace(
        queryParameters: {
          'client_id': clientId,
          'redirect_uri': redirect,
          'response_type': 'code',
          'scope': scopes.join(' '),
          'code_challenge': challenge,
          'code_challenge_method': 'S256',
          'state': state,
          'access_type': 'offline',
          'prompt': 'consent',
        },
      );
      if (!await _launch(url)) {
        throw const ApiException(0, 'BROWSER_FAILED', 'No browser.');
      }
      final result = await receiver.result.timeout(wait);
      if (result['state'] != state) {
        throw const ApiException(400, 'STATE_MISMATCH', 'Unexpected state.');
      }
      final code = result['code'];
      if (code == null) {
        throw ApiException(
          400,
          result['error'] == 'access_denied'
              ? 'ACCESS_DENIED'
              : (result['error'] ?? 'OAUTH_ERROR').toUpperCase(),
          'Google did not grant access.',
        );
      }
      final json = await _tokenRequest({
        'code': code,
        'client_id': clientId,
        'client_secret': clientSecret,
        'redirect_uri': redirect,
        'grant_type': 'authorization_code',
        'code_verifier': verifier,
      });
      // With granular consent the user may untick the calendar.
      final granted = json['scope'] as String?;
      if (granted != null && !granted.split(' ').contains(scopes.last)) {
        throw const ApiException(
          403,
          'CALENDAR_SCOPE_MISSING',
          'Calendar access was not granted.',
        );
      }
      final refreshToken = json['refresh_token'] as String?;
      if (refreshToken == null) {
        throw const ApiException(
          400,
          'NO_REFRESH_TOKEN',
          'Google returned no refresh token.',
        );
      }
      final tokens = _tokens(json, refreshToken);
      return GoogleSignInResult(
        tokens: tokens,
        user: await _userInfo(tokens.accessToken),
      );
    } finally {
      await receiver.close();
    }
  }

  /// A new access token. Throws [ApiException] 401 `INVALID_GRANT` when the
  /// refresh token was revoked or expired (sign in again).
  Future<AuthTokens> refresh(String refreshToken) async {
    final json = await _tokenRequest({
      'client_id': clientId,
      'client_secret': clientSecret,
      'refresh_token': refreshToken,
      'grant_type': 'refresh_token',
    });
    return _tokens(json, json['refresh_token'] as String? ?? refreshToken);
  }

  /// Revokes the grant (sign-out). Errors are ignored: the tokens are
  /// deleted from the device anyway.
  Future<void> revoke(String token) async {
    try {
      await _client
          .post(
            revokeEndpoint,
            headers: {'Content-Type': 'application/x-www-form-urlencoded'},
            body: {'token': token},
          )
          .timeout(_timeout);
    } on Object {
      // Offline or already revoked.
    }
  }

  AuthTokens _tokens(OAuthJson json, String refreshToken) => AuthTokens(
    accessToken: json['access_token']! as String,
    accessTokenExpiresAt: _clock().toUtc().add(
      Duration(seconds: (json['expires_in'] as num?)?.toInt() ?? 3600),
    ),
    refreshToken: refreshToken,
  );

  Future<OAuthJson> _tokenRequest(Map<String, String> form) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            tokenEndpoint,
            headers: {
              'Content-Type': 'application/x-www-form-urlencoded',
              'Accept': 'application/json',
            },
            body: form,
          )
          .timeout(_timeout);
    } on TimeoutException catch (e) {
      throw NetworkException(e);
    } on http.ClientException catch (e) {
      throw NetworkException(e);
    }
    final json = _decode(response);
    if (response.statusCode == 200) return json;
    final error = json['error'] as String? ?? 'HTTP_${response.statusCode}';
    if (error == 'invalid_grant') {
      throw ApiException(
        401,
        'INVALID_GRANT',
        json['error_description'] as String? ?? 'Sign in again.',
      );
    }
    throw ApiException(
      response.statusCode,
      error.toUpperCase(),
      json['error_description'] as String? ?? 'Token request failed.',
    );
  }

  Future<OAuthJson> _userInfo(String accessToken) async {
    final http.Response response;
    try {
      response = await _client
          .get(
            userInfoEndpoint,
            headers: {'Authorization': 'Bearer $accessToken'},
          )
          .timeout(_timeout);
    } on TimeoutException catch (e) {
      throw NetworkException(e);
    } on http.ClientException catch (e) {
      throw NetworkException(e);
    }
    final json = _decode(response);
    if (response.statusCode != 200 || json['sub'] == null) {
      throw ApiException(
        response.statusCode,
        'USERINFO_FAILED',
        'Google did not return the profile.',
      );
    }
    final email = json['email'] as String? ?? '';
    return {
      'id': 'google:${json['sub']}',
      'email': email,
      'displayName': json['name'] as String? ?? email,
      'emailVerified': true,
    };
  }

  static OAuthJson _decode(http.Response response) {
    try {
      final value = jsonDecode(utf8.decode(response.bodyBytes));
      return value is OAuthJson ? value : const {};
    } on FormatException {
      return const {};
    }
  }

  String _randomString(int length) {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    return String.fromCharCodes([
      for (var i = 0; i < length; i++)
        chars.codeUnitAt(_random.nextInt(chars.length)),
    ]);
  }
}
