import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/preferences.dart';
import '../../../core/time/clock.dart';
import '../../../core/time/zone.dart';
import '../../../data/db/database.dart';
import '../../../data/db/journal.dart';
import '../../../data/providers.dart';
import '../../calendar/application/calendar_settings.dart';
import '../../calendar/domain/calendar_navigation.dart';
import '../../calendar/presentation/calendar_format.dart';
import '../domain/scheduled_reminder.dart';
import '../platform/notification_service.dart';

/// How far ahead reminders are scheduled with the OS. The schedule is
/// rebuilt on every change and on each app start.
const reminderHorizonDays = 30;

/// At most this many notifications are handed to the OS at once.
const maxScheduledReminders = 100;

final notificationServiceProvider = Provider<NotificationService>(
  (ref) => LocalNotificationService(channelName: 'Напоминания о событиях'),
);

/// Text for notifications; set from the localized UI (AppShell).
final notificationTextsProvider = Provider<NotificationTexts>(
  (ref) => const NotificationTexts(allDay: 'Весь день', locale: 'ru'),
);

final class NotificationTexts {
  const NotificationTexts({required this.allDay, required this.locale});

  final String allDay;
  final String locale;
}

/// Upcoming reminders (now … now + [reminderHorizonDays]).
final upcomingRemindersProvider = StreamProvider<List<ScheduledReminder>>((
  ref,
) {
  final db = ref.watch(databaseProvider);
  final repo = ref.watch(eventRepositoryProvider);
  final display = ref.watch(displayZoneProvider);
  final clock = ref.watch(clockProvider);
  return watchTables(
    db,
    [db.events, db.reminders, db.eventExclusions, db.calendars],
    () async {
      final nowUtc = clock().toUtc();
      final today = CalendarNavigation.dateOnly(display.toWall(nowUtc));
      // One extra day back covers all-day events whose reminders fire the
      // day before; one extra week ahead covers "1 week before".
      final occurrences = await repo.occurrencesIn(
        CalendarNavigation.addDays(today, -1),
        CalendarNavigation.addDays(today, reminderHorizonDays + 8),
      );
      final rows = await db.select(db.reminders).get();
      final byEvent = <String, List<ReminderRow>>{};
      for (final r in rows) {
        (byEvent[r.eventId] ??= []).add(r);
      }
      return remindersBetween(
        occurrences: occurrences,
        remindersByEvent: byEvent,
        display: display,
        fromUtc: nowUtc,
        toUtc: nowUtc.add(const Duration(days: reminderHorizonDays)),
      );
    },
  );
});

final class ReminderState {
  const ReminderState({
    required this.enabled,
    required this.permission,
    this.scheduled = 0,
  });

  /// Device setting "notifications on this device".
  final bool enabled;
  final NotificationPermission permission;

  /// Notifications currently handed to the OS.
  final int scheduled;

  ReminderState copyWith({
    bool? enabled,
    NotificationPermission? permission,
    int? scheduled,
  }) => ReminderState(
    enabled: enabled ?? this.enabled,
    permission: permission ?? this.permission,
    scheduled: scheduled ?? this.scheduled,
  );
}

final reminderControllerProvider =
    NotifierProvider<ReminderController, ReminderState>(ReminderController.new);

/// Keeps OS notifications in sync with the database; on the web shows due
/// reminders while the app is open.
class ReminderController extends Notifier<ReminderState> {
  static const _enabledKey = 'notifications.enabled';

  Timer? _webTicker;
  DateTime? _lastTick;
  List<ScheduledReminder> _latest = const [];

  NotificationService get _service => ref.read(notificationServiceProvider);

  @override
  ReminderState build() {
    final enabled =
        ref.watch(sharedPreferencesProvider).getBool(_enabledKey) ?? true;
    ref.listen(upcomingRemindersProvider, (_, next) {
      final value = next.value;
      if (value != null) unawaited(_sync(value));
    });
    ref.onDispose(() => _webTicker?.cancel());
    unawaited(_refreshPermission());
    if (kIsWeb && _service.isSupported) {
      _lastTick = ref.read(clockProvider)().toUtc();
      _webTicker = Timer.periodic(const Duration(seconds: 20), (_) => _tick());
    }
    return ReminderState(
      enabled: enabled,
      permission: NotificationPermission.notDetermined,
    );
  }

  Future<void> _refreshPermission() async {
    try {
      final permission = await _service.permission();
      state = state.copyWith(permission: permission);
    } on Object {
      state = state.copyWith(permission: NotificationPermission.unsupported);
    }
  }

  Future<void> setEnabled(bool enabled) async {
    await ref.read(sharedPreferencesProvider).setBool(_enabledKey, enabled);
    state = state.copyWith(enabled: enabled);
    await _sync(_latest);
    if (enabled) await requestPermissionIfNeeded();
  }

  /// Asks once a reminder actually exists (contextual permission request).
  Future<void> requestPermissionIfNeeded() async {
    if (!state.enabled || !_service.isSupported) return;
    if (state.permission == NotificationPermission.granted ||
        state.permission == NotificationPermission.denied) {
      return;
    }
    await requestPermission();
  }

  Future<void> requestPermission() async {
    try {
      final permission = await _service.requestPermission();
      state = state.copyWith(permission: permission);
      await _sync(_latest);
    } on Object {
      state = state.copyWith(permission: NotificationPermission.unsupported);
    }
  }

  Future<void> _sync(List<ScheduledReminder> reminders) async {
    _latest = reminders;
    if (!_service.canSchedule) return;
    final items = state.enabled
        ? reminders.take(maxScheduledReminders).map(_content).toList()
        : const <NotificationContent>[];
    try {
      await _service.replaceAll(items);
      state = state.copyWith(scheduled: items.length);
    } on Object catch (error) {
      debugPrint('Scheduling reminders failed: $error');
    }
  }

  void _tick() {
    final now = ref.read(clockProvider)().toUtc();
    final from = _lastTick ?? now;
    _lastTick = now;
    if (!state.enabled || state.permission != NotificationPermission.granted) {
      return;
    }
    for (final r in _latest) {
      if (r.fireAtUtc.isAfter(from) && !r.fireAtUtc.isAfter(now)) {
        unawaited(_service.showNow(_content(r)));
      }
    }
  }

  NotificationContent _content(ScheduledReminder r) {
    final texts = ref.read(notificationTextsProvider);
    final format = CalendarFormat(texts.locale);
    final o = r.occurrence;
    final when = o.isAllDay
        ? '${format.dayMonth(o.start)} · ${texts.allDay}'
        : '${format.dayMonth(o.start)} · '
              '${format.time(o.start, use24h: ref.read(calendarSettingsProvider).use24h)}';
    final location = o.event.location;
    return NotificationContent(
      reminder: r,
      title: o.event.title,
      body: location == null ? when : '$when · $location',
    );
  }
}
