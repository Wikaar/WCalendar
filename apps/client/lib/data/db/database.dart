import 'package:drift/drift.dart';

import 'seed.dart';

part 'database.g.dart';

/// Columns shared by every synced entity (docs/DATA_MODEL.md). `version` is
/// assigned by the server (0 = never synced); `isDirty` marks rows that have
/// local changes not yet sent (used by the sync engine in Phase 4).
mixin SyncColumns on Table {
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();
  BoolColumn get isDirty => boolean().withDefault(const Constant(true))();
}

@DataClassName('CalendarRow')
class Calendars extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get description => text().nullable()();
  TextColumn get colorHex => text()();
  BoolColumn get isDefault => boolean().withDefault(const Constant(false))();
  BoolColumn get isArchived => boolean().withDefault(const Constant(false))();

  /// Device-local display preference, not synced.
  BoolColumn get isVisible => boolean().withDefault(const Constant(true))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('CategoryRow')
class Categories extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get colorHex => text()();
  TextColumn get iconKey => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  BoolColumn get isDefault => boolean().withDefault(const Constant(false))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Event: single, recurring series master (has [recurrenceRule]) or override
/// of one instance (has [seriesEventId] + [originalInstanceKey]).
@DataClassName('EventRow')
class Events extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get calendarId => text()();
  TextColumn get title => text()();
  TextColumn get description => text().nullable()();
  TextColumn get location => text().nullable()();
  TextColumn get url => text().nullable()();

  /// Timed events: UTC instants. Null for all-day events.
  DateTimeColumn get startAtUtc => dateTime().nullable()();
  DateTimeColumn get endAtUtc => dateTime().nullable()();

  /// All-day events: ISO dates `yyyy-MM-dd`, end exclusive.
  TextColumn get startDate => text().nullable()();
  TextColumn get endDateExclusive => text().nullable()();

  TextColumn get timezoneId => text()();
  BoolColumn get isAllDay => boolean().withDefault(const Constant(false))();
  TextColumn get categoryId => text().nullable()();
  TextColumn get categoryName => text().nullable()();
  TextColumn get categoryColorHex => text().nullable()();
  TextColumn get colorOverrideHex => text().nullable()();
  TextColumn get recurrenceRule => text().nullable()();
  TextColumn get seriesEventId => text().nullable()();
  TextColumn get originalInstanceKey => text().nullable()();

  /// CONFIRMED, TENTATIVE, CANCELLED.
  TextColumn get status => text().withDefault(const Constant('CONFIRMED'))();

  /// DEFAULT, PRIVATE.
  TextColumn get visibility => text().withDefault(const Constant('DEFAULT'))();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
    'CHECK ((is_all_day = 1 AND start_date IS NOT NULL AND '
        'end_date_exclusive IS NOT NULL AND start_at_utc IS NULL AND '
        'end_at_utc IS NULL) OR (is_all_day = 0 AND start_at_utc IS NOT NULL '
        'AND end_at_utc IS NOT NULL AND start_date IS NULL AND '
        'end_date_exclusive IS NULL))',
    'CHECK (series_event_id IS NULL OR recurrence_rule IS NULL)',
  ];
}

/// Part of the event aggregate: replaced as a whole with each event change.
@DataClassName('ReminderRow')
class Reminders extends Table {
  TextColumn get id => text()();
  TextColumn get eventId => text()();
  IntColumn get minutesBefore => integer()();

  /// PUSH_LOCAL, EMAIL, IN_APP.
  TextColumn get channel => text().withDefault(const Constant('PUSH_LOCAL'))();
  BoolColumn get isEnabled => boolean().withDefault(const Constant(true))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('ExclusionRow')
class EventExclusions extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get seriesEventId => text()();
  TextColumn get originalInstanceKey => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('TaskRow')
class Tasks extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get calendarId => text().nullable()();
  TextColumn get title => text()();
  TextColumn get notes => text().nullable()();
  DateTimeColumn get dueAtUtc => dateTime().nullable()();

  /// False: only the date of [dueAtUtc] (in [timezoneId]) matters.
  BoolColumn get dueHasTime => boolean().withDefault(const Constant(false))();
  TextColumn get timezoneId => text()();

  /// LOW, NORMAL, HIGH.
  TextColumn get priority => text().withDefault(const Constant('NORMAL'))();
  DateTimeColumn get completedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DriftDatabase(
  tables: [Calendars, Categories, Events, Reminders, EventExclusions, Tasks],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor, {this.seed});

  /// Default calendar and categories created with a new database.
  final SeedData? seed;

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await customStatement(
        'CREATE INDEX events_start ON events (start_at_utc)',
      );
      await customStatement(
        'CREATE INDEX events_start_date ON events (start_date)',
      );
      await customStatement(
        'CREATE INDEX events_series ON events (series_event_id)',
      );
      await customStatement(
        'CREATE UNIQUE INDEX events_override_key ON events '
        '(series_event_id, original_instance_key) '
        'WHERE series_event_id IS NOT NULL AND deleted_at IS NULL',
      );
      await customStatement(
        'CREATE INDEX reminders_event ON reminders (event_id)',
      );
      await customStatement(
        'CREATE INDEX exclusions_series ON event_exclusions (series_event_id)',
      );
      final seed = this.seed;
      if (seed != null) await seed.apply(this);
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
