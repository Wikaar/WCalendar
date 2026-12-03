import '../../../core/time/zone.dart';
import '../../../data/db/database.dart';
import '../../events/domain/occurrence.dart';

/// A reminder that fires at [fireAtUtc] for one occurrence.
final class ScheduledReminder {
  const ScheduledReminder({
    required this.occurrence,
    required this.minutesBefore,
    required this.fireAtUtc,
  });

  final EventOccurrence occurrence;
  final int minutesBefore;
  final DateTime fireAtUtc;

  /// Stable notification id (31-bit FNV-1a of event, instance and offset),
  /// so rescheduling replaces instead of duplicating.
  int get notificationId {
    final key =
        '${occurrence.event.id}|${occurrence.instanceKey ?? ''}|$minutesBefore';
    var hash = 0x811c9dc5;
    for (final unit in key.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash & 0x7FFFFFFF;
  }
}

/// All-day events remind relative to 09:00 of their first day.
const allDayReminderHour = 9;

/// Reminders of [occurrences] firing in `(fromUtc, toUtc]`, sorted by time.
/// Reminders belong to the row shown (override rows have their own).
List<ScheduledReminder> remindersBetween({
  required List<EventOccurrence> occurrences,
  required Map<String, List<ReminderRow>> remindersByEvent,
  required ZoneConverter display,
  required DateTime fromUtc,
  required DateTime toUtc,
}) {
  final result = <ScheduledReminder>[];
  for (final o in occurrences) {
    if (o.event.status == 'CANCELLED') continue;
    final rows = remindersByEvent[o.event.id];
    if (rows == null) continue;
    final startUtc = o.isAllDay
        ? display.toInstant(
            o.start.add(const Duration(hours: allDayReminderHour)),
          )
        : display.toInstant(o.start);
    for (final r in rows) {
      if (!r.isEnabled) continue;
      final fire = startUtc.subtract(Duration(minutes: r.minutesBefore));
      if (fire.isAfter(fromUtc) && !fire.isAfter(toUtc)) {
        result.add(
          ScheduledReminder(
            occurrence: o,
            minutesBefore: r.minutesBefore,
            fireAtUtc: fire,
          ),
        );
      }
    }
  }
  result.sort((a, b) => a.fireAtUtc.compareTo(b.fireAtUtc));
  return result;
}
