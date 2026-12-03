import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../domain/calendar_navigation.dart';

/// What the calendar is showing: which view and around which date.
final class CalendarState {
  const CalendarState({required this.view, required this.focusedDate});

  final CalendarView view;

  /// Local date (time part zero).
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

  DateTime _today() => CalendarNavigation.dateOnly(ref.read(clockProvider)());

  void setView(CalendarView view) => state = state.copyWith(view: view);

  void goToToday() => state = state.copyWith(focusedDate: _today());

  void next() => _step(1);

  void previous() => _step(-1);

  void select(DateTime date) =>
      state = state.copyWith(focusedDate: CalendarNavigation.dateOnly(date));

  void _step(int direction) => state = state.copyWith(
    focusedDate: CalendarNavigation.step(
      state.focusedDate,
      state.view,
      direction,
    ),
  );
}
