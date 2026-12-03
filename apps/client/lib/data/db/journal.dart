import 'package:drift/drift.dart';

import 'database.dart';

// Rows are written with `toCompanion(false)` so null columns (deletedAt,
// seriesEventId, …) are written as NULL instead of being skipped on upsert.

/// Reverts a completed mutation (the "Отменить" snackbar action).
typedef UndoAction = Future<void> Function();

/// Records how to revert each write of one mutation, so any operation can be
/// undone exactly (docs/UX_SPEC.md §6). Rows are never hard-deleted: undoing
/// a creation tombstones the new row, as the sync engine expects.
final class Journal {
  Journal(this._db, this._now);

  final AppDatabase _db;
  final DateTime _now;
  final _steps = <Future<void> Function()>[];

  DateTime get now => _now;

  UndoAction get undo {
    final steps = List.of(_steps.reversed);
    return () => _db.transaction(() async {
      for (final step in steps) {
        await step();
      }
    });
  }

  Future<void> putEvent(EventRow row) async {
    final old = await (_db.select(
      _db.events,
    )..where((e) => e.id.equals(row.id))).getSingleOrNull();
    await _db.into(_db.events).insertOnConflictUpdate(row.toCompanion(false));
    _steps.add(() async {
      final restored = old == null
          ? row.copyWith(deletedAt: Value(_now))
          : old.copyWith(isDirty: true);
      await _db
          .into(_db.events)
          .insertOnConflictUpdate(restored.toCompanion(false));
    });
  }

  Future<void> putExclusion(ExclusionRow row) async {
    final old = await (_db.select(
      _db.eventExclusions,
    )..where((e) => e.id.equals(row.id))).getSingleOrNull();
    await _db
        .into(_db.eventExclusions)
        .insertOnConflictUpdate(row.toCompanion(false));
    _steps.add(() async {
      final restored = old == null
          ? row.copyWith(deletedAt: Value(_now))
          : old.copyWith(isDirty: true);
      await _db
          .into(_db.eventExclusions)
          .insertOnConflictUpdate(restored.toCompanion(false));
    });
  }

  /// Replaces the reminders of [eventId] as a whole (event aggregate).
  Future<void> setReminders(String eventId, List<ReminderRow> reminders) async {
    final old = await (_db.select(
      _db.reminders,
    )..where((r) => r.eventId.equals(eventId))).get();
    await _replaceReminders(eventId, reminders);
    _steps.add(() => _replaceReminders(eventId, old));
  }

  Future<void> _replaceReminders(String eventId, List<ReminderRow> rows) async {
    await (_db.delete(
      _db.reminders,
    )..where((r) => r.eventId.equals(eventId))).go();
    for (final r in rows) {
      await _db.into(_db.reminders).insert(r);
    }
  }

  Future<void> putTask(TaskRow row) async {
    final old = await (_db.select(
      _db.tasks,
    )..where((t) => t.id.equals(row.id))).getSingleOrNull();
    await _db.into(_db.tasks).insertOnConflictUpdate(row.toCompanion(false));
    _steps.add(() async {
      final restored = old == null
          ? row.copyWith(deletedAt: Value(_now))
          : old.copyWith(isDirty: true);
      await _db
          .into(_db.tasks)
          .insertOnConflictUpdate(restored.toCompanion(false));
    });
  }

  Future<void> putCategory(CategoryRow row) async {
    final old = await (_db.select(
      _db.categories,
    )..where((t) => t.id.equals(row.id))).getSingleOrNull();
    await _db
        .into(_db.categories)
        .insertOnConflictUpdate(row.toCompanion(false));
    _steps.add(() async {
      final restored = old == null
          ? row.copyWith(deletedAt: Value(_now))
          : old.copyWith(isDirty: true);
      await _db
          .into(_db.categories)
          .insertOnConflictUpdate(restored.toCompanion(false));
    });
  }

  Future<void> putCalendar(CalendarRow row) async {
    final old = await (_db.select(
      _db.calendars,
    )..where((t) => t.id.equals(row.id))).getSingleOrNull();
    await _db
        .into(_db.calendars)
        .insertOnConflictUpdate(row.toCompanion(false));
    _steps.add(() async {
      final restored = old == null
          ? row.copyWith(deletedAt: Value(_now))
          : old.copyWith(isDirty: true);
      await _db
          .into(_db.calendars)
          .insertOnConflictUpdate(restored.toCompanion(false));
    });
  }
}

/// Emits [load] now and again after every change to [tables].
Stream<T> watchTables<T>(
  AppDatabase db,
  Iterable<TableInfo<Table, Object?>> tables,
  Future<T> Function() load,
) async* {
  yield await load();
  await for (final _ in db.tableUpdates(TableUpdateQuery.onAllTables(tables))) {
    yield await load();
  }
}
