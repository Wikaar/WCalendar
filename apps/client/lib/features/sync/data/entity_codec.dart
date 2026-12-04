import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../data/db/database.dart';

typedef Json = Map<String, Object?>;

String encodeJson(Json value) => jsonEncode(value);

Json decodeJson(String text) => jsonDecode(text) as Json;

/// Deletes every synced row and the sync state, then recreates the default
/// calendar and categories (sign-out; "replace with the account's data").
Future<void> clearLocalData(AppDatabase db) => db.transaction(() async {
  for (final TableInfo<Table, Object?> table in [
    db.reminders,
    db.eventExclusions,
    db.events,
    db.tasks,
    db.categories,
    db.calendars,
    db.outbox,
    db.syncConflicts,
    db.syncMeta,
  ]) {
    await db.delete(table).go();
  }
  // Google mode (docs/DECISIONS.md D19): local id ↔ Google id links.
  await db.customStatement('DROP TABLE IF EXISTS google_links');
});

/// Converts between local rows and the JSON of the sync API
/// (docs/API_CONTRACT.md → Sync). Rows written from server data are clean
/// (`isDirty = false`), so the outbox triggers ignore them.
final class EntityCodec {
  EntityCodec(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  // ------------------------------------------------------------------ reads

  /// The local row of an entity, deleted or not; null if it does not exist.
  Future<SyncRow?> row(String type, String id) async {
    switch (type) {
      case SyncTypes.calendar:
        final r = await (_db.select(
          _db.calendars,
        )..where((x) => x.id.equals(id))).getSingleOrNull();
        return r == null ? null : SyncRow(r.version, r.deletedAt, r.isDirty, r);
      case SyncTypes.category:
        final r = await (_db.select(
          _db.categories,
        )..where((x) => x.id.equals(id))).getSingleOrNull();
        return r == null ? null : SyncRow(r.version, r.deletedAt, r.isDirty, r);
      case SyncTypes.event:
        final r = await (_db.select(
          _db.events,
        )..where((x) => x.id.equals(id))).getSingleOrNull();
        return r == null ? null : SyncRow(r.version, r.deletedAt, r.isDirty, r);
      case SyncTypes.exclusion:
        final r = await (_db.select(
          _db.eventExclusions,
        )..where((x) => x.id.equals(id))).getSingleOrNull();
        return r == null ? null : SyncRow(r.version, r.deletedAt, r.isDirty, r);
      case SyncTypes.task:
        final r = await (_db.select(
          _db.tasks,
        )..where((x) => x.id.equals(id))).getSingleOrNull();
        return r == null ? null : SyncRow(r.version, r.deletedAt, r.isDirty, r);
    }
    return null;
  }

  /// The fields the server stores for [row] (sent with CREATE and UPDATE).
  Future<Json> payload(String type, Object row) async {
    switch (row) {
      case final CalendarRow c:
        return {
          'name': c.name,
          'description': c.description,
          'colorHex': c.colorHex,
          'isArchived': c.isArchived,
        };
      case final CategoryRow c:
        return {
          'name': c.name,
          'colorHex': c.colorHex,
          'iconKey': c.iconKey,
          'sortOrder': c.sortOrder,
        };
      case final EventRow e:
        final reminders = await (_db.select(
          _db.reminders,
        )..where((r) => r.eventId.equals(e.id))).get();
        return {
          'calendarId': e.calendarId,
          'title': e.title,
          'description': e.description,
          'location': e.location,
          'url': e.url,
          'startAt': _instant(e.startAtUtc),
          'endAt': _instant(e.endAtUtc),
          'startDate': e.startDate,
          'endDateExclusive': e.endDateExclusive,
          'timezoneId': e.timezoneId,
          'isAllDay': e.isAllDay,
          'categoryId': e.categoryId,
          'categoryName': e.categoryName,
          'categoryColorHex': e.categoryColorHex,
          'colorOverrideHex': e.colorOverrideHex,
          'recurrenceRule': e.recurrenceRule,
          'seriesEventId': e.seriesEventId,
          'originalInstanceKey': e.originalInstanceKey,
          'status': e.status,
          'visibility': e.visibility,
          'reminders': [
            for (final r in reminders)
              {
                'minutesBefore': r.minutesBefore,
                'channel': r.channel,
                'isEnabled': r.isEnabled,
              },
          ],
        };
      case final ExclusionRow x:
        return {
          'seriesEventId': x.seriesEventId,
          'originalInstanceKey': x.originalInstanceKey,
        };
      case final TaskRow t:
        return {
          'calendarId': t.calendarId,
          'title': t.title,
          'notes': t.notes,
          'dueAt': _instant(t.dueAtUtc),
          'dueHasTime': t.dueHasTime,
          'timezoneId': t.timezoneId,
          'priority': t.priority,
          'completedAt': _instant(t.completedAt),
        };
    }
    throw ArgumentError('Unknown row type ${row.runtimeType} for $type');
  }

  // ------------------------------------------------------------------ writes

  /// Writes the server state of an entity as a clean row. Device-local
  /// calendar columns (visibility, order) are kept.
  Future<void> put(String type, Json json) async {
    final id = json['id']! as String;
    final version = (json['version']! as num).toInt();
    final createdAt = _date(json['createdAt'])!;
    final updatedAt = _date(json['updatedAt'])!;
    switch (type) {
      case SyncTypes.calendar:
        final old = await (_db.select(
          _db.calendars,
        )..where((x) => x.id.equals(id))).getSingleOrNull();
        await _db
            .into(_db.calendars)
            .insertOnConflictUpdate(
              CalendarRow(
                id: id,
                name: json['name']! as String,
                description: json['description'] as String?,
                colorHex: json['colorHex']! as String,
                isDefault: json['isDefault'] as bool? ?? false,
                isArchived: json['isArchived'] as bool? ?? false,
                role: json['role'] as String?,
                isVisible: old?.isVisible ?? true,
                sortOrder: old?.sortOrder ?? await _nextCalendarOrder(),
                createdAt: createdAt,
                updatedAt: updatedAt,
                version: version,
                deletedAt: null,
                isDirty: false,
              ).toCompanion(false),
            );
      case SyncTypes.category:
        await _db
            .into(_db.categories)
            .insertOnConflictUpdate(
              CategoryRow(
                id: id,
                name: json['name']! as String,
                colorHex: json['colorHex']! as String,
                iconKey: json['iconKey'] as String?,
                sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
                isDefault: json['isDefault'] as bool? ?? false,
                createdAt: createdAt,
                updatedAt: updatedAt,
                version: version,
                deletedAt: null,
                isDirty: false,
              ).toCompanion(false),
            );
      case SyncTypes.event:
        await _db
            .into(_db.events)
            .insertOnConflictUpdate(
              EventRow(
                id: id,
                calendarId: json['calendarId']! as String,
                title: json['title'] as String? ?? '',
                description: json['description'] as String?,
                location: json['location'] as String?,
                url: json['url'] as String?,
                startAtUtc: _date(json['startAt']),
                endAtUtc: _date(json['endAt']),
                startDate: json['startDate'] as String?,
                endDateExclusive: json['endDateExclusive'] as String?,
                timezoneId: json['timezoneId'] as String? ?? 'UTC',
                isAllDay: json['isAllDay'] as bool? ?? false,
                categoryId: json['categoryId'] as String?,
                categoryName: json['categoryName'] as String?,
                categoryColorHex: json['categoryColorHex'] as String?,
                colorOverrideHex: json['colorOverrideHex'] as String?,
                recurrenceRule: json['recurrenceRule'] as String?,
                seriesEventId: json['seriesEventId'] as String?,
                originalInstanceKey: json['originalInstanceKey'] as String?,
                status: json['status'] as String? ?? 'CONFIRMED',
                visibility: json['visibility'] as String? ?? 'DEFAULT',
                createdAt: createdAt,
                updatedAt: updatedAt,
                version: version,
                deletedAt: null,
                isDirty: false,
              ).toCompanion(false),
            );
        await (_db.delete(
          _db.reminders,
        )..where((r) => r.eventId.equals(id))).go();
        for (final r in (json['reminders'] as List<Object?>? ?? const [])) {
          final m = r! as Json;
          await _db
              .into(_db.reminders)
              .insert(
                RemindersCompanion.insert(
                  id: _uuid.v4(),
                  eventId: id,
                  minutesBefore: (m['minutesBefore']! as num).toInt(),
                  channel: Value(m['channel'] as String? ?? 'PUSH_LOCAL'),
                  isEnabled: Value(m['isEnabled'] as bool? ?? true),
                ),
              );
        }
      case SyncTypes.exclusion:
        await _db
            .into(_db.eventExclusions)
            .insertOnConflictUpdate(
              ExclusionRow(
                id: id,
                seriesEventId: json['seriesEventId']! as String,
                originalInstanceKey: json['originalInstanceKey']! as String,
                createdAt: createdAt,
                updatedAt: updatedAt,
                version: version,
                deletedAt: null,
                isDirty: false,
              ).toCompanion(false),
            );
      case SyncTypes.task:
        await _db
            .into(_db.tasks)
            .insertOnConflictUpdate(
              TaskRow(
                id: id,
                calendarId: json['calendarId'] as String?,
                title: json['title']! as String,
                notes: json['notes'] as String?,
                dueAtUtc: _date(json['dueAt']),
                dueHasTime: json['dueHasTime'] as bool? ?? false,
                timezoneId: json['timezoneId'] as String? ?? 'UTC',
                priority: json['priority'] as String? ?? 'NORMAL',
                completedAt: _date(json['completedAt']),
                createdAt: createdAt,
                updatedAt: updatedAt,
                version: version,
                deletedAt: null,
                isDirty: false,
              ).toCompanion(false),
            );
    }
  }

  /// Marks a row deleted on the server (clean tombstone; the UI hides it).
  Future<void> putDeleted(String type, String id, {int? version}) =>
      _db.customUpdate(
        'UPDATE ${SyncTypes.tables[type]} SET deleted_at = '
        "COALESCE(deleted_at, CAST(strftime('%s', 'now') AS INTEGER)), "
        'is_dirty = 0${version == null ? '' : ', version = ?'} WHERE id = ?',
        variables: [
          if (version != null) Variable.withInt(version),
          Variable(id),
        ],
        updates: {_table(type)},
      );

  /// Accepts the server's new version for a row the user changed again
  /// meanwhile: its content stays local and dirty.
  Future<void> setVersion(String type, String id, int version) =>
      _db.customUpdate(
        'UPDATE ${SyncTypes.tables[type]} SET version = ? WHERE id = ?',
        variables: [Variable.withInt(version), Variable(id)],
        updates: {_table(type)},
      );

  /// Marks a row as matching the server without changing it.
  Future<void> setClean(String type, String id, {int? version}) =>
      _db.customUpdate(
        'UPDATE ${SyncTypes.tables[type]} SET is_dirty = 0'
        '${version == null ? '' : ', version = ?'} WHERE id = ?',
        variables: [
          if (version != null) Variable.withInt(version),
          Variable(id),
        ],
        updates: {_table(type)},
      );

  TableInfo<Table, Object?> _table(String type) => switch (type) {
    SyncTypes.calendar => _db.calendars,
    SyncTypes.category => _db.categories,
    SyncTypes.event => _db.events,
    SyncTypes.exclusion => _db.eventExclusions,
    _ => _db.tasks,
  };

  Future<int> _nextCalendarOrder() async {
    final max = _db.calendars.sortOrder.max();
    final row = await (_db.selectOnly(
      _db.calendars,
    )..addColumns([max])).getSingle();
    return (row.read(max) ?? -1) + 1;
  }

  static String? _instant(DateTime? value) => value?.toUtc().toIso8601String();

  static DateTime? _date(Object? value) =>
      value is String ? DateTime.parse(value).toUtc() : null;
}

/// A local row with its sync columns.
final class SyncRow {
  const SyncRow(this.version, this.deletedAt, this.isDirty, this.data);

  final int version;
  final DateTime? deletedAt;
  final bool isDirty;

  /// The generated row class ([CalendarRow], [EventRow], …).
  final Object data;
}
