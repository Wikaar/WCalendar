import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wcalendar/core/theme/tokens.dart';
import 'package:wcalendar/core/time/zone.dart';
import 'package:wcalendar/data/db/database.dart';
import 'package:wcalendar/data/db/seed.dart';
import 'package:wcalendar/features/events/data/event_repository.dart';
import 'package:wcalendar/features/events/domain/event_draft.dart';
import 'package:wcalendar/features/events/domain/occurrence.dart';
import 'package:wcalendar/features/events/domain/recurrence.dart';

DateTime d(int y, int m, int day, [int h = 0, int min = 0]) =>
    DateTime.utc(y, m, day, h, min);

void main() {
  late AppDatabase db;
  late EventRepository repo;
  late String calendarId;

  setUpAll(() {
    initTimeZones();
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() async {
    db = AppDatabase(
      NativeDatabase.memory(),
      seed: SeedData(
        calendarName: 'Личный',
        categoryNames: {for (final c in WCategory.values) c: c.name},
        now: DateTime.utc(2026, 12, 1),
      ),
    );
    repo = EventRepository(
      db,
      clock: () => DateTime.utc(2026, 12, 3, 10),
      display: ZoneConverter.named('Europe/Berlin'),
    );
    calendarId = (await db.select(db.calendars).getSingle()).id;
  });
  tearDown(() => db.close());

  EventDraft draft({
    String title = 'Standup',
    DateTime? start,
    DateTime? end,
    RecurrenceRule? rule,
    List<int>? reminders,
  }) => EventDraft(
    title: title,
    isAllDay: false,
    start: start ?? d(2026, 12, 1, 9),
    end: end ?? d(2026, 12, 1, 9, 30),
    calendarId: calendarId,
    rule: rule,
    reminderMinutes: reminders,
  );

  Future<List<EventOccurrence>> week() =>
      repo.occurrencesIn(d(2026, 11, 30), d(2026, 12, 7));

  String starts(List<EventOccurrence> list) => list
      .map(
        (o) =>
            '${o.start.day}:${o.start.hour}${o.start.minute == 0 ? '' : ':${o.start.minute}'}',
      )
      .join(' ');

  test('create stores times in UTC, category snapshot and reminders', () async {
    final category = (await db.select(db.categories).get()).first;
    await repo.create(draft(reminders: [15, 5, 15])..categoryId = category.id);
    final row = await db.select(db.events).getSingle();
    expect(row.startAtUtc!.toUtc(), DateTime.utc(2026, 12, 1, 8)); // CET
    expect(row.timezoneId, 'Europe/Berlin');
    expect(row.categoryName, category.name);
    expect(row.categoryColorHex, category.colorHex);
    final occurrences = await week();
    expect(occurrences.single.start, d(2026, 12, 1, 9));
    expect(occurrences.single.look.categoryName, category.name);
    final reminders = await repo.remindersOf(row.id);
    expect(reminders.map((r) => r.minutesBefore), [5, 15]);
  });

  test('editing one instance creates an override; undo restores', () async {
    await repo.create(draft(rule: RecurrenceRule.parse('FREQ=DAILY')));
    final third = (await week())[2];
    final edit = await repo.draftFor(third);
    edit
      ..title = 'Moved'
      ..start = d(2026, 12, 3, 14)
      ..end = d(2026, 12, 3, 15);
    final undo = await repo.update(third, edit, EditScope.thisEvent);
    var list = await week();
    expect(starts(list), '1:9 2:9 3:14 4:9 5:9 6:9');
    expect(list[2].event.title, 'Moved');
    expect(list[2].isOverride, isTrue);
    await undo();
    list = await week();
    expect(starts(list), '1:9 2:9 3:9 4:9 5:9 6:9');
  });

  test('deleting one instance adds an exclusion', () async {
    await repo.create(draft(rule: RecurrenceRule.parse('FREQ=DAILY')));
    final undo = await repo.delete((await week())[1], EditScope.thisEvent);
    expect(starts(await week()), '1:9 3:9 4:9 5:9 6:9');
    await undo();
    expect(await week(), hasLength(6));
  });

  test('this and following splits the series and keeps COUNT total', () async {
    await repo.create(draft(rule: RecurrenceRule.parse('FREQ=DAILY;COUNT=5')));
    final fourth = (await week())[3];
    final edit = await repo.draftFor(fourth);
    edit
      ..start = d(2026, 12, 4, 11)
      ..end = d(2026, 12, 4, 11, 30);
    await repo.update(fourth, edit, EditScope.thisAndFollowing);
    final list = await week();
    expect(starts(list), '1:9 2:9 3:9 4:11 5:11');
    final masters = (await db.select(db.events).get())
        .where((e) => e.deletedAt == null && e.recurrenceRule != null)
        .map((e) => e.recurrenceRule)
        .toList();
    expect(masters, containsAll(['FREQ=DAILY;COUNT=3', 'FREQ=DAILY;COUNT=2']));
  });

  test('this and following with UNTIL and delete of the rest', () async {
    await repo.create(draft(rule: RecurrenceRule.parse('FREQ=DAILY')));
    final override = (await week())[4]; // 5 Dec, becomes an override
    final edit = await repo.draftFor(override)
      ..title = 'Special';
    await repo.update(override, edit, EditScope.thisEvent);
    await repo.delete((await week())[2], EditScope.thisAndFollowing);
    expect(starts(await week()), '1:9 2:9');
    final master = (await db.select(db.events).get()).firstWhere(
      (e) => e.recurrenceRule != null,
    );
    // Ends one second before 3 Dec 09:00 Berlin (08:00 UTC).
    expect(master.recurrenceRule, 'FREQ=DAILY;UNTIL=20261203T075959Z');
    final liveOverrides = (await db.select(db.events).get()).where(
      (e) => e.seriesEventId != null && e.deletedAt == null,
    );
    expect(liveOverrides, isEmpty);
  });

  test(
    'editing all instances shifts the series and drops exceptions',
    () async {
      await repo.create(draft(rule: RecurrenceRule.parse('FREQ=DAILY')));
      await repo.delete((await week())[1], EditScope.thisEvent);
      final fourth = (await week())[2]; // 4 Dec
      final edit = await repo.draftFor(fourth);
      edit
        ..title = 'Later'
        ..start = d(2026, 12, 4, 10)
        ..end = d(2026, 12, 4, 10, 30);
      await repo.update(fourth, edit, EditScope.all);
      final list = await week();
      expect(starts(list), '1:10 2:10 3:10 4:10 5:10 6:10');
      expect(list.every((o) => o.event.title == 'Later'), isTrue);
    },
  );

  test('delete entire series and undo', () async {
    await repo.create(
      draft(rule: RecurrenceRule.parse('FREQ=WEEKLY;BYDAY=TU,TH')),
    );
    expect(starts(await week()), '1:9 3:9');
    final undo = await repo.delete((await week()).last, EditScope.all);
    expect(await week(), isEmpty);
    await undo();
    expect(starts(await week()), '1:9 3:9');
  });

  test(
    'moving a single event keeps duration; hidden calendars are skipped',
    () async {
      await repo.create(draft());
      final o = (await week()).single;
      await repo.moveTo(o, d(2026, 12, 2, 13), d(2026, 12, 2, 13, 30));
      expect(starts(await week()), '2:13');
      await (db.update(db.calendars))
          .write(const CalendarsCompanion(isVisible: Value(false)));
      expect(await week(), isEmpty);
    },
  );

  test('all-day event end date is exclusive', () async {
    await repo.create(
      EventDraft(
        title: 'Holiday',
        isAllDay: true,
        start: d(2026, 12, 3),
        end: d(2026, 12, 4),
        calendarId: calendarId,
      ),
    );
    final row = await db.select(db.events).getSingle();
    expect((row.startDate, row.endDateExclusive), ('2026-12-03', '2026-12-04'));
    expect(await repo.occurrencesIn(d(2026, 12, 4), d(2026, 12, 5)), isEmpty);
    expect(
      await repo.occurrencesIn(d(2026, 12, 3), d(2026, 12, 4)),
      hasLength(1),
    );
  });
}
