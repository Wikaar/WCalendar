import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../../core/storage/preferences.dart';
import '../../../core/storage/token_vault.dart';
import '../../../core/time/clock.dart';
import '../../../data/db/database.dart';
import '../../../data/providers.dart';
import '../data/api_client.dart';
import '../data/entity_codec.dart';
import 'realtime.dart';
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

enum SyncPhase { signedOut, idle, syncing, offline, error, signInAgain }

/// The signed-in account of this device.
@immutable
final class AccountSession {
  const AccountSession({
    required this.server,
    required this.user,
    required this.tokens,
  });

  factory AccountSession.fromJson(Json json) => AccountSession(
    server: Uri.parse(json['server']! as String),
    user: json['user']! as Json,
    tokens: json['tokens'] == null
        ? null
        : AuthTokens.fromJson(json['tokens']! as Json),
  );

  final Uri server;

  /// `id`, `email`, `displayName`, `emailVerified`, …
  final Json user;

  /// Null when the session ended on the server (sign in again).
  final AuthTokens? tokens;

  String get userId => user['id']! as String;
  String get email => user['email'] as String? ?? '';
  String get displayName => user['displayName'] as String? ?? '';
  bool get emailVerified => user['emailVerified'] == true;

  AccountSession copyWith({Json? user, AuthTokens? tokens, bool? dropTokens}) =>
      AccountSession(
        server: server,
        user: user ?? this.user,
        tokens: dropTokens == true ? null : tokens ?? this.tokens,
      );

  Json toJson() => {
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
  PendingLink._(this._api, this._session);
  final ApiClient _api;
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
  SyncEngine? _engine;
  RealtimeLink? _realtime;
  Timer? _debounceTimer;
  Timer? _periodic;
  StreamSubscription<Object?>? _changes;
  Future<void>? _running;
  bool _again = false;

  AppDatabase get _db => ref.read(databaseProvider);

  /// The signed-in API client, for online-only features (sharing, imports).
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

  Future<void> _start(AccountSession session) async {
    _stop();
    final api = _client(session.server, session.tokens);
    _api = api;
    final db = _db;
    final engine = SyncEngine(db, api, userId: session.userId);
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
    if (connect != null) {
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
    final engine = SyncEngine(_db, api, userId: session.userId);
    final linkedTo = await engine.meta(SyncKeys.account);
    if (linkedTo == session.userId) {
      await _activate(session);
      return null;
    }
    if (linkedTo == null && await engine.hasLocalData()) {
      return PendingLink._(api, session);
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
    final engine = SyncEngine(
      _db,
      pending._api,
      userId: pending._session.userId,
    );
    await engine.link(keepLocal: keepLocal);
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
    if (api != null && session?.tokens != null) {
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
