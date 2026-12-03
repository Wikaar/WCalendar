import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../data/db/database.dart';
import '../../../data/db/journal.dart';

/// Calendars (ownership/visibility) and categories (visual classification)
/// are separate concepts (docs/PRODUCT_SPEC.md §5.2).
class CalendarRepository {
  CalendarRepository(this._db, {required this.clock});

  final AppDatabase _db;
  final DateTime Function() clock;
  static const _uuid = Uuid();

  Stream<List<CalendarRow>> watchCalendars() => _calendarsQuery().watch();

  /// Current calendars, without subscribing (a Riverpod stream provider that
  /// nobody listens to is paused, so its `.future` may never complete).
  Future<List<CalendarRow>> calendars() => _calendarsQuery().get();

  SimpleSelectStatement<$CalendarsTable, CalendarRow> _calendarsQuery() =>
      _db.select(_db.calendars)
        ..where((c) => c.deletedAt.isNull())
        ..orderBy([
          (c) => OrderingTerm(expression: c.sortOrder),
          (c) => OrderingTerm(expression: c.createdAt),
        ]);

  Stream<List<CategoryRow>> watchCategories() =>
      (_db.select(_db.categories)
            ..where((c) => c.deletedAt.isNull())
            ..orderBy([(c) => OrderingTerm(expression: c.sortOrder)]))
          .watch();

  Future<UndoAction> _mutate(Future<void> Function(Journal j) body) async {
    final journal = Journal(_db, clock().toUtc());
    await _db.transaction(() => body(journal));
    return journal.undo;
  }

  Future<String> createCalendar(String name, String colorHex) async {
    final id = _uuid.v4();
    final now = clock().toUtc();
    final count = await _db.select(_db.calendars).get();
    await _db
        .into(_db.calendars)
        .insert(
          CalendarsCompanion.insert(
            id: id,
            name: name.trim(),
            colorHex: colorHex,
            sortOrder: Value(count.length),
            createdAt: now,
            updatedAt: now,
          ),
        );
    return id;
  }

  Future<UndoAction> updateCalendar(CalendarRow row) => _mutate(
    (j) => j.putCalendar(
      row.copyWith(name: row.name.trim(), updatedAt: j.now, isDirty: true),
    ),
  );

  /// Device-local; not a synced change.
  Future<void> setCalendarVisible(String id, bool visible) =>
      (_db.update(_db.calendars)..where((c) => c.id.equals(id))).write(
        CalendarsCompanion(isVisible: Value(visible)),
      );

  /// Tombstones the calendar and its events. The default calendar cannot be
  /// deleted.
  Future<UndoAction> deleteCalendar(CalendarRow row) => _mutate((j) async {
    if (row.isDefault) throw StateError('Default calendar cannot be deleted');
    await j.putCalendar(
      row.copyWith(deletedAt: Value(j.now), updatedAt: j.now, isDirty: true),
    );
    final events = await (_db.select(
      _db.events,
    )..where((e) => e.calendarId.equals(row.id) & e.deletedAt.isNull())).get();
    for (final e in events) {
      await j.putEvent(
        e.copyWith(deletedAt: Value(j.now), updatedAt: j.now, isDirty: true),
      );
    }
  });

  Future<String> createCategory(String name, String colorHex) async {
    final id = _uuid.v4();
    final now = clock().toUtc();
    final all = await _db.select(_db.categories).get();
    final order = all.isEmpty
        ? 0
        : all.map((c) => c.sortOrder).reduce((a, b) => a > b ? a : b) + 1;
    await _db
        .into(_db.categories)
        .insert(
          CategoriesCompanion.insert(
            id: id,
            name: name.trim(),
            colorHex: colorHex,
            sortOrder: Value(order),
            createdAt: now,
            updatedAt: now,
          ),
        );
    return id;
  }

  Future<UndoAction> updateCategory(CategoryRow row) => _mutate(
    (j) => j.putCategory(
      row.copyWith(name: row.name.trim(), updatedAt: j.now, isDirty: true),
    ),
  );

  /// Events keep their category snapshot (name/color), so they keep looking
  /// the same after the category is gone.
  Future<UndoAction> deleteCategory(CategoryRow row) => _mutate(
    (j) => j.putCategory(
      row.copyWith(deletedAt: Value(j.now), updatedAt: j.now, isDirty: true),
    ),
  );

  /// Persists the order of [ordered] (all live categories).
  Future<void> reorderCategories(List<CategoryRow> ordered) =>
      _db.transaction(() async {
        final now = clock().toUtc();
        for (var i = 0; i < ordered.length; i++) {
          if (ordered[i].sortOrder == i) continue;
          await (_db.update(
            _db.categories,
          )..where((c) => c.id.equals(ordered[i].id))).write(
            CategoriesCompanion(
              sortOrder: Value(i),
              updatedAt: Value(now),
              isDirty: const Value(true),
            ),
          );
        }
      });
}
