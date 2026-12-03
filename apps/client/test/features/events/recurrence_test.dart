import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:wcalendar/core/time/zone.dart';
import 'package:wcalendar/features/calendar/domain/timeline_layout.dart';
import 'package:wcalendar/features/events/domain/occurrence.dart';
import 'package:wcalendar/features/events/domain/recurrence.dart';

import 'test_rows.dart';

const _look = EventLook(color: Color(0xFF2878F0));
EventLook look(Object? _) => _look;

DateTime d(int y, int m, int day, [int h = 0, int min = 0]) =>
    DateTime.utc(y, m, day, h, min);

void main() {
  setUpAll(initTimeZones);

  group('RecurrenceRule', () {
    test('round-trips the supported subset', () {
      for (final text in [
        'FREQ=DAILY',
        'FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE,FR;COUNT=10',
        'FREQ=MONTHLY;UNTIL=20271231T225959Z',
        'FREQ=YEARLY;UNTIL=20301231',
      ]) {
        expect(RecurrenceRule.parse(text).toString(), text);
      }
      expect(
        RecurrenceRule.parse('RRULE:FREQ=DAILY').frequency,
        Frequency.daily,
      );
    });

    test('rejects unsupported parts', () {
      expect(() => RecurrenceRule.parse('FREQ=HOURLY'), throwsFormatException);
      expect(
        () => RecurrenceRule.parse('FREQ=MONTHLY;BYDAY=1MO'),
        throwsFormatException,
      );
      expect(
        () => RecurrenceRule.parse('FREQ=DAILY;COUNT=2;UNTIL=20270101'),
        throwsFormatException,
      );
      expect(RecurrenceRule.tryParse('garbage'), isNull);
    });

    test('weekly BYDAY with interval and count', () {
      final rule = RecurrenceRule.parse(
        'FREQ=WEEKLY;INTERVAL=2;BYDAY=TU,TH;COUNT=5',
      );
      // Thursday 3 Dec 2026.
      expect(rule.wallStarts(d(2026, 12, 3, 9)).toList(), [
        d(2026, 12, 3, 9),
        d(2026, 12, 15, 9),
        d(2026, 12, 17, 9),
        d(2026, 12, 29, 9),
        d(2026, 12, 31, 9),
      ]);
    });

    test('start outside BYDAY is still the first instance', () {
      final rule = RecurrenceRule.parse('FREQ=WEEKLY;BYDAY=MO;COUNT=3');
      expect(rule.wallStarts(d(2026, 12, 3, 9)).toList(), [
        d(2026, 12, 3, 9),
        d(2026, 12, 7, 9),
        d(2026, 12, 14, 9),
      ]);
    });

    test('monthly on the 31st skips short months; yearly 29 Feb skips', () {
      final monthly = RecurrenceRule.parse('FREQ=MONTHLY;COUNT=4');
      expect(monthly.wallStarts(d(2027, 1, 31)).toList(), [
        d(2027, 1, 31),
        d(2027, 3, 31),
        d(2027, 5, 31),
        d(2027, 7, 31),
      ]);
      final yearly = RecurrenceRule.parse('FREQ=YEARLY;COUNT=2');
      expect(yearly.wallStarts(d(2028, 2, 29)).toList(), [
        d(2028, 2, 29),
        d(2032, 2, 29),
      ]);
    });
  });

  group('expandOccurrences', () {
    final berlin = ZoneConverter.named('Europe/Berlin');

    test('daily 09:00 Berlin keeps wall time across the DST switch', () {
      final master = timedEvent(
        'm',
        d(2027, 3, 26, 9),
        d(2027, 3, 26, 10),
        zone: 'Europe/Berlin',
        rule: 'FREQ=DAILY',
      );
      final list = expandOccurrences(
        events: [master],
        exclusions: const [],
        from: d(2027, 3, 26),
        to: d(2027, 3, 30),
        display: berlin,
        look: look,
      );
      expect(list.map((o) => o.start), [
        d(2027, 3, 26, 9),
        d(2027, 3, 27, 9),
        d(2027, 3, 28, 9),
        d(2027, 3, 29, 9),
      ]);
      // The instant differs: UTC+1 before, UTC+2 after 28 March.
      expect(list.first.instanceKey, '2027-03-26T08:00:00.000Z');
      expect(list.last.instanceKey, '2027-03-29T07:00:00.000Z');
    });

    test('displayed in UTC the Berlin series shifts by the offset', () {
      final master = timedEvent(
        'm',
        d(2027, 3, 27, 9),
        d(2027, 3, 27, 10),
        zone: 'Europe/Berlin',
        rule: 'FREQ=DAILY;COUNT=2',
      );
      final list = expandOccurrences(
        events: [master],
        exclusions: const [],
        from: d(2027, 3, 27),
        to: d(2027, 3, 29),
        display: ZoneConverter.named('UTC'),
        look: look,
      );
      expect(list.map((o) => o.start), [d(2027, 3, 27, 8), d(2027, 3, 28, 7)]);
    });

    test('exclusions and overrides replace instances', () {
      final master = timedEvent(
        'm',
        d(2026, 12, 1, 9),
        d(2026, 12, 1, 10),
        rule: 'FREQ=DAILY',
      );
      final key2 = instanceKeyFor(instantUtc: d(2026, 12, 2, 9));
      final key3 = instanceKeyFor(instantUtc: d(2026, 12, 3, 9));
      final override = timedEvent(
        'o',
        d(2026, 12, 3, 14),
        d(2026, 12, 3, 15),
        seriesId: 'm',
        instanceKey: key3,
      );
      final list = expandOccurrences(
        events: [master, override],
        exclusions: [exclusion('m', key2)],
        from: d(2026, 12, 1),
        to: d(2026, 12, 4),
        display: ZoneConverter.named('UTC'),
        look: look,
      );
      expect(list.map((o) => (o.event.id, o.start)), [
        ('m', d(2026, 12, 1, 9)),
        ('o', d(2026, 12, 3, 14)),
      ]);
      expect(list.last.series?.id, 'm');
      expect(list.last.instanceKey, key3);
    });

    test('UNTIL ends the series and COUNT splits are counted', () {
      final master = timedEvent(
        'm',
        d(2026, 12, 1, 9),
        d(2026, 12, 1, 10),
        rule: 'FREQ=DAILY;UNTIL=20261203T090000Z',
      );
      final list = expandOccurrences(
        events: [master],
        exclusions: const [],
        from: d(2026, 12, 1),
        to: d(2026, 12, 10),
        display: ZoneConverter.named('UTC'),
        look: look,
      );
      expect(list, hasLength(3));
      expect(
        instancesBefore(master, instanceKeyFor(instantUtc: d(2026, 12, 3, 9))),
        2,
      );
    });

    test('all-day events use dates and never shift with DST', () {
      final e = allDayEvent(
        'a',
        d(2027, 3, 28),
        d(2027, 3, 29),
        rule: 'FREQ=WEEKLY;COUNT=2',
      );
      final list = expandOccurrences(
        events: [e],
        exclusions: const [],
        from: d(2027, 3, 1),
        to: d(2027, 5, 1),
        display: berlin,
        look: look,
      );
      expect(list.map((o) => (o.start, o.end)), [
        (d(2027, 3, 28), d(2027, 3, 29)),
        (d(2027, 4, 4), d(2027, 4, 5)),
      ]);
      expect(list.first.instanceKey, '2027-03-28');
    });

    test('deleted rows and events outside the range are ignored', () {
      final list = expandOccurrences(
        events: [
          timedEvent(
            'gone',
            d(2026, 12, 3, 9),
            d(2026, 12, 3, 10),
            deletedAt: d(2026, 12, 2),
          ),
          timedEvent('before', d(2026, 12, 2, 9), d(2026, 12, 3)),
          timedEvent('in', d(2026, 12, 3, 23), d(2026, 12, 4, 1)),
        ],
        exclusions: const [],
        from: d(2026, 12, 3),
        to: d(2026, 12, 4),
        display: ZoneConverter.named('UTC'),
        look: look,
      );
      expect(list.map((o) => o.event.id), ['in']);
    });
  });

  group('layoutOverlaps', () {
    TimelineSpan<String> s(String id, int start, int end) =>
        TimelineSpan(value: id, id: id, start: start, end: end);

    test('overlapping chain shares columns, separate groups reset', () {
      final placed = layoutOverlaps([
        s('a', 540, 600),
        s('b', 570, 660),
        s('c', 600, 630),
        s('d', 720, 780),
      ]);
      final byId = {for (final p in placed) p.span.id: (p.column, p.columns)};
      expect(byId['a'], (0, 2));
      expect(byId['b'], (1, 2));
      expect(byId['c'], (0, 2)); // reuses a's column
      expect(byId['d'], (0, 1));
    });

    test('identical events get stable distinct columns', () {
      final first = layoutOverlaps([s('y', 60, 120), s('x', 60, 120)]);
      final again = layoutOverlaps([s('x', 60, 120), s('y', 60, 120)]);
      String order(List<PlacedSpan<String>> l) =>
          (l.toList()..sort((p, q) => p.column - q.column))
              .map((p) => p.span.id)
              .join();
      expect(order(first), 'xy');
      expect(order(again), 'xy');
    });

    test('snapping rounds to the nearest step', () {
      expect(snapWall(d(2026, 12, 3, 9, 7), 15), d(2026, 12, 3, 9, 0));
      expect(snapWall(d(2026, 12, 3, 9, 8), 15), d(2026, 12, 3, 9, 15));
      expect(snapWall(d(2026, 12, 3, 23, 58), 15), d(2026, 12, 4));
    });
  });
}
