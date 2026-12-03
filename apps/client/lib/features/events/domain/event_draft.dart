import '../../calendar/domain/calendar_navigation.dart';
import 'recurrence.dart';

/// Event status values stored in `events.status`.
enum EventStatus {
  confirmed('CONFIRMED'),
  tentative('TENTATIVE'),
  cancelled('CANCELLED');

  const EventStatus(this.code);
  final String code;

  static EventStatus of(String code) =>
      values.firstWhere((s) => s.code == code, orElse: () => confirmed);
}

/// Which instances an edit or delete of a recurring event applies to.
enum EditScope { thisEvent, thisAndFollowing, all }

/// Form state of the event editor. Times are naive wall values in the
/// display zone; for all-day events [start]/[end] are dates with [end]
/// exclusive.
final class EventDraft {
  EventDraft({
    required this.title,
    required this.isAllDay,
    required this.start,
    required this.end,
    required this.calendarId,
    this.categoryId,
    this.colorOverrideHex,
    this.rule,
    List<int>? reminderMinutes,
    this.status = EventStatus.confirmed,
    this.location,
    this.description,
    this.url,
  }) : reminderMinutes = reminderMinutes ?? [];

  String title;
  bool isAllDay;
  DateTime start;
  DateTime end;
  String calendarId;
  String? categoryId;
  String? colorOverrideHex;
  RecurrenceRule? rule;
  List<int> reminderMinutes;
  EventStatus status;
  String? location;
  String? description;
  String? url;

  EventDraft copy() => EventDraft(
    title: title,
    isAllDay: isAllDay,
    start: start,
    end: end,
    calendarId: calendarId,
    categoryId: categoryId,
    colorOverrideHex: colorOverrideHex,
    rule: rule,
    reminderMinutes: List.of(reminderMinutes),
    status: status,
    location: location,
    description: description,
    url: url,
  );

  /// Validation errors (docs/UX_SPEC.md S05).
  DraftError? validate() {
    if (title.trim().isEmpty) return DraftError.titleRequired;
    if (isAllDay ? !end.isAfter(start) : !end.isAfter(start)) {
      return DraftError.endBeforeStart;
    }
    final link = url?.trim();
    if (link != null && link.isNotEmpty) {
      final uri = Uri.tryParse(link);
      if (uri == null ||
          !(uri.isScheme('http') || uri.isScheme('https')) ||
          uri.host.isEmpty) {
        return DraftError.invalidUrl;
      }
    }
    final until = rule?.until;
    if (until != null &&
        CalendarNavigation.dateOnly(until)
            .isBefore(CalendarNavigation.dateOnly(start))) {
      return DraftError.untilBeforeStart;
    }
    return null;
  }
}

enum DraftError { titleRequired, endBeforeStart, invalidUrl, untilBeforeStart }
