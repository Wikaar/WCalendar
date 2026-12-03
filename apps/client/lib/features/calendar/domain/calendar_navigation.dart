/// Calendar views from docs/PRODUCT_SPEC.md §5.4.
enum CalendarView { day, week, month, year }

/// Pure date arithmetic for calendar navigation. All values are local calendar
/// dates (time part zero); no time zones are involved at this level.
abstract final class CalendarNavigation {
  /// Date-only copy of [value].
  static DateTime dateOnly(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  static DateTime addDays(DateTime date, int days) =>
      // Calendar arithmetic, not Duration: stays correct across DST changes.
      DateTime(date.year, date.month, date.day + days);

  /// Adds [months], clamping the day to the target month's length
  /// (31 Jan + 1 month = 28/29 Feb).
  static DateTime addMonths(DateTime date, int months) {
    final firstOfTarget = DateTime(date.year, date.month + months);
    final lastDay = daysInMonth(firstOfTarget.year, firstOfTarget.month);
    return DateTime(
      firstOfTarget.year,
      firstOfTarget.month,
      date.day > lastDay ? lastDay : date.day,
    );
  }

  static int daysInMonth(int year, int month) =>
      DateTime(year, month + 1, 0).day;

  /// First day of the week containing [date]. [weekStart] uses
  /// [DateTime.monday]..[DateTime.sunday].
  static DateTime startOfWeek(
    DateTime date, {
    int weekStart = DateTime.monday,
  }) {
    final offset = (date.weekday - weekStart) % 7;
    return addDays(dateOnly(date), -offset);
  }

  /// Moves [date] by one period of [view] in [direction] (-1 or +1).
  static DateTime step(DateTime date, CalendarView view, int direction) =>
      switch (view) {
        CalendarView.day => addDays(date, direction),
        CalendarView.week => addDays(date, 7 * direction),
        CalendarView.month => addMonths(date, direction),
        CalendarView.year => addMonths(date, 12 * direction),
      };

  /// The 6×7 grid of dates shown for the month of [month], starting on
  /// [weekStart]. Always 42 days so the layout does not jump.
  static List<DateTime> monthGrid(
    DateTime month, {
    int weekStart = DateTime.monday,
  }) {
    final first = startOfWeek(
      DateTime(month.year, month.month),
      weekStart: weekStart,
    );
    return List.generate(42, (i) => addDays(first, i), growable: false);
  }

  static bool isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}
