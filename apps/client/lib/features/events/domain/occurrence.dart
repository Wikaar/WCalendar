import 'dart:ui';

import '../../../core/time/zone.dart';
import '../../../data/db/database.dart';
import '../../calendar/domain/calendar_navigation.dart';
import 'recurrence.dart';

/// How an event looks: resolved color and category label.
final class EventLook {
  const EventLook({required this.color, this.categoryName, this.calendarName});

  final Color color;
  final String? categoryName;
  final String? calendarName;
}

/// One visible appearance of an event: a single event, an expanded instance
/// of a series, or an override row replacing an instance.
final class EventOccurrence {
  const EventOccurrence({
    required this.event,
    required this.start,
    required this.end,
    required this.look,
    this.series,
    this.instanceKey,
  });

  /// The row whose fields are shown (override, master or single event).
  final EventRow event;

  /// Series master when this occurrence belongs to a recurring series.
  final EventRow? series;

  /// Original start of the instance (see [instanceKeyFor]).
  final String? instanceKey;

  /// Naive wall values in the display zone. For all-day events dates, with
  /// [end] exclusive.
  final DateTime start;
  final DateTime end;
  final EventLook look;

  bool get isAllDay => event.isAllDay;
  bool get isRecurring => series != null;
  bool get isOverride => event.seriesEventId != null;

  /// Stable identity for widgets and layout.
  String get id => series == null ? event.id : '${series!.id}@$instanceKey';

  Duration get duration => end.difference(start);
}

/// Instance key of a series instance starting at [instantUtc] (timed) or on
/// [date] (all-day), as stored in `original_instance_key`.
String instanceKeyFor({DateTime? instantUtc, DateTime? date}) =>
    instantUtc != null ? instantUtc.toUtc().toIso8601String() : isoDate(date!);

/// Expands [events] (live singles, series masters and overrides) into the
/// occurrences overlapping the naive date range [[from], [to]) of the display
/// zone. Series are expanded in their own zone so wall-clock times survive
/// DST changes; excluded and overridden instances are skipped.
List<EventOccurrence> expandOccurrences({
  required Iterable<EventRow> events,
  required Iterable<ExclusionRow> exclusions,
  required DateTime from,
  required DateTime to,
  required ZoneConverter display,
  required EventLook Function(EventRow event) look,
}) {
  final fromUtc = display.toInstant(from);
  final toUtc = display.toInstant(to);
  final skipped = <String>{
    for (final x in exclusions)
      if (x.deletedAt == null) '${x.seriesEventId}|${x.originalInstanceKey}',
  };
  final masters = <String, EventRow>{};
  for (final e in events) {
    if (e.deletedAt != null) continue;
    if (e.recurrenceRule != null) masters[e.id] = e;
    if (e.seriesEventId != null) {
      skipped.add('${e.seriesEventId}|${e.originalInstanceKey}');
    }
  }

  bool overlapsUtc(DateTime s, DateTime e) =>
      s.isBefore(toUtc) &&
      (e.isAfter(fromUtc) || (e == s && !s.isBefore(fromUtc)));
  bool overlapsDates(DateTime s, DateTime e) =>
      s.isBefore(to) && e.isAfter(from);

  final result = <EventOccurrence>[];
  for (final e in events) {
    if (e.deletedAt != null) continue;
    final series = e.seriesEventId == null ? null : masters[e.seriesEventId];
    if (e.seriesEventId != null && series == null) continue; // orphan
    if (e.recurrenceRule != null) {
      _expandSeries(
        e,
        from,
        to,
        fromUtc,
        toUtc,
        display,
        skipped,
        look,
        result,
      );
      continue;
    }
    if (e.isAllDay) {
      final s = parseIsoDate(e.startDate!);
      final end = parseIsoDate(e.endDateExclusive!);
      if (!overlapsDates(s, end)) continue;
      result.add(
        EventOccurrence(
          event: e,
          series: series,
          instanceKey: e.originalInstanceKey,
          start: s,
          end: end,
          look: look(e),
        ),
      );
    } else {
      final s = e.startAtUtc!.toUtc();
      final end = e.endAtUtc!.toUtc();
      if (!overlapsUtc(s, end)) continue;
      result.add(
        EventOccurrence(
          event: e,
          series: series,
          instanceKey: e.originalInstanceKey,
          start: display.toWall(s),
          end: display.toWall(end),
          look: look(e),
        ),
      );
    }
  }
  result.sort(compareOccurrences);
  return result;
}

void _expandSeries(
  EventRow master,
  DateTime from,
  DateTime to,
  DateTime fromUtc,
  DateTime toUtc,
  ZoneConverter display,
  Set<String> skipped,
  EventLook Function(EventRow) look,
  List<EventOccurrence> out,
) {
  final rule = RecurrenceRule.tryParse(master.recurrenceRule);
  if (rule == null) return;
  final eventLook = look(master);

  if (master.isAllDay) {
    final start = parseIsoDate(master.startDate!);
    final days = parseIsoDate(master.endDateExclusive!)
        .difference(start)
        .inDays;
    for (final date in rule.wallStarts(start)) {
      if (!date.isBefore(to)) break;
      if (rule.until != null && date.isAfter(rule.until!)) break;
      final end = CalendarNavigation.addDays(date, days);
      if (!end.isAfter(from)) continue;
      final key = instanceKeyFor(date: date);
      if (skipped.contains('${master.id}|$key')) continue;
      out.add(
        EventOccurrence(
          event: master,
          series: master,
          instanceKey: key,
          start: date,
          end: end,
          look: eventLook,
        ),
      );
    }
    return;
  }

  final zone = ZoneConverter.named(master.timezoneId);
  final startUtc = master.startAtUtc!.toUtc();
  final duration = master.endAtUtc!.toUtc().difference(startUtc);
  for (final wall in rule.wallStarts(zone.toWall(startUtc))) {
    final instant = zone.toInstant(wall);
    if (!instant.isBefore(toUtc)) break;
    if (rule.until != null && instant.isAfter(rule.until!)) break;
    final end = instant.add(duration);
    final overlaps =
        end.isAfter(fromUtc) ||
        (duration == Duration.zero && !instant.isBefore(fromUtc));
    if (!overlaps) continue;
    final key = instanceKeyFor(instantUtc: instant);
    if (skipped.contains('${master.id}|$key')) continue;
    out.add(
      EventOccurrence(
        event: master,
        series: master,
        instanceKey: key,
        start: display.toWall(instant),
        end: display.toWall(end),
        look: eventLook,
      ),
    );
  }
}

/// All-day first, then by start, longer first, then by id (stable).
int compareOccurrences(EventOccurrence a, EventOccurrence b) {
  if (a.isAllDay != b.isAllDay) return a.isAllDay ? -1 : 1;
  final byStart = a.start.compareTo(b.start);
  if (byStart != 0) return byStart;
  final byEnd = b.end.compareTo(a.end);
  if (byEnd != 0) return byEnd;
  return a.id.compareTo(b.id);
}

/// Instance starts of [master] before the instance [instanceKey], used to
/// split COUNT rules ("this and following").
int instancesBefore(EventRow master, String instanceKey) {
  final rule = RecurrenceRule.tryParse(master.recurrenceRule);
  if (rule == null) return 0;
  var n = 0;
  if (master.isAllDay) {
    final split = parseIsoDate(instanceKey);
    for (final date in rule.wallStarts(parseIsoDate(master.startDate!))) {
      if (!date.isBefore(split)) break;
      n++;
    }
    return n;
  }
  final zone = ZoneConverter.named(master.timezoneId);
  final split = DateTime.parse(instanceKey).toUtc();
  for (final wall in rule.wallStarts(zone.toWall(master.startAtUtc!.toUtc()))) {
    if (!zone.toInstant(wall).isBefore(split)) break;
    n++;
  }
  return n;
}
