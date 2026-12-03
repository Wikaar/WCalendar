import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../data/db/database.dart';
import '../data/api_client.dart';
import '../data/entity_codec.dart';

/// Keys of [SyncMeta].
abstract final class SyncKeys {
  /// Position in the server's change feed; absent = full download needed.
  static const cursor = 'cursor';

  /// Server user id the local data belongs to.
  static const account = 'account';
  static const lastSyncAt = 'lastSyncAt';
}

/// Codes of [SyncConflicts] rows created by the client itself.
abstract final class ConflictCodes {
  static const versionConflict = 'VERSION_CONFLICT';
  static const deletedOnServer = 'DELETED_ON_SERVER';
}

/// Offline-first sync (docs/ARCHITECTURE.md, docs/DECISIONS.md D14):
///
/// * **push** sends the outbox in order as row-level mutations; each keeps its
///   `clientMutationId` across retries, so a lost response is never applied
///   twice;
/// * **pull** reads the change feed after the stored cursor (or a full
///   snapshot) and writes server rows unless the local row has unsent changes;
/// * a change the server refuses becomes a [SyncConflicts] row; nothing local
///   is overwritten until the user decides.
final class SyncEngine {
  SyncEngine(this._db, this._api, {required this.userId})
    : _codec = EntityCodec(_db);

  final AppDatabase _db;
  final ApiClient _api;
  final EntityCodec _codec;

  /// Server id of the signed-in user.
  final String userId;

  static const _uuid = Uuid();
  static const _batch = 100;

  // ------------------------------------------------------------------ meta

  Future<String?> meta(String key) async => (await (_db.select(
    _db.syncMeta,
  )..where((m) => m.key.equals(key))).getSingleOrNull())?.value;

  Future<void> setMeta(String key, String? value) => value == null
      ? (_db.delete(_db.syncMeta)..where((m) => m.key.equals(key))).go()
      : _db
            .into(_db.syncMeta)
            .insertOnConflictUpdate(SyncMetaRow(key: key, value: value));

  /// Whether the local data already belongs to [userId].
  Future<bool> get isLinked async => await meta(SyncKeys.account) == userId;

  /// Push, then pull. Throws [NetworkException] when offline and
  /// [ApiException] for server errors (401: sign in again).
  Future<void> sync({DateTime? now}) async {
    await push();
    await pull();
    await setMeta(
      SyncKeys.lastSyncAt,
      (now ?? DateTime.now()).toUtc().toIso8601String(),
    );
  }

  // ------------------------------------------------------------------ push

  /// Sends queued local changes. Returns how many mutations were sent.
  Future<int> push() async {
    var sent = 0;
    while (true) {
      final entries =
          await (_db.select(_db.outbox)
                ..orderBy([(o) => OrderingTerm(expression: o.seq)])
                ..limit(_batch * 2))
              .get();
      if (entries.isEmpty) return sent;

      final batch = <_Pending>[];
      final seen = <String>{};
      var dropped = false;
      for (final entry in entries) {
        // One mutation per entity and round: a later edit needs the version
        // the earlier one produces.
        if (!seen.add('${entry.entityType}:${entry.entityId}')) continue;
        final row = await _codec.row(entry.entityType, entry.entityId);
        if (row == null || (row.version == 0 && row.deletedAt != null)) {
          // Gone, or created and deleted before it was ever sent.
          await _dropEntries(entry.entityType, entry.entityId);
          if (row != null) {
            await _codec.setClean(entry.entityType, entry.entityId);
          }
          dropped = true;
          continue;
        }
        final operation = row.version == 0
            ? 'CREATE'
            : row.deletedAt != null
            ? 'DELETE'
            : 'UPDATE';
        var mutationId = entry.mutationId;
        if (mutationId == null) {
          mutationId = _uuid.v4();
          await (_db.update(_db.outbox)..where((o) => o.seq.equals(entry.seq)))
              .write(OutboxCompanion(mutationId: Value(mutationId)));
        }
        batch.add(
          _Pending(
            entry.seq,
            entry.entityType,
            entry.entityId,
            operation,
            mutationId,
            row.version,
            operation == 'DELETE'
                ? null
                : await _codec.payload(entry.entityType, row.data),
          ),
        );
        if (batch.length == _batch) break;
      }
      if (batch.isEmpty) {
        if (dropped) continue;
        return sent;
      }

      final response = await _api.post(
        '/sync/mutations',
        body: {
          'mutations': [
            for (final p in batch)
              {
                'clientMutationId': p.mutationId,
                'entityType': p.type,
                'entityId': p.id,
                'operation': p.operation,
                if (p.operation != 'CREATE') 'baseVersion': p.version,
                'payload': p.payload,
              },
          ],
        },
      ) as Json;
      final results = (response['results']! as List<Object?>).cast<Json>();
      var retryLater = false;
      await _db.transaction(() async {
        for (var i = 0; i < batch.length && i < results.length; i++) {
          retryLater |= !await _applyResult(batch[i], results[i]);
        }
      });
      sent += batch.length;
      if (retryLater) return sent;
    }
  }

  /// Returns false when the mutation should simply be sent again later.
  Future<bool> _applyResult(_Pending p, Json result) async {
    final status = result['status']! as String;
    final entity = result['entity'] as Json?;
    final current = result['current'] as Json?;
    final error = result['error'] as Json?;
    switch (status) {
      case 'applied' || 'duplicate':
        await _deleteEntry(p.seq);
        await _clearConflict(p.type, p.id);
        if (entity == null) return true;
        final version = (entity['version']! as num).toInt();
        if (entity['deleted'] == true) {
          await _codec.setClean(p.type, p.id, version: version);
        } else if (await _hasEntries(p.type, p.id)) {
          // Edited again while this was on the way: keep the local content.
          await _codec.setVersion(p.type, p.id, version);
        } else {
          await _codec.put(p.type, entity);
        }
        return true;
      case 'conflict':
        if (current == null) return false; // concurrent write: try again
        await _dropEntries(p.type, p.id);
        final deleted = current['deleted'] == true;
        if (p.operation == 'DELETE' && deleted) {
          await _codec.setClean(p.type, p.id);
        } else if (p.type == SyncTypes.exclusion && !deleted) {
          // The same instance was excluded on another device: adopt its row.
          await (_db.delete(
            _db.eventExclusions,
          )..where((x) => x.id.equals(p.id))).go();
          await _codec.put(p.type, current);
        } else {
          await _storeConflict(
            p.type,
            p.id,
            deleted
                ? ConflictCodes.deletedOnServer
                : ConflictCodes.versionConflict,
            deleted ? null : current,
          );
        }
        return true;
      default:
        // forbidden, notFound, invalid: the change cannot be applied as is.
        await _dropEntries(p.type, p.id);
        await _storeConflict(
          p.type,
          p.id,
          error?['code'] as String? ?? status.toUpperCase(),
          null,
        );
        return true;
    }
  }

  // ------------------------------------------------------------------ pull

  /// Applies server changes after the stored cursor.
  Future<void> pull() async {
    var cursor = int.tryParse(await meta(SyncKeys.cursor) ?? '');
    cursor ??= await downloadAll();
    while (true) {
      final Json page;
      try {
        page = await _api.get(
          '/sync/changes',
          query: {'afterCursor': '$cursor'},
        ) as Json;
      } on ApiException catch (e) {
        if (e.code != 'CURSOR_EXPIRED') rethrow;
        cursor = await downloadAll();
        continue;
      }
      final granted = <String>{};
      final next = (page['nextCursor']! as num).toInt();
      await _db.transaction(() async {
        for (final change in (page['changes']! as List<Object?>).cast<Json>()) {
          final calendarId = await _applyChange(change);
          if (calendarId != null) granted.add(calendarId);
        }
        await setMeta(SyncKeys.cursor, '$next');
      });
      for (final calendarId in granted) {
        await _download(calendarId: calendarId);
      }
      cursor = next;
      if (page['hasMore'] != true) return;
    }
  }

  /// Returns a calendar id when access to it was just granted and its
  /// contents must be downloaded.
  Future<String?> _applyChange(Json change) async {
    final type = change['entityType']! as String;
    final id = change['entityId']! as String;
    final delete = change['operation'] == 'DELETE';
    final entity = change['entity'] as Json?;
    if (type == 'calendarMember') {
      if (entity == null || entity['userId'] != userId) return null;
      final calendarId = entity['calendarId']! as String;
      if (delete) {
        await _purgeCalendar(calendarId);
        return null;
      }
      final local = await _codec.row(SyncTypes.calendar, calendarId);
      return local == null || local.deletedAt != null ? calendarId : null;
    }
    if (!SyncTypes.tables.containsKey(type)) return null;
    final local = await _codec.row(type, id);
    // Unsent local changes win until they are pushed (or become a conflict).
    if (local != null && local.isDirty) return null;
    if (delete) {
      if (local != null) await _codec.putDeleted(type, id);
    } else if (entity != null &&
        (local == null ||
            (entity['version']! as num).toInt() >= local.version)) {
      await _codec.put(type, entity);
    }
    return null;
  }

  /// Full download (first sync, expired cursor). Rows that are synced, clean
  /// and no longer on the server are removed. Returns the new cursor.
  Future<int> downloadAll() => _download();

  Future<int> _download({String? calendarId}) async {
    final items = <(String, Json)>[];
    int? cursor;
    String? token;
    do {
      final page = await _api.get(
        calendarId == null
            ? '/sync/snapshot'
            : '/sync/calendars/$calendarId/snapshot',
        query: {'pageToken': ?token},
      ) as Json;
      cursor ??= (page['cursor']! as num).toInt();
      for (final item in (page['items']! as List<Object?>).cast<Json>()) {
        items.add((item['entityType']! as String, item['entity']! as Json));
      }
      token = page['nextPageToken'] as String?;
    } while (token != null);

    await _db.transaction(() async {
      final seen = <String, Set<String>>{};
      for (final (type, entity) in items) {
        if (!SyncTypes.tables.containsKey(type)) continue;
        final id = entity['id']! as String;
        seen.putIfAbsent(type, () => {}).add(id);
        final local = await _codec.row(type, id);
        if (local != null && local.isDirty) continue;
        await _codec.put(type, entity);
      }
      if (calendarId == null) {
        for (final MapEntry(key: type, value: table)
            in SyncTypes.tables.entries) {
          final stale = await _db
              .customSelect(
                'SELECT id FROM $table WHERE version > 0 AND is_dirty = 0 '
                'AND deleted_at IS NULL',
              )
              .get();
          for (final row in stale) {
            final id = row.read<String>('id');
            if (!(seen[type]?.contains(id) ?? false)) {
              await _codec.putDeleted(type, id);
            }
          }
        }
        await setMeta(SyncKeys.cursor, '$cursor');
      }
    });
    return cursor;
  }

  /// Access to [calendarId] ended: drop it and everything in it locally.
  Future<void> _purgeCalendar(String calendarId) async {
    final events = await (_db.select(
      _db.events,
    )..where((e) => e.calendarId.equals(calendarId))).get();
    for (final e in events) {
      final exclusions = await (_db.select(
        _db.eventExclusions,
      )..where((x) => x.seriesEventId.equals(e.id))).get();
      for (final x in exclusions) {
        await _forget(SyncTypes.exclusion, x.id);
      }
      await _forget(SyncTypes.event, e.id);
    }
    await _forget(SyncTypes.calendar, calendarId);
  }

  Future<void> _forget(String type, String id) async {
    await _dropEntries(type, id);
    await _clearConflict(type, id);
    await _codec.putDeleted(type, id);
  }

  // ------------------------------------------------------------------ linking

  /// Whether this device has data of its own worth keeping: anything beyond
  /// the default calendar and categories created at first start.
  Future<bool> hasLocalData() async {
    final count = await _db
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

  /// Links the local data to the signed-in account.
  ///
  /// [keepLocal]: the device's events, tasks, calendars and categories are
  /// uploaded; its default calendar and default categories become the
  /// account's (the account already has its own). Otherwise local data is
  /// replaced by the account's.
  Future<void> link({required bool keepLocal}) async {
    // Download first: if that fails, nothing local has changed.
    final snapshot = <(String, Json)>[];
    int? cursor;
    String? token;
    do {
      final page = await _api.get(
        '/sync/snapshot',
        query: {'pageToken': ?token},
      ) as Json;
      cursor ??= (page['cursor']! as num).toInt();
      for (final item in (page['items']! as List<Object?>).cast<Json>()) {
        snapshot.add((item['entityType']! as String, item['entity']! as Json));
      }
      token = page['nextPageToken'] as String?;
    } while (token != null);

    await _db.transaction(() async {
      if (!keepLocal) {
        await clearSyncedData();
      } else {
        await _adoptDefaults(snapshot);
        await enqueueUnsynced();
      }
      for (final (type, entity) in snapshot) {
        if (SyncTypes.tables.containsKey(type)) await _codec.put(type, entity);
      }
      await setMeta(SyncKeys.cursor, '$cursor');
      await setMeta(SyncKeys.account, userId);
    });
  }

  /// Points local data at the account's default calendar and categories and
  /// drops the device's own defaults (they were never synced).
  Future<void> _adoptDefaults(List<(String, Json)> snapshot) async {
    final serverCalendar = snapshot
        .where((x) => x.$1 == SyncTypes.calendar && x.$2['isDefault'] == true)
        .map((x) => x.$2['id']! as String)
        .firstOrNull;
    final localCalendars = await (_db.select(
      _db.calendars,
    )..where((c) => c.isDefault & c.version.equals(0))).get();
    if (serverCalendar != null) {
      for (final local in localCalendars) {
        await _repoint('calendar_id', local.id, serverCalendar, tasks: true);
        await (_db.delete(
          _db.calendars,
        )..where((c) => c.id.equals(local.id))).go();
        await _dropEntries(SyncTypes.calendar, local.id);
      }
    }

    final serverCategories =
        snapshot
            .where(
              (x) => x.$1 == SyncTypes.category && x.$2['isDefault'] == true,
            )
            .map((x) => x.$2)
            .toList()
          ..sort(
            (a, b) =>
                (a['sortOrder']! as num).compareTo(b['sortOrder']! as num),
          );
    final localCategories =
        await (_db.select(_db.categories)
              ..where((c) => c.isDefault & c.version.equals(0))
              ..orderBy([(c) => OrderingTerm(expression: c.sortOrder)]))
            .get();
    for (var i = 0; i < localCategories.length; i++) {
      final local = localCategories[i];
      if (i < serverCategories.length) {
        await _repoint(
          'category_id',
          local.id,
          serverCategories[i]['id']! as String,
        );
      }
      await (_db.delete(
        _db.categories,
      )..where((c) => c.id.equals(local.id))).go();
      await _dropEntries(SyncTypes.category, local.id);
    }
  }

  Future<void> _repoint(
    String column,
    String from,
    String to, {
    bool tasks = false,
  }) async {
    await _db.customUpdate(
      'UPDATE events SET $column = ? WHERE $column = ?',
      variables: [Variable(to), Variable(from)],
      updates: {_db.events},
    );
    if (tasks) {
      await _db.customUpdate(
        'UPDATE tasks SET $column = ? WHERE $column = ?',
        variables: [Variable(to), Variable(from)],
        updates: {_db.tasks},
      );
    }
  }

  /// Queues every live row that was never sent.
  Future<void> enqueueUnsynced() async {
    for (final MapEntry(key: type, value: table) in SyncTypes.tables.entries) {
      await _db.customStatement(
        'INSERT INTO outbox (entity_type, entity_id, created_at) '
        "SELECT '$type', t.id, CAST(strftime('%s', 'now') AS INTEGER) "
        'FROM $table t WHERE t.version = 0 AND t.deleted_at IS NULL '
        'AND NOT EXISTS (SELECT 1 FROM outbox o WHERE '
        "o.entity_type = '$type' AND o.entity_id = t.id "
        'AND o.mutation_id IS NULL)',
      );
    }
  }

  /// Removes all synced data and sync state (sign-out, replace on link).
  Future<void> clearSyncedData() => clearLocalData(_db);

  // ------------------------------------------------------------------ conflicts

  /// Resolves a conflict. [keepMine]: the local version is sent again on top
  /// of the server's (a row deleted on the server comes back as a copy).
  /// Otherwise the server's version replaces the local one.
  Future<void> resolve(
    SyncConflictRow conflict, {
    required bool keepMine,
  }) => _db.transaction(() async {
    final type = conflict.entityType;
    final id = conflict.entityId;
    final server = conflict.serverJson == null
        ? null
        : decodeJson(conflict.serverJson!);
    await _clearConflict(type, id);
    final local = await _codec.row(type, id);
    if (local == null) return;
    if (keepMine) {
      if (conflict.code == ConflictCodes.versionConflict && server != null) {
        await _codec.setVersion(type, id, (server['version']! as num).toInt());
        await _enqueue(type, id);
      } else if (conflict.code == ConflictCodes.deletedOnServer &&
          local.deletedAt == null) {
        await _recreate(type, id, local.data);
      }
      return;
    }
    await _dropEntries(type, id);
    if (server != null) {
      await _codec.put(type, server);
    } else if (local.version == 0 ||
        conflict.code == ConflictCodes.deletedOnServer) {
      await _codec.putDeleted(type, id);
    } else {
      // Rejected change of a synced row: take the server state with the
      // next full download.
      await _codec.setClean(type, id);
      await setMeta(SyncKeys.cursor, null);
    }
  });

  Future<void> _enqueue(String type, String id) => _db.customStatement(
    'INSERT INTO outbox (entity_type, entity_id, created_at) '
    "VALUES (?, ?, CAST(strftime('%s', 'now') AS INTEGER))",
    [type, id],
  );

  /// The server deleted the row the user changed: keep the user's version as
  /// a new item.
  Future<void> _recreate(String type, String oldId, Object data) async {
    final id = _uuid.v4();
    switch (data) {
      case final EventRow e:
        await _db
            .into(_db.events)
            .insert(
              e.copyWith(id: id, version: 0, isDirty: true).toCompanion(false),
            );
        final reminders = await (_db.select(
          _db.reminders,
        )..where((r) => r.eventId.equals(e.id))).get();
        for (final r in reminders) {
          await _db
              .into(_db.reminders)
              .insert(r.copyWith(id: _uuid.v4(), eventId: id));
        }
      case final TaskRow t:
        await _db
            .into(_db.tasks)
            .insert(
              t.copyWith(id: id, version: 0, isDirty: true).toCompanion(false),
            );
      case final CalendarRow c:
        await _db
            .into(_db.calendars)
            .insert(
              c
                  .copyWith(id: id, version: 0, isDirty: true, isDefault: false)
                  .toCompanion(false),
            );
        await _repoint('calendar_id', c.id, id, tasks: true);
      case final CategoryRow c:
        await _db
            .into(_db.categories)
            .insert(
              c
                  .copyWith(id: id, version: 0, isDirty: true, isDefault: false)
                  .toCompanion(false),
            );
        await _repoint('category_id', c.id, id);
    }
    await _codec.putDeleted(type, oldId);
  }

  // ------------------------------------------------------------------ helpers

  Future<void> _storeConflict(
    String type,
    String id,
    String code,
    Json? server,
  ) => _db
      .into(_db.syncConflicts)
      .insertOnConflictUpdate(
        SyncConflictRow(
          entityType: type,
          entityId: id,
          code: code,
          serverJson: server == null ? null : encodeJson(server),
          createdAt: DateTime.now().toUtc(),
        ),
      );

  Future<void> _clearConflict(String type, String id) => (_db.delete(
    _db.syncConflicts,
  )..where((c) => c.entityType.equals(type) & c.entityId.equals(id))).go();

  Future<void> _deleteEntry(int seq) =>
      (_db.delete(_db.outbox)..where((o) => o.seq.equals(seq))).go();

  Future<void> _dropEntries(String type, String id) => (_db.delete(
    _db.outbox,
  )..where((o) => o.entityType.equals(type) & o.entityId.equals(id))).go();

  Future<bool> _hasEntries(String type, String id) async =>
      (await (_db.select(_db.outbox)
                ..where(
                  (o) => o.entityType.equals(type) & o.entityId.equals(id),
                )
                ..limit(1))
              .get())
          .isNotEmpty;
}

final class _Pending {
  const _Pending(
    this.seq,
    this.type,
    this.id,
    this.operation,
    this.mutationId,
    this.version,
    this.payload,
  );

  final int seq;
  final String type;
  final String id;
  final String operation;
  final String mutationId;
  final int version;
  final Json? payload;
}
