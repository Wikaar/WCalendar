/// Calendar views from docs/PRODUCT_SPEC.md §5.4.
enum CalendarView { day, week, month, year }

/// Pure date arithmetic for calendar navigation.
///
/// All calendar dates and wall-clock times in the UI are "naive" values stored
/// in `DateTime.utc(...)` objects: the components are what the user sees in
/// the display time zone, and arithmetic never shifts them because UTC has no
/// DST. Conversion to and from real instants happens only in
/// `core/time/zone.dart`.
abstract final class CalendarNavigation {
  /// Date-only copy of [value].
  static DateTime dateOnly(DateTime value) =>
      DateTime.utc(value.year, value.month, value.day);

  static DateTime addDays(DateTime date, int days) =>
      // Calendar arithmetic, not Duration: stays correct across DST changes.
      DateTime.utc(date.year, date.month, date.day + days);

  /// Adds [months], clamping the day to the target month's length
  /// (31 Jan + 1 month = 28/29 Feb).
  static DateTime addMonths(DateTime date, int months) {
    final firstOfTarget = DateTime.utc(date.year, date.month + months);
    final lastDay = daysInMonth(firstOfTarget.year, firstOfTarget.month);
    return DateTime.utc(
      firstOfTarget.year,
      firstOfTarget.month,
      date.day > lastDay ? lastDay : date.day,
    );
  }

  static int daysInMonth(int year, int month) =>
      DateTime.utc(year, month + 1, 0).day;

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
  static DateTime step(
    DateTime date,
    CalendarView view,
    int direction, {
    bool compact = false,
  }) => switch (view) {
    CalendarView.day => addDays(date, direction),
    CalendarView.week when compact => addDays(
      date,
      compactWeekDays * direction,
    ),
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
      DateTime.utc(month.year, month.month),
      weekStart: weekStart,
    );
    return List.generate(42, (i) => addDays(first, i), growable: false);
  }

  /// Days shown by the week view on compact screens (docs/UX_SPEC.md S02:
  /// paging instead of squeezing seven columns).
  static const compactWeekDays = 3;

  /// Days shown by the day/week timeline for [date]: one day, the week
  /// containing [date], or [compactWeekDays] days starting at [date].
  static List<DateTime> visibleDays(
    DateTime date,
    CalendarView view, {
    int weekStart = DateTime.monday,
    bool compact = false,
  }) {
    final (first, count) = switch (view) {
      CalendarView.week when compact => (dateOnly(date), compactWeekDays),
      CalendarView.week => (startOfWeek(date, weekStart: weekStart), 7),
      _ => (dateOnly(date), 1),
    };
    return List.generate(count, (i) => addDays(first, i), growable: false);
  }

  /// Naive date range `[from, to)` whose events [view] needs for [date].
  static (DateTime, DateTime) range(
    DateTime date,
    CalendarView view, {
    int weekStart = DateTime.monday,
    bool compact = false,
  }) {
    switch (view) {
      case CalendarView.day:
      case CalendarView.week:
        final days = visibleDays(
          date,
          view,
          weekStart: weekStart,
          compact: compact,
        );
        return (days.first, addDays(days.last, 1));
      case CalendarView.month:
        final grid = monthGrid(date, weekStart: weekStart);
        return (grid.first, addDays(grid.last, 1));
      case CalendarView.year:
        return (DateTime.utc(date.year), DateTime.utc(date.year + 1));
    }
  }

  static bool isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}
