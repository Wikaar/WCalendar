import 'package:wcalendar/core/time/zone.dart';
import 'package:wcalendar/data/db/database.dart';

final _created = DateTime.utc(2026);

/// Timed event row; [start]/[end] are wall times in [zone].
EventRow timedEvent(
  String id,
  DateTime start,
  DateTime end, {
  String zone = 'UTC',
  String? rule,
  String? seriesId,
  String? instanceKey,
  DateTime? deletedAt,
}) {
  final z = ZoneConverter.named(zone);
  return EventRow(
    id: id,
    calendarId: 'cal',
    title: id,
    startAtUtc: z.toInstant(start),
    endAtUtc: z.toInstant(end),
    timezoneId: zone,
    isAllDay: false,
    recurrenceRule: rule,
    seriesEventId: seriesId,
    originalInstanceKey: instanceKey,
    status: 'CONFIRMED',
    visibility: 'DEFAULT',
    createdAt: _created,
    updatedAt: _created,
    version: 0,
    deletedAt: deletedAt,
    isDirty: true,
  );
}

EventRow allDayEvent(
  String id,
  DateTime start,
  DateTime endExclusive, {
  String? rule,
}) => EventRow(
  id: id,
  calendarId: 'cal',
  title: id,
  startDate: isoDate(start),
  endDateExclusive: isoDate(endExclusive),
  timezoneId: 'UTC',
  isAllDay: true,
  recurrenceRule: rule,
  status: 'CONFIRMED',
  visibility: 'DEFAULT',
  createdAt: _created,
  updatedAt: _created,
  version: 0,
  isDirty: true,
);

ExclusionRow exclusion(String seriesId, String key) => ExclusionRow(
  id: 'x-$key',
  seriesEventId: seriesId,
  originalInstanceKey: key,
  createdAt: _created,
  updatedAt: _created,
  version: 0,
  isDirty: true,
);
