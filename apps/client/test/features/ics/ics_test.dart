import 'package:flutter_test/flutter_test.dart';
import 'package:wcalendar/data/db/database.dart';
import 'package:wcalendar/features/ics/data/ics_repository.dart';
import 'package:wcalendar/features/ics/domain/ics.dart';

import '../../support.dart';

const sample = '''BEGIN:VCALENDAR\r
VERSION:2.0\r
PRODID:-//Example//EN\r
X-WR-CALNAME:Семья\r
BEGIN:VEVENT\r
UID:yoga@example\r
DTSTART;TZID=Europe/Berlin:20261207T180000\r
DTEND;TZID=Europe/Berlin:20261207T190000\r
RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=6\r
EXDATE;TZID=Europe/Berlin:20261221T180000\r
SUMMARY:Йога\\, зал 2\r
DESCRIPTION:Взять коврик\\nи воду\r
BEGIN:VALARM\r
ACTION:DISPLAY\r
TRIGGER:-PT30M\r
END:VALARM\r
END:VEVENT\r
BEGIN:VEVENT\r
UID:yoga@example\r
RECURRENCE-ID;TZID=Europe/Berlin:20261214T180000\r
DTSTART;TZID=Europe/Berlin:20261214T190000\r
DTEND;TZID=Europe/Berlin:20261214T200000\r
SUMMARY:Йога (позже)\r
END:VEVENT\r
BEGIN:VEVENT\r
UID:yoga@example\r
RECURRENCE-ID;TZID=Europe/Berlin:20261228T180000\r
DTSTART;TZID=Europe/Berlin:20261228T180000\r
STATUS:CANCELLED\r
SUMMARY:Йога\r
END:VEVENT\r
BEGIN:VEVENT\r
UID:holiday@example\r
DTSTART;VALUE=DATE:20261231\r
DTEND;VALUE=DATE:20270102\r
SUMMARY:Новый год у бабушки, с очень длинным названием, которое нужно перенести на новую строку\r
CLASS:PRIVATE\r
END:VEVENT\r
BEGIN:VEVENT\r
UID:broken@example\r
SUMMARY:Без даты\r
END:VEVENT\r
BEGIN:VEVENT\r
UID:lastmon@example\r
DTSTART:20261228T090000Z\r
DURATION:PT45M\r
RRULE:FREQ=MONTHLY;BYDAY=-1MO\r
SUMMARY:Отчёт\r
END:VEVENT\r
END:VCALENDAR\r
''';

void main() {
  test('parses events, series, changed and cancelled instances', () {
    final r = parseIcs(sample, defaultZone: 'UTC');
    expect(r.calendarName, 'Семья');
    expect(r.events, hasLength(5));
    expect(r.errors.single.title, 'Без даты');
    expect(r.warnings.single.title, 'Отчёт');

    final yoga = r.events.first;
    expect(yoga.title, 'Йога, зал 2');
    expect(yoga.description, 'Взять коврик\nи воду');
    expect(yoga.startUtc, DateTime.utc(2026, 12, 7, 17));
    expect(yoga.timezoneId, 'Europe/Berlin');
    expect(yoga.rule, 'FREQ=WEEKLY;BYDAY=MO;COUNT=6');
    expect(yoga.exdateKeys, ['2026-12-21T17:00:00.000Z']);
    expect(yoga.reminderMinutes, [30]);

    expect(r.events[1].recurrenceKey, '2026-12-14T17:00:00.000Z');
    expect(r.events[2].cancelled, isTrue);
    final holiday = r.events[3];
    expect(holiday.isAllDay, isTrue);
    expect(holiday.endDateExclusive, '2027-01-02');
    expect(holiday.isPrivate, isTrue);
    final report = r.events[4];
    expect(report.rule, isNull);
    expect(report.endUtc, DateTime.utc(2026, 12, 28, 9, 45));
  });

  test('rejects text that is not iCalendar', () {
    expect(
      () => parseIcs('hello', defaultZone: 'UTC'),
      throwsA(isA<IcsFormatException>()),
    );
  });

  test('import is repeatable and export reads back the same events', () async {
    final db = testDatabase();
    addTearDown(db.close);
    final calendar = (await db.select(db.calendars).getSingle()).id;
    final repo = IcsRepository(db, clock: () => testNow);
    final parsed = parseIcs(sample, defaultZone: 'UTC');

    final first = await repo.import(parsed, calendar);
    expect(first.created, 4); // yoga, its override, holiday, report
    expect(first.skipped, 1);
    final second = await repo.import(parsed, calendar);
    expect(second.created, 0);
    expect(second.updated, 4);
    final events = await (db.select(
      db.events,
    )..where((e) => e.deletedAt.isNull())).get();
    expect(events, hasLength(4));
    final exclusions = await db.select(db.eventExclusions).get();
    expect(exclusions.map((x) => x.originalInstanceKey).toSet(), {
      '2026-12-21T17:00:00.000Z',
      '2026-12-28T17:00:00.000Z',
    });
    expect(
      events.every((e) => e.isDirty),
      isTrue,
      reason: 'imported rows are synced like local edits',
    );

    final text = await repo.export(calendar);
    expect(text, contains('DTSTART;TZID=Europe/Berlin:20261207T180000'));
    expect(text, contains('RECURRENCE-ID:20261214T170000Z'));
    expect(text.split('\r\n').every((l) => l.length <= 75), isTrue);

    final back = parseIcs(text, defaultZone: 'UTC');
    expect(back.errors, isEmpty);
    expect(back.events, hasLength(4));
    final yoga = back.events.firstWhere((e) => e.rule != null);
    expect(yoga.startUtc, DateTime.utc(2026, 12, 7, 17));
    expect(yoga.exdateKeys, hasLength(2));
    expect(yoga.reminderMinutes, [30]);
    final holiday = back.events.firstWhere((e) => e.isAllDay);
    expect(holiday.title, startsWith('Новый год у бабушки'));
    expect(holiday.title, endsWith('новую строку'));

    // The re-imported file targets another calendar without touching this one.
    final other = await db
        .into(db.calendars)
        .insertReturning(
          CalendarsCompanion.insert(
            id: 'other',
            name: 'Копия',
            colorHex: '#2878F0',
            createdAt: testNow,
            updatedAt: testNow,
          ),
        );
    final copy = await repo.import(back, other.id);
    expect(copy.created, 4);
  });
}
