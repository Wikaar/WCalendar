import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:wcalendar/features/calendar/domain/calendar_navigation.dart';
import 'package:wcalendar/features/calendar/presentation/calendar_format.dart';

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  group('CalendarNavigation', () {
    test('week starts on Monday by default and on Sunday when asked', () {
      final thursday = DateTime.utc(2026, 12, 3);
      expect(
        CalendarNavigation.startOfWeek(thursday),
        DateTime.utc(2026, 11, 30),
      );
      expect(
        CalendarNavigation.startOfWeek(thursday, weekStart: DateTime.sunday),
        DateTime.utc(2026, 11, 29),
      );
    });

    test('month step clamps to the end of shorter months', () {
      expect(
        CalendarNavigation.step(
          DateTime.utc(2027, 1, 31),
          CalendarView.month,
          1,
        ),
        DateTime.utc(2027, 2, 28),
      );
      expect(
        CalendarNavigation.step(
          DateTime.utc(2028, 3, 31),
          CalendarView.month,
          -1,
        ),
        DateTime.utc(2028, 2, 29),
      );
    });

    test('day and week steps cross DST changes without time drift', () {
      // Europe/Berlin switches on 2027-03-28; date arithmetic must not drift.
      final next = CalendarNavigation.step(
        DateTime.utc(2027, 3, 27),
        CalendarView.day,
        1,
      );
      expect(next, DateTime.utc(2027, 3, 28));
      expect(next.hour, 0);
      expect(
        CalendarNavigation.step(
          DateTime.utc(2027, 3, 24),
          CalendarView.week,
          1,
        ),
        DateTime.utc(2027, 3, 31),
      );
    });

    test('year step keeps 29 February valid', () {
      expect(
        CalendarNavigation.step(
          DateTime.utc(2028, 2, 29),
          CalendarView.year,
          1,
        ),
        DateTime.utc(2029, 2, 28),
      );
    });

    test('month grid has 42 days starting on the week start', () {
      final grid = CalendarNavigation.monthGrid(DateTime.utc(2026, 12));
      expect(grid, hasLength(42));
      expect(grid.first, DateTime.utc(2026, 11, 30));
      expect(grid.first.weekday, DateTime.monday);
      expect(grid.last, DateTime.utc(2027, 1, 10));
    });
  });

  group('CalendarFormat (ru)', () {
    final format = CalendarFormat('ru');
    final date = DateTime.utc(2026, 12, 3);

    test('period titles', () {
      expect(
        format.periodTitle(date, CalendarView.day),
        'Четверг, 3 декабря 2026',
      );
      expect(
        format.periodTitle(date, CalendarView.week),
        '30 ноября – 6 декабря 2026',
      );
      expect(
        format.periodTitle(DateTime.utc(2026, 12, 10), CalendarView.week),
        '7–13 декабря 2026',
      );
      expect(
        format.periodTitle(DateTime.utc(2026, 12, 30), CalendarView.week),
        '28 декабря 2026 – 3 января 2027',
      );
      expect(format.periodTitle(date, CalendarView.month), 'Декабрь 2026');
      expect(format.periodTitle(date, CalendarView.year), '2026');
    });

    test('weekday names start on Monday', () {
      expect(format.weekdayShort(), ['пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'вс']);
    });
  });
}
