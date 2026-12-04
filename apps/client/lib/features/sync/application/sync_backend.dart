import '../../../data/db/database.dart';

/// Where this device's data is synced to: the WCalendar server
/// ([SyncEngine]) or the user's Google Calendar ([GoogleSyncEngine]). The
/// local database, the outbox and the UI are the same for both
/// (docs/DECISIONS.md D14, D19).
abstract interface class SyncBackend {
  /// A value of the sync bookkeeping ([SyncKeys]).
  Future<String?> meta(String key);

  /// Sends local changes, then applies remote ones. Throws
  /// `NetworkException` when offline and `ApiException` for errors (401:
  /// sign in again).
  Future<void> sync({DateTime? now});

  /// Whether this device has data of its own worth keeping.
  Future<bool> hasLocalData();

  /// Links the local data to the signed-in account: [keepLocal] uploads it,
  /// otherwise it is replaced by the account's.
  Future<void> link({required bool keepLocal});

  /// Resolves a [SyncConflicts] row: [keepMine] sends the local version
  /// again, otherwise the remote version replaces it.
  Future<void> resolve(SyncConflictRow conflict, {required bool keepMine});
}

/// Reads a [SyncMeta] value.
Future<String?> readSyncMeta(AppDatabase db, String key) async =>
    (await (db.select(
      db.syncMeta,
    )..where((m) => m.key.equals(key))).getSingleOrNull())?.value;

/// Writes (or with null removes) a [SyncMeta] value.
Future<void> writeSyncMeta(AppDatabase db, String key, String? value) =>
    value == null
    ? (db.delete(db.syncMeta)..where((m) => m.key.equals(key))).go()
    : db
          .into(db.syncMeta)
          .insertOnConflictUpdate(SyncMetaRow(key: key, value: value));

/// Anything beyond the default calendar and categories created at first
/// start.
Future<bool> deviceHasOwnData(AppDatabase db) async {
  final count = await db
      .customSelect(
        'SELECT '
        '(SELECT COUNT(*) FROM events WHERE deleted_at IS NULL) + '
        '(SELECT COUNT(*) FROM tasks WHERE deleted_at IS NULL) + '
        '(SELECT COUNT(*) FROM calendars WHERE deleted_at IS NULL '
        'AND is_default = 0) + '
        '(SELECT COUNT(*) FROM categories WHERE deleted_at IS NULL '
        'AND is_default = 0) AS n',
      )
      .getSingle();
  return count.read<int>('n') > 0;
}

/// Queues every live row that was never synced (`version = 0`).
Future<void> enqueueUnsyncedRows(AppDatabase db) async {
  for (final MapEntry(key: type, value: table) in SyncTypes.tables.entries) {
    await db.customStatement(
      'INSERT INTO outbox (entity_type, entity_id, created_at) '
      "SELECT '$type', t.id, CAST(strftime('%s', 'now') AS INTEGER) "
      'FROM $table t WHERE t.version = 0 AND t.deleted_at IS NULL '
      'AND NOT EXISTS (SELECT 1 FROM outbox o WHERE '
      "o.entity_type = '$type' AND o.entity_id = t.id "
      'AND o.mutation_id IS NULL)',
    );
  }
}
