import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/routing/app_router.dart';
import '../../core/time/zone.dart';
import '../../data/providers.dart';
import '../calendar/application/calendar_controller.dart';
import '../calendar/application/calendar_settings.dart';
import '../calendar/domain/calendar_navigation.dart';
import '../events/domain/occurrence.dart';

/// Days of events shown by the agenda widget.
const widgetAgendaDays = 14;
const _maxAgendaItems = 60;

String _hex(int argb) =>
    '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

String _hm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// What the Android home screen widgets show (docs/DECISIONS.md D15). The
/// app renders everything into plain rows so the widgets only lay them out.
Map<String, Object?> buildWidgetData({
  required DateTime today,
  required List<EventOccurrence> occurrences,
  required int weekStart,
  required String allDayLabel,
}) {
  final day = CalendarNavigation.dateOnly(today);
  final agendaEnd = CalendarNavigation.addDays(day, widgetAgendaDays);
  final sorted = [...occurrences]
    ..sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      if (byStart != 0) return byStart;
      if (a.isAllDay != b.isAllDay) return a.isAllDay ? -1 : 1;
      return a.event.title.compareTo(b.event.title);
    });

  // Agenda: a header per day with events, then its events.
  final agenda = <Map<String, Object?>>[];
  var events = 0;
  for (
    var d = day;
    d.isBefore(agendaEnd);
    d = CalendarNavigation.addDays(d, 1)
  ) {
    final next = CalendarNavigation.addDays(d, 1);
    final ofDay = sorted.where(
      (o) => o.start.isBefore(next) && o.end.isAfter(d),
    );
    if (ofDay.isEmpty) continue;
    agenda.add({
      'type': 'day',
      'date': isoDate(d),
      'text': toBeginningOfSentenceCase(
        DateFormat('EEEE, d MMMM', 'ru').format(d),
      ),
    });
    for (final o in ofDay) {
      if (events++ >= _maxAgendaItems) break;
      final startsToday = !o.start.isBefore(d);
      agenda.add({
        'type': 'event',
        'date': isoDate(d),
        'time': o.isAllDay
            ? allDayLabel
            : startsToday
            ? _hm(o.start)
            : '…${_hm(o.end)}',
        'title': o.event.title.isEmpty ? '—' : o.event.title,
        'color': _hex(o.look.color.toARGB32()),
      });
    }
    if (events >= _maxAgendaItems) break;
  }

  // Month: 6 weeks around the current month.
  final first = DateTime(day.year, day.month);
  final offset = (first.weekday - weekStart + 7) % 7;
  final gridStart = CalendarNavigation.addDays(first, -offset);
  final cells = <Map<String, Object?>>[];
  for (var i = 0; i < 42; i++) {
    final d = CalendarNavigation.addDays(gridStart, i);
    final next = CalendarNavigation.addDays(d, 1);
    final count = occurrences
        .where((o) => o.start.isBefore(next) && o.end.isAfter(d))
        .length;
    cells.add({
      'date': isoDate(d),
      'day': d.day,
      'inMonth': d.month == day.month,
      'count': count,
    });
  }
  final weekdays = [
    for (var i = 0; i < 7; i++)
      DateFormat.E('ru').format(CalendarNavigation.addDays(gridStart, i)),
  ];

  return {
    'today': isoDate(day),
    'agenda': agenda,
    'monthTitle': toBeginningOfSentenceCase(
      DateFormat('LLLL y', 'ru').format(first),
    ),
    'weekdays': weekdays,
    'cells': cells,
  };
}

/// Talks to the Android widgets (`MainActivity.kt`, channel `wcalendar/widgets`).
final class HomeWidgetBridge {
  HomeWidgetBridge([MethodChannel? channel])
    : _channel = channel ?? const MethodChannel('wcalendar/widgets');

  final MethodChannel _channel;

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> update(Map<String, Object?> data) =>
      _channel.invokeMethod<void>('update', {'json': jsonEncode(data)});

  /// The date a widget was tapped on, if the app was opened from one.
  Future<DateTime?> launchDate() async =>
      _parse(await _channel.invokeMethod<String>('launchDate'));

  /// Calls [onDate] when a widget is tapped while the app is running.
  void listen(void Function(DateTime date) onDate) =>
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'openDate') {
          final date = _parse(call.arguments as String?);
          if (date != null) onDate(date);
        }
      });

  static DateTime? _parse(String? iso) {
    final d = iso == null ? null : DateTime.tryParse(iso);
    return d == null ? null : DateTime(d.year, d.month, d.day);
  }
}

final homeWidgetBridgeProvider = Provider<HomeWidgetBridge?>(
  (ref) => HomeWidgetBridge.supported ? HomeWidgetBridge() : null,
);

/// Keeps the home screen widgets up to date while the app runs and opens
/// the day a widget was tapped on. Watched by the app root.
final homeWidgetSyncProvider = Provider<void>((ref) {
  final bridge = ref.watch(homeWidgetBridgeProvider);
  if (bridge == null) return;

  void open(DateTime date) {
    ref.read(calendarControllerProvider.notifier).open(date, CalendarView.day);
    ref.read(appRouterProvider).go(AppRoutes.calendar);
  }

  bridge.listen(open);
  unawaited(
    bridge.launchDate().then((d) {
      if (d != null) open(d);
    }, onError: (_) {}),
  );

  final today = CalendarNavigation.dateOnly(ref.read(wallNowProvider)());
  final from = CalendarNavigation.addDays(
    DateTime(today.year, today.month),
    -7,
  );
  final to = CalendarNavigation.addDays(
    DateTime(today.year, today.month + 1),
    14,
  );
  final weekStart = ref.watch(calendarSettingsProvider).weekStart;
  Timer? debounce;
  ref.onDispose(() => debounce?.cancel());
  ref.listen(occurrencesProvider((from, to)), (_, next) {
    final list = next.value;
    if (list == null) return;
    debounce?.cancel();
    debounce = Timer(const Duration(seconds: 1), () {
      unawaited(
        bridge
            .update(
              buildWidgetData(
                today: ref.read(wallNowProvider)(),
                occurrences: list,
                weekStart: weekStart,
                allDayLabel: 'Весь день',
              ),
            )
            .catchError((Object _) {}),
      );
    });
  }, fireImmediately: true);

  // Refresh after midnight so "today" moves on.
  final now = ref.read(wallNowProvider)();
  final midnight = CalendarNavigation.addDays(
    CalendarNavigation.dateOnly(now),
    1,
  );
  final timer = Timer(
    midnight.difference(now) + const Duration(minutes: 1),
    ref.invalidateSelf,
  );
  ref.onDispose(timer.cancel);
});
