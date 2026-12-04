import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../../core/storage/preferences.dart';
import '../../../core/storage/token_vault.dart';
import '../../../core/time/clock.dart';
import '../../../core/time/zone.dart';
import '../../../data/db/database.dart';
import '../../../data/providers.dart';
import '../data/api_client.dart';
import '../data/entity_codec.dart';
import '../google/google_api.dart';
import '../google/google_oauth.dart';
import '../google/google_sync_engine.dart';
import 'realtime.dart';
import 'sync_backend.dart';
import 'sync_engine.dart';

/// HTTP client of the sync API; replaced in tests.
final syncHttpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

/// Opens the realtime connection; null disables realtime (tests).
final realtimeConnectorProvider = Provider<RealtimeConnector?>(
  (ref) => connectRealtime,
);

/// Opens a URL in the system browser; replaced in tests.
final browserLauncherProvider = Provider<UrlLauncher>(
  (ref) =>
      (url) => launchUrl(url, mode: LaunchMode.externalApplication),
);

/// "Sign in with Google" (docs/DECISIONS.md D19); null when this build has
/// no Google client id or the platform cannot do it (web).
final googleOAuthProvider = Provider<GoogleOAuth?>(
  (ref) => GoogleOAuth.fromEnvironment(
    client: ref.watch(syncHttpClientProvider),
    launch: ref.watch(browserLauncherProvider),
    clock: ref.watch(clockProvider),
  ),
);

/// Base URL of the Google Calendar API; replaced in tests.
final googleApiBaseProvider = Provider<Uri>((ref) => GoogleApi.defaultBase);

enum SyncPhase { signedOut, idle, syncing, offline, error, signInAgain }

/// Where the account's data lives: a WCalendar server or Google Calendar.
enum AccountProvider { server, google }

/// The signed-in account of this device.
@immutable
final class AccountSession {
  const AccountSession({
    required this.server,
    required this.user,
    required this.tokens,
    this.provider = AccountProvider.server,
  });

  factory AccountSession.fromJson(Json json) => AccountSession(
    // Sessions saved before Google mode have no provider: a server.
    provider: json['provider'] == AccountProvider.google.name
        ? AccountProvider.google
        : AccountProvider.server,
    server: Uri.parse(json['server']! as String),
    user: json['user']! as Json,
    tokens: json['tokens'] == null
        ? null
        : AuthTokens.fromJson(json['tokens']! as Json),
  );

  final AccountProvider provider;

  /// The WCalendar server; for Google, [googleCalendarUrl].
  final Uri server;

  /// `id`, `email`, `displayName`, `emailVerified`, …
  final Json user;

  /// Null when the session ended on the server (sign in again).
  final AuthTokens? tokens;

  String get userId => user['id']! as String;
  String get email => user['email'] as String? ?? '';
  String get displayName => user['displayName'] as String? ?? '';
  bool get emailVerified => user['emailVerified'] == true;
  bool get isGoogle => provider == AccountProvider.google;

  static final googleCalendarUrl = Uri.parse('https://calendar.google.com');

  AccountSession copyWith({Json? user, AuthTokens? tokens, bool? dropTokens}) =>
      AccountSession(
        provider: provider,
        server: server,
        user: user ?? this.user,
        tokens: dropTokens == true ? null : tokens ?? this.tokens,
      );

  Json toJson() => {
    'provider': provider.name,
    'server': server.toString(),
    'user': user,
    'tokens': tokens?.toJson(),
  };
}

@immutable
final class AccountState {
  const AccountState({
    this.session,
    this.status = SyncPhase.signedOut,
    this.lastSyncAt,
  });

  final AccountSession? session;
  final SyncPhase status;
  final DateTime? lastSyncAt;

  AccountState copyWith({
    AccountSession? session,
    SyncPhase? status,
    DateTime? lastSyncAt,
  }) => AccountState(
    session: session ?? this.session,
    status: status ?? this.status,
    lastSyncAt: lastSyncAt ?? this.lastSyncAt,
  );
}

/// Result of a sign-in that still has to decide what happens to this
/// device's own data ([AccountController.completeLink]).
final class PendingLink {
  PendingLink._(this._backend, this._session);
  final SyncBackend _backend;
  final AccountSession _session;
}

/// Account, sign-in and the sync loop (docs/DECISIONS.md D14): syncs on
/// start, shortly after local changes, on realtime hints and every few
/// minutes.
final class AccountController extends Notifier<AccountState> {
  static const _prefsKey = 'account.session';
  static const _debounce = Duration(seconds: 2);
  static const _period = Duration(minutes: 5);

  ApiClient? _api;
  SyncBackend? _engine;
  RealtimeLink? _realtime;
  Timer? _debounceTimer;
  Timer? _periodic;
  StreamSubscription<Object?>? _changes;
  Future<void>? _running;
  bool _again = false;

  AppDatabase get _db => ref.read(databaseProvider);

  /// The signed-in API client, for online-only features (sharing, imports);
  /// null in Google mode.
  ApiClient? get api => _api;

  @override
  AccountState build() {
    ref.onDispose(_stop);
    final raw = ref.read(sharedPreferencesProvider).getString(_prefsKey);
    if (raw == null) return const AccountState();
    AccountSession session;
    try {
      final json = jsonDecode(raw) as Json;
      session = AccountSession.fromJson(json);
      if (json['tokens'] != null) {
        // Before 0.6 the tokens were kept here: move them to the vault.
        _save(session);
      } else {
        final stored = ref.read(tokenVaultProvider).read();
        if (stored != null) {
          session = session.copyWith(
            tokens: AuthTokens.fromJson(jsonDecode(stored) as Json),
          );
        }
      }
    } on Object {
      return const AccountState();
    }
    if (session.tokens == null) {
      return AccountState(session: session, status: SyncPhase.signInAgain);
    }
    scheduleMicrotask(() => _start(session));
    return AccountState(session: session, status: SyncPhase.idle);
  }

  ApiClient _client(Uri server, AuthTokens? tokens) => ApiClient(
    server: server,
    client: ref.read(syncHttpClientProvider),
    tokens: tokens,
    clock: ref.read(clockProvider),
    onTokens: _onTokens,
  );

  void _onTokens(AuthTokens? tokens) {
    final session = state.session;
    if (session == null) return;
    final next = tokens == null
        ? session.copyWith(dropTokens: true)
        : session.copyWith(tokens: tokens);
    _save(next);
    state = state.copyWith(
      session: next,
      status: tokens == null ? SyncPhase.signInAgain : null,
    );
  }

  /// The session without tokens goes to preferences, the tokens to the
  /// platform keystore (docs/DECISIONS.md D16).
  void _save(AccountSession? session) {
    final prefs = ref.read(sharedPreferencesProvider);
    final vault = ref.read(tokenVaultProvider);
    final tokens = session?.tokens;
    unawaited(vault.write(tokens == null ? null : jsonEncode(tokens.toJson())));
    if (session == null) {
      unawaited(prefs.remove(_prefsKey));
    } else {
      final json = session.toJson()..remove('tokens');
      unawaited(prefs.setString(_prefsKey, jsonEncode(json)));
    }
  }

  GoogleApi _googleClient(
    AuthTokens? tokens, {
    void Function(AuthTokens? tokens)? onTokens,
  }) {
    final oauth = ref.read(googleOAuthProvider);
    return GoogleApi(
      client: ref.read(syncHttpClientProvider),
      tokens: tokens,
      refresh: (refreshToken) => oauth == null
          ? Future.error(
              const ApiException(401, 'INVALID_GRANT', 'Sign in again.'),
            )
          : oauth.refresh(refreshToken),
      onTokens: onTokens,
      clock: ref.read(clockProvider),
      base: ref.read(googleApiBaseProvider),
    );
  }

  GoogleSyncEngine _googleEngine(GoogleApi api, AccountSession session) =>
      GoogleSyncEngine(
        _db,
        api,
        accountId: session.userId,
        timeZone: ref.read(displayTimeZoneIdProvider),
        clock: ref.read(clockProvider),
      );

  Future<void> _start(AccountSession session) async {
    _stop();
    final db = _db;
    final SyncBackend engine;
    ApiClient? api;
    if (session.isGoogle) {
      // Google mode: no realtime channel; sync on start, after changes and
      // every few minutes.
      engine = _googleEngine(
        _googleClient(session.tokens, onTokens: _onTokens),
        session,
      );
    } else {
      api = _client(session.server, session.tokens);
      _api = api;
      engine = SyncEngine(db, api, userId: session.userId);
    }
    _engine = engine;
    final last = await engine.meta(SyncKeys.lastSyncAt);
    // Disposed or restarted meanwhile (sign-out, app closing, tests).
    if (!ref.mounted || !identical(_engine, engine)) return;
    if (last != null) {
      state = state.copyWith(lastSyncAt: DateTime.tryParse(last));
    }
    _changes = db
        .tableUpdates(
          TableUpdateQuery.onAllTables([
            db.calendars,
            db.categories,
            db.events,
            db.eventExclusions,
            db.tasks,
          ]),
        )
        .listen((_) => _schedule());
    _periodic = Timer.periodic(_period, (_) => unawaited(syncNow()));
    final connect = ref.read(realtimeConnectorProvider);
    if (connect != null && api != null) {
      _realtime = RealtimeLink(
        connect: connect,
        url: api.realtimeUrl,
        onHint: _schedule,
        onConnected: () => unawaited(syncNow()),
      )..start();
    }
    await syncNow();
  }

  void _stop() {
    _debounceTimer?.cancel();
    _periodic?.cancel();
    unawaited(_changes?.cancel());
    _realtime?.stop();
    _debounceTimer = null;
    _periodic = null;
    _changes = null;
    _realtime = null;
    _engine = null;
    _api = null;
  }

  void _schedule() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_debounce, () => unawaited(syncNow()));
  }

  /// Runs one sync now (or right after the one in progress).
  Future<void> syncNow() {
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = _syncLoop().whenComplete(() => _running = null);
  }

  Future<void> _syncLoop() async {
    do {
      _again = false;
      final engine = _engine;
      if (engine == null || state.session?.tokens == null) return;
      state = state.copyWith(status: SyncPhase.syncing);
      try {
        final now = ref.read(clockProvider)();
        await engine.sync(now: now);
        state = state.copyWith(status: SyncPhase.idle, lastSyncAt: now);
      } on NetworkException {
        state = state.copyWith(status: SyncPhase.offline);
        return;
      } on ApiException catch (e) {
        state = state.copyWith(
          status: e.isUnauthorized ? SyncPhase.signInAgain : SyncPhase.error,
        );
        if (e.isUnauthorized) _stop();
        return;
      } on Object catch (e, stack) {
        debugPrint('Sync failed: $e\n$stack');
        state = state.copyWith(status: SyncPhase.error);
        return;
      }
    } while (_again);
  }

  /// Signs in ([register] false) or creates an account. Returns a
  /// [PendingLink] when this device has its own data and the user must
  /// choose what happens to it; otherwise the device is linked already.
  /// Throws [ApiException] or [NetworkException].
  Future<PendingLink?> signIn({
    required Uri server,
    required String email,
    required String password,
    bool register = false,
    String? displayName,
    String? timezone,
    String? deviceName,
  }) async {
    final api = _client(server, null);
    final response = await api.authenticate(
      register ? '/auth/register' : '/auth/login',
      {
        'email': email.trim(),
        'password': password,
        if (register) 'displayName': displayName?.trim(),
        'timezone': ?timezone,
        'deviceName': deviceName ?? _deviceName(),
      },
    );
    final session = AccountSession(
      server: server,
      user: response['user']! as Json,
      tokens: api.tokens,
    );
    return _linkOrAsk(SyncEngine(_db, api, userId: session.userId), session);
  }

  /// Signs in with Google in the system browser ([successPage] and
  /// [failurePage] are shown there afterwards). Like [signIn], returns a
  /// [PendingLink] when this device's own data needs a decision. Throws
  /// [ApiException] (`ACCESS_DENIED`: declined), [NetworkException] or
  /// `TimeoutException`.
  Future<PendingLink?> signInWithGoogle({
    required String successPage,
    required String failurePage,
  }) async {
    final oauth = ref.read(googleOAuthProvider);
    if (oauth == null) {
      throw const ApiException(0, 'GOOGLE_UNAVAILABLE', 'Not configured.');
    }
    final result = await oauth.signIn(
      successPage: successPage,
      failurePage: failurePage,
    );
    final session = AccountSession(
      provider: AccountProvider.google,
      server: AccountSession.googleCalendarUrl,
      user: result.user,
      tokens: result.tokens,
    );
    return _linkOrAsk(
      _googleEngine(_googleClient(result.tokens), session),
      session,
    );
  }

  Future<PendingLink?> _linkOrAsk(
    SyncBackend engine,
    AccountSession session,
  ) async {
    final linkedTo = await engine.meta(SyncKeys.account);
    if (linkedTo == session.userId) {
      await _activate(session);
      return null;
    }
    if (linkedTo == null && await engine.hasLocalData()) {
      return PendingLink._(engine, session);
    }
    // Data of another account (whose session ended) is never merged.
    await engine.link(keepLocal: linkedTo == null);
    await _activate(session);
    return null;
  }

  /// Finishes a sign-in: [keepLocal] uploads this device's data to the
  /// account, otherwise it is replaced by the account's.
  Future<void> completeLink(
    PendingLink pending, {
    required bool keepLocal,
  }) async {
    await pending._backend.link(keepLocal: keepLocal);
    await _activate(pending._session);
  }

  Future<void> _activate(AccountSession session) async {
    _save(session);
    state = AccountState(session: session, status: SyncPhase.idle);
    await _start(session);
  }

  /// Ends the session and removes the account's data from this device.
  Future<void> signOut() async {
    final session = state.session;
    final api = _api;
    _stop();
    final googleToken = session?.tokens?.refreshToken;
    if (session != null && session.isGoogle && googleToken != null) {
      await ref.read(googleOAuthProvider)?.revoke(googleToken);
    } else if (api != null && session?.tokens != null) {
      try {
        await api.post(
          '/auth/logout',
          body: {'refreshToken': session!.tokens!.refreshToken},
          auth: false,
        );
      } on Object catch (e) {
        debugPrint('Logout request failed: $e');
      }
    }
    await clearLocalData(_db);
    final seed = _db.seed;
    if (seed != null) await _db.transaction(() => seed.apply(_db));
    _save(null);
    state = const AccountState();
  }

  Future<void> resolve(
    SyncConflictRow conflict, {
    required bool keepMine,
  }) async {
    final engine = _engine;
    if (engine == null) return;
    await engine.resolve(conflict, keepMine: keepMine);
    unawaited(syncNow());
  }

  /// Sends the verification email again.
  Future<void> resendVerification() async {
    await _api?.post('/auth/verify-email/resend');
  }

  /// Refreshes the profile (e.g. after the email was verified elsewhere).
  Future<void> refreshProfile() async {
    final api = _api;
    final session = state.session;
    if (api == null || session == null) return;
    final user = await api.get('/auth/me') as Json;
    final next = session.copyWith(user: user);
    _save(next);
    state = state.copyWith(session: next);
  }

  static String _deviceName() => switch (defaultTargetPlatform) {
    _ when kIsWeb => 'Web',
    TargetPlatform.android => 'Android',
    TargetPlatform.windows => 'Windows',
    final other => other.name,
  };
}

final accountControllerProvider =
    NotifierProvider<AccountController, AccountState>(AccountController.new);

/// Number of local changes waiting to be sent.
final pendingChangesProvider = StreamProvider<int>((ref) {
  final db = ref.watch(databaseProvider);
  return db
      .customSelect(
        'SELECT COUNT(DISTINCT entity_type || entity_id) AS n FROM outbox',
        // Trigger writes are not reported by Drift: re-count on any write
        // to the synced tables instead.
        readsFrom: {
          db.outbox,
          db.calendars,
          db.categories,
          db.events,
          db.eventExclusions,
          db.tasks,
        },
      )
      .watchSingle()
      .map((row) => row.read<int>('n'));
});

final syncConflictsProvider = StreamProvider<List<SyncConflictRow>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.select(db.syncConflicts).watch();
});

/// Unauthenticated requests for email links (verify, reset) against [server].
Future<void> postPublic(
  http.Client client,
  Uri server,
  String path,
  Json body,
) => ApiClient(
  server: server,
  client: client,
).post(path, body: body, auth: false);
