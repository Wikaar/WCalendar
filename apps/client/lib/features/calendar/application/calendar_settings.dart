import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/preferences.dart';
import '../../../core/theme/tokens.dart';

/// Device-local calendar preferences (docs/UX_SPEC.md S12).
final class CalendarSettings {
  const CalendarSettings({
    this.weekStart = DateTime.monday,
    this.use24h = true,
    this.gridMinutes = WTokens.minorGridMinutes,
    this.snapMinutes = WTokens.snapMinutes,
    this.dayStartHour = WTokens.defaultStartHour,
    this.dayEndHour = WTokens.defaultEndHour,
    this.defaultReminderMinutes,
  });

  /// [DateTime.monday] or [DateTime.sunday].
  final int weekStart;
  final bool use24h;

  /// Visible grid lines: 15, 30 or 60.
  final int gridMinutes;

  /// Drag/resize/slot snapping: 5, 15, 30 or 60.
  final int snapMinutes;

  /// Visible hours of the day/week timeline (the rest is reachable by
  /// scrolling); also the initial scroll position.
  final int dayStartHour;
  final int dayEndHour;

  /// Reminder added to new events; null for none.
  final int? defaultReminderMinutes;

  static const gridOptions = [15, 30, 60];
  static const snapOptions = [5, 15, 30, 60];

  CalendarSettings copyWith({
    int? weekStart,
    bool? use24h,
    int? gridMinutes,
    int? snapMinutes,
    int? dayStartHour,
    int? dayEndHour,
    int? Function()? defaultReminderMinutes,
  }) => CalendarSettings(
    weekStart: weekStart ?? this.weekStart,
    use24h: use24h ?? this.use24h,
    gridMinutes: gridMinutes ?? this.gridMinutes,
    snapMinutes: snapMinutes ?? this.snapMinutes,
    dayStartHour: dayStartHour ?? this.dayStartHour,
    dayEndHour: dayEndHour ?? this.dayEndHour,
    defaultReminderMinutes: defaultReminderMinutes != null
        ? defaultReminderMinutes()
        : this.defaultReminderMinutes,
  );
}

final calendarSettingsProvider =
    NotifierProvider<CalendarSettingsController, CalendarSettings>(
      CalendarSettingsController.new,
    );

class CalendarSettingsController extends Notifier<CalendarSettings> {
  static const _prefix = 'calendar.';

  @override
  CalendarSettings build() {
    final p = ref.watch(sharedPreferencesProvider);
    const d = CalendarSettings();
    int pick(String key, int fallback, List<int> allowed) {
      final v = p.getInt('$_prefix$key');
      return v != null && allowed.contains(v) ? v : fallback;
    }

    final hours = List.generate(25, (i) => i);
    var start = pick('dayStartHour', d.dayStartHour, hours);
    var end = pick('dayEndHour', d.dayEndHour, hours);
    if (end <= start) (start, end) = (d.dayStartHour, d.dayEndHour);
    final reminder = p.getInt('${_prefix}defaultReminder');
    return CalendarSettings(
      weekStart: pick('weekStart', d.weekStart, const [
        DateTime.monday,
        DateTime.sunday,
      ]),
      use24h: p.getBool('${_prefix}use24h') ?? d.use24h,
      gridMinutes: pick(
        'gridMinutes',
        d.gridMinutes,
        CalendarSettings.gridOptions,
      ),
      snapMinutes: pick(
        'snapMinutes',
        d.snapMinutes,
        CalendarSettings.snapOptions,
      ),
      dayStartHour: start,
      dayEndHour: end,
      defaultReminderMinutes: reminder == null || reminder < 0
          ? null
          : reminder,
    );
  }

  void update(CalendarSettings next) {
    final p = ref.read(sharedPreferencesProvider);
    p
      ..setInt('${_prefix}weekStart', next.weekStart)
      ..setBool('${_prefix}use24h', next.use24h)
      ..setInt('${_prefix}gridMinutes', next.gridMinutes)
      ..setInt('${_prefix}snapMinutes', next.snapMinutes)
      ..setInt('${_prefix}dayStartHour', next.dayStartHour)
      ..setInt('${_prefix}dayEndHour', next.dayEndHour)
      ..setInt('${_prefix}defaultReminder', next.defaultReminderMinutes ?? -1);
    state = next;
  }
}
