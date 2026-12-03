import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:wcalendar/core/time/zone.dart';
import 'package:wcalendar/features/events/domain/occurrence.dart';

import 'test_rows.dart';

const _look = EventLook(color: Color(0xFF2878F0));

/// Instance keys of a timed series that starts at [wall] in [zone]. The same
/// cases are in the server's RecurrenceTests: both sides must agree on keys.
List<String?> keys(DateTime wall, String zone, String rule, int days) {
  final master = timedEvent(
    'm',
    wall,
    wall.add(const Duration(hours: 1)),
    zone: zone,
    rule: rule,
  );
  final from = DateTime.utc(wall.year, wall.month, wall.day);
  return expandOccurrences(
    events: [master],
    exclusions: const [],
    from: from,
    to: from.add(Duration(days: days)),
    display: ZoneConverter.named(zone),
    look: (_) => _look,
  ).map((o) => o.instanceKey).toList();
}

void main() {
  setUpAll(initTimeZones);

  test('a wall time in the spring gap moves forward', () {
    expect(
      keys(
        DateTime.utc(2026, 3, 28, 2, 30),
        'Europe/Berlin',
        'FREQ=DAILY;COUNT=3',
        5,
      ),
      [
        '2026-03-28T01:30:00.000Z',
        '2026-03-29T01:30:00.000Z',
        '2026-03-30T00:30:00.000Z',
      ],
    );
  });

  test('an ambiguous autumn wall time uses the first occurrence', () {
    expect(
      keys(
        DateTime.utc(2026, 10, 24, 2, 30),
        'Europe/Berlin',
        'FREQ=DAILY;COUNT=3',
        5,
      ),
      [
        '2026-10-24T00:30:00.000Z',
        '2026-10-25T00:30:00.000Z',
        '2026-10-26T01:30:00.000Z',
      ],
    );
  });

  test('southern hemisphere and American transitions keep wall time', () {
    expect(
      keys(
        DateTime.utc(2026, 10, 3, 8),
        'Australia/Sydney',
        'FREQ=DAILY;COUNT=3',
        5,
      ),
      [
        '2026-10-02T22:00:00.000Z',
        '2026-10-03T21:00:00.000Z',
        '2026-10-04T21:00:00.000Z',
      ],
    );
    expect(
      keys(
        DateTime.utc(2026, 10, 26, 18),
        'America/New_York',
        'FREQ=WEEKLY;BYDAY=MO,FR;COUNT=4',
        14,
      ),
      [
        '2026-10-26T22:00:00.000Z',
        '2026-10-30T22:00:00.000Z',
        '2026-11-02T23:00:00.000Z',
        '2026-11-06T23:00:00.000Z',
      ],
    );
  });

  test('zones without daylight saving keep the same offset', () {
    expect(
      keys(
        DateTime.utc(2026, 3, 27, 9),
        'Europe/Moscow',
        'FREQ=DAILY;COUNT=4',
        6,
      ),
      [
        '2026-03-27T06:00:00.000Z',
        '2026-03-28T06:00:00.000Z',
        '2026-03-29T06:00:00.000Z',
        '2026-03-30T06:00:00.000Z',
      ],
    );
  });

  test('a series shown in another zone moves with that zone', () {
    // 09:00 Moscow seen from Berlin: 07:00 before the switch, 08:00 after.
    final master = timedEvent(
      'm',
      DateTime.utc(2026, 3, 28, 9),
      DateTime.utc(2026, 3, 28, 10),
      zone: 'Europe/Moscow',
      rule: 'FREQ=DAILY;COUNT=2',
    );
    final list = expandOccurrences(
      events: [master],
      exclusions: const [],
      from: DateTime.utc(2026, 3, 28),
      to: DateTime.utc(2026, 3, 30),
      display: ZoneConverter.named('Europe/Berlin'),
      look: (_) => _look,
    );
    expect(list.map((o) => o.start.hour), [7, 8]);
  });
}
