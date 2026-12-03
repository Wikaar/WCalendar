import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/zone.dart';
import '../domain/calendar_navigation.dart';

/// What the calendar is showing: which view and around which date.
final class CalendarState {
  const CalendarState({required this.view, required this.focusedDate});

  final CalendarView view;

  /// Naive date in the display zone.
  final DateTime focusedDate;

  CalendarState copyWith({CalendarView? view, DateTime? focusedDate}) =>
      CalendarState(
        view: view ?? this.view,
        focusedDate: focusedDate ?? this.focusedDate,
      );
}

final calendarControllerProvider =
    NotifierProvider<CalendarController, CalendarState>(CalendarController.new);

class CalendarController extends Notifier<CalendarState> {
  @override
  CalendarState build() =>
      CalendarState(view: CalendarView.day, focusedDate: _today());

  DateTime _today() => CalendarNavigation.dateOnly(ref.read(wallNowProvider)());

  void setView(CalendarView view) => state = state.copyWith(view: view);

  void goToToday() => state = state.copyWith(focusedDate: _today());

  /// [compact]: the week view pages by three days on phones.
  void next({bool compact = false}) => _step(1, compact);

  void previous({bool compact = false}) => _step(-1, compact);

  void select(DateTime date) =>
      state = state.copyWith(focusedDate: CalendarNavigation.dateOnly(date));

  /// Selects [date] and shows it in [view].
  void open(DateTime date, CalendarView view) => state = CalendarState(
    view: view,
    focusedDate: CalendarNavigation.dateOnly(date),
  );

  void _step(int direction, bool compact) => state = state.copyWith(
    focusedDate: CalendarNavigation.step(
      state.focusedDate,
      state.view,
      direction,
      compact: compact,
    ),
  );
}
