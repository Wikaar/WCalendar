import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:wcalendar/core/time/zone.dart';
import 'package:wcalendar/features/calendar/domain/timeline_layout.dart';
import 'package:wcalendar/features/events/domain/occurrence.dart';

import '../features/events/test_rows.dart';
import '../support.dart';

const _look = EventLook(color: Color(0xFF2878F0));

/// Budgets for a dense family calendar (docs/ACCEPTANCE_CRITERIA.md →
/// Performance). Generous so slow CI machines pass; a regression to
/// quadratic work still fails them by a wide margin.
void main() {
  setUpAll(initTimeZones);

  final berlin = ZoneConverter.named('Europe/Berlin');
  final events = [
    // 150 daily and weekly series over the whole year.
    for (var i = 0; i < 150; i++)
      timedEvent(
        'series-$i',
        DateTime.utc(2026, 1, 1 + i % 28, 6 + i % 14, (i % 4) * 15),
        DateTime.utc(2026, 1, 1 + i % 28, 7 + i % 14, (i % 4) * 15),
        zone: 'Europe/Berlin',
        rule: i.isEven ? 'FREQ=DAILY' : 'FREQ=WEEKLY;BYDAY=MO,WE,FR',
      ),
    // 3000 single events through the year.
    for (var i = 0; i < 3000; i++)
      timedEvent(
        'single-$i',
        DateTime.utc(2026, 1, 1, 8).add(Duration(hours: i * 3)),
        DateTime.utc(2026, 1, 1, 9).add(Duration(hours: i * 3)),
        zone: 'Europe/Berlin',
      ),
  ];

  test('a month of a dense calendar expands quickly', () {
    final watch = Stopwatch()..start();
    final month = expandOccurrences(
      events: events,
      exclusions: const [],
      from: DateTime.utc(2026, 11, 30),
      to: DateTime.utc(2027, 1, 11),
      display: berlin,
      look: (_) => _look,
    );
    watch.stop();
    expect(month.length, greaterThan(4000));
    expect(
      watch.elapsedMilliseconds,
      lessThan(1500),
      reason: '${watch.elapsed}',
    );
  });

  test('a crowded day lays out quickly and stays within columns', () {
    final spans = [
      for (var i = 0; i < 400; i++)
        TimelineSpan(
          value: i,
          id: '$i',
          start: (i * 7) % 1380,
          end: (i * 7) % 1380 + 30 + i % 90,
        ),
    ];
    final watch = Stopwatch()..start();
    final placed = layoutOverlaps(spans);
    watch.stop();
    expect(placed, hasLength(400));
    for (final p in placed) {
      expect(p.column, lessThan(p.columns));
    }
    expect(
      watch.elapsedMilliseconds,
      lessThan(500),
      reason: '${watch.elapsed}',
    );
  });

  testWidgets('the week view builds a dense week in one frame budget', (
    tester,
  ) async {
    final db = await pumpApp(tester, size: desktopSize);
    final calendarId = (await tester.runAsync(
      () => db.select(db.calendars).getSingle(),
    ))!.id;
    await tester.runAsync<void>(
      () => db.batch((b) {
        b.insertAll(db.events, [
          for (var i = 0; i < 400; i++)
            timedEvent(
              'week-$i',
              DateTime.utc(2026, 11, 30, 6).add(Duration(minutes: i * 25)),
              DateTime.utc(2026, 11, 30, 7).add(Duration(minutes: i * 25)),
            ).copyWith(calendarId: calendarId),
        ]);
      }),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Неделя'));
    final watch = Stopwatch()..start();
    await tester.pumpAndSettle();
    watch.stop();
    expect(find.text('week-10'), findsWidgets);
    expect(
      watch.elapsedMilliseconds,
      lessThan(3000),
      reason: '${watch.elapsed}',
    );
  });
}
