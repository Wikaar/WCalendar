import 'package:intl/intl.dart';

import '../domain/calendar_navigation.dart';

/// Locale-aware labels for calendar periods. Requires
/// `initializeDateFormatting(locale)` (done in `main`).
final class CalendarFormat {
  CalendarFormat(this.locale);

  final String locale;

  /// Title for the toolbar: "Среда, 3 декабря 2026", "1–7 декабря 2026",
  /// "Декабрь 2026", "2026".
  String periodTitle(
    DateTime date,
    CalendarView view, {
    int weekStart = DateTime.monday,
  }) {
    return switch (view) {
      CalendarView.day => _capitalize(
        DateFormat('EEEE, d MMMM y', locale).format(date),
      ),
      CalendarView.week => weekRange(
        CalendarNavigation.startOfWeek(date, weekStart: weekStart),
      ),
      CalendarView.month => monthTitle(date),
      CalendarView.year => DateFormat('y', locale).format(date),
    };
  }

  /// "Декабрь 2026".
  String monthTitle(DateTime date) =>
      _capitalize(DateFormat('LLLL y', locale).format(date));

  /// Range of the 7 days starting at [start].
  String weekRange(DateTime start) {
    final end = CalendarNavigation.addDays(start, 6);
    final dayMonth = DateFormat('d MMMM', locale);
    if (start.year != end.year) {
      final full = DateFormat('d MMMM y', locale);
      return '${full.format(start)} – ${full.format(end)}';
    }
    if (start.month != end.month) {
      return '${dayMonth.format(start)} – ${dayMonth.format(end)} ${end.year}';
    }
    return '${start.day}–${dayMonth.format(end)} ${end.year}';
  }

  /// Short weekday names in display order, e.g. ["пн", "вт", … "вс"].
  List<String> weekdayShort({int weekStart = DateTime.monday}) {
    final format = DateFormat('E', locale);
    // 2024-01-01 was a Monday.
    return List.generate(7, (i) {
      final weekday = (weekStart - 1 + i) % 7; // 0 = Monday
      return format.format(DateTime(2024, 1, 1 + weekday)).replaceAll('.', '');
    });
  }

  /// "3 декабря" — accessible label for a day cell.
  String dayLabel(DateTime date) =>
      DateFormat('EEEE, d MMMM y', locale).format(date);

  static String _capitalize(String text) =>
      text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
}
