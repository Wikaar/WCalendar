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
    bool compact = false,
  }) {
    return switch (view) {
      CalendarView.day => _capitalize(
        DateFormat('EEEE, d MMMM y', locale).format(date),
      ),
      CalendarView.week => weekRange(
        CalendarNavigation.visibleDays(
          date,
          view,
          weekStart: weekStart,
          compact: compact,
        ).first,
        days: compact ? CalendarNavigation.compactWeekDays : 7,
      ),
      CalendarView.month => monthTitle(date),
      CalendarView.year => DateFormat('y', locale).format(date),
    };
  }

  /// "Декабрь 2026".
  String monthTitle(DateTime date) =>
      _capitalize(DateFormat('LLLL y', locale).format(date));

  /// Range of the [days] days starting at [start].
  String weekRange(DateTime start, {int days = 7}) {
    final end = CalendarNavigation.addDays(start, days - 1);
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

  /// "9:05" / "09:05" (24 h) or "9:05 AM" (12 h).
  String time(DateTime wall, {required bool use24h}) =>
      DateFormat(use24h ? 'HH:mm' : 'h:mm a', locale).format(wall);

  /// "09:00–10:30".
  String timeRange(DateTime start, DateTime end, {required bool use24h}) =>
      '${time(start, use24h: use24h)}–${time(end, use24h: use24h)}';

  /// Hour label for the time ruler: "09:00" or "9 AM".
  String hour(int hour, {required bool use24h}) => DateFormat(
    use24h ? 'HH:mm' : 'h a',
    locale,
  ).format(DateTime.utc(2024, 1, 1, hour));

  /// "Чт, 3 дек." style short date.
  String shortDate(DateTime date) =>
      DateFormat('EE, d MMM', locale).format(date);

  /// "3 декабря 2026".
  String longDate(DateTime date) => DateFormat('d MMMM y', locale).format(date);

  /// "Четверг, 3 декабря".
  String dayMonth(DateTime date) =>
      _capitalize(DateFormat('EEEE, d MMMM', locale).format(date));

  /// "Январь" — standalone month name.
  String monthName(DateTime date) =>
      _capitalize(DateFormat('LLLL', locale).format(date));

  static String capitalize(String text) => _capitalize(text);

  static String _capitalize(String text) =>
      text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
}
