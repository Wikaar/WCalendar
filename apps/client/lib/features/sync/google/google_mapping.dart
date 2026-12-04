import 'package:uuid/uuid.dart';

import '../../../core/time/zone.dart';
import '../../../data/db/database.dart';
import '../../events/domain/occurrence.dart';
import '../../events/domain/recurrence.dart';

typedef GJson = Map<String, Object?>;

/// Google Calendar's event colors (`colorId` → hex), the palette of the
/// `colors` endpoint.
const googleEventColors = {
  '1': '#A4BDFC',
  '2': '#7AE7BF',
  '3': '#DBADFF',
  '4': '#FF887C',
  '5': '#FBD75B',
  '6': '#FFB878',
  '7': '#46D6DB',
  '8': '#E1E1E1',
  '9': '#5484ED',
  '10': '#51B749',
  '11': '#DC2127',
};

/// Keys in `extendedProperties.private` for what Google has no field for.
abstract final class WcProps {
  static const categoryId = 'wcCategoryId';
  static const categoryName = 'wcCategoryName';
  static const categoryColor = 'wcCategoryColor';
  static const color = 'wcColor';
  static const url = 'wcUrl';
  static const status = 'wcStatus';

  /// The `colorId` WCalendar set; a different one was chosen in Google.
  static const colorId = 'wcColorId';
}

/// The Google color closest to [hex] (RGB distance); null for no color.
String? nearestGoogleColorId(String? hex) {
  final rgb = _rgb(hex);
  if (rgb == null) return null;
  String? best;
  var bestDistance = 1 << 30;
  for (final MapEntry(key: id, value: value) in googleEventColors.entries) {
    final c = _rgb(value)!;
    final d =
        (c.$1 - rgb.$1) * (c.$1 - rgb.$1) +
        (c.$2 - rgb.$2) * (c.$2 - rgb.$2) +
        (c.$3 - rgb.$3) * (c.$3 - rgb.$3);
    if (d < bestDistance) {
      bestDistance = d;
      best = id;
    }
  }
  return best;
}

(int, int, int)? _rgb(String? hex) {
  final m = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(hex?.trim() ?? '');
  if (m == null) return null;
  final v = int.parse(m.group(1)!, radix: 16);
  return ((v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF);
}

/// `#RRGGBB` in upper case, or null.
String? normalizeHex(String? hex) {
  final m = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(hex?.trim() ?? '');
  return m == null ? null : '#${m.group(1)!.toUpperCase()}';
}

// ---------------------------------------------------------------- ids

const _uuid = Uuid();
final _hex32 = RegExp(r'^[0-9a-f]{32}$');

/// The Google id of a new event: the local UUID without dashes. Its
/// characters (0-9, a-f) are valid base32hex, as Google requires.
String googleIdForLocal(String localId) =>
    localId.replaceAll('-', '').toLowerCase();

/// The local id of a Google event or calendar. An event WCalendar created
/// carries its local id ([googleIdForLocal]), so another device gets the
/// same id back. Other ids map to a UUID v5 of [scope] (the calendar) and
/// the Google id; [derived] forces that (an id already used elsewhere).
String localIdForGoogle(
  String scope,
  String googleId, {
  bool derived = false,
}) {
  if (!derived && _hex32.hasMatch(googleId)) {
    return '${googleId.substring(0, 8)}-${googleId.substring(8, 12)}-'
        '${googleId.substring(12, 16)}-${googleId.substring(16, 20)}-'
        '${googleId.substring(20)}';
  }
  return _uuid.v5(Namespace.url.value, 'wcalendar:google:$scope:$googleId');
}

/// Id of a local exclusion: the same on every device.
String exclusionIdFor(String seriesEventId, String instanceKey) => _uuid.v5(
  Namespace.url.value,
  'wcalendar:google:exclusion:$seriesEventId:$instanceKey',
);

/// The suffix Google gives instance ids: `20261207T080000Z` (timed, UTC
/// start) or `20261207` (all-day).
String googleInstanceSuffix(String instanceKey) {
  if (!instanceKey.contains('T')) return instanceKey.replaceAll('-', '');
  final u = DateTime.parse(instanceKey).toUtc();
  return '${_date8(u)}T${_two(u.hour)}${_two(u.minute)}${_two(u.second)}Z';
}

/// Id of one instance of a series in Google (for PATCH and DELETE).
String googleInstanceId(String masterGoogleId, String instanceKey) =>
    '${masterGoogleId}_${googleInstanceSuffix(instanceKey)}';

/// The instance key ([instanceKeyFor]) of Google's `originalStartTime`.
String? instanceKeyFromGoogle(Object? originalStartTime) {
  if (originalStartTime is! Map) return null;
  final date = originalStartTime['date'] as String?;
  if (date != null) return date;
  final dateTime = originalStartTime['dateTime'] as String?;
  if (dateTime == null) return null;
  return instanceKeyFor(instantUtc: DateTime.parse(dateTime).toUtc());
}

// ---------------------------------------------------------------- to Google

/// The Google event for a local row (insert body or PATCH body: every field
/// WCalendar knows is set, cleared ones as null, so Google's own fields —
/// attendees, conferencing, attachments — stay untouched).
///
/// [includeRecurrence]: masters send `recurrence` (RRULE and EXDATE from
/// [exclusionKeys]); overrides and series Google defines with rules beyond
/// WCalendar's subset never do.
GJson eventToGoogle({
  required EventRow event,
  required Iterable<ReminderRow> reminders,
  Iterable<String> exclusionKeys = const [],
  bool includeRecurrence = true,
}) {
  final color = event.colorOverrideHex ?? event.categoryColorHex;
  final colorId = nearestGoogleColorId(color);
  final popups =
      ([
          for (final r in reminders)
            if (r.isEnabled) r.minutesBefore,
        ]..sort())
          .toSet()
          .take(5);
  final isOverride = event.seriesEventId != null;
  return {
    'summary': event.title,
    'description': event.description,
    'location': event.location,
    'start': _time(event, start: true),
    'end': _time(event, start: false),
    if (includeRecurrence && !isOverride)
      'recurrence': event.recurrenceRule == null
          ? null
          : [
              'RRULE:${event.recurrenceRule}',
              for (final key in exclusionKeys) _exdate(event, key),
            ],
    'reminders': {
      'useDefault': false,
      'overrides': [
        for (final m in popups) {'method': 'popup', 'minutes': m},
      ],
    },
    'status': event.status == 'TENTATIVE' ? 'tentative' : 'confirmed',
    'visibility': event.visibility == 'PRIVATE' ? 'private' : 'default',
    'colorId': colorId,
    'extendedProperties': {
      'private': {
        WcProps.categoryId: event.categoryId,
        WcProps.categoryName: event.categoryName,
        WcProps.categoryColor: event.categoryColorHex,
        WcProps.color: event.colorOverrideHex,
        WcProps.url: event.url,
        WcProps.status: event.status == 'CANCELLED' ? 'CANCELLED' : null,
        WcProps.colorId: colorId,
      },
    },
  };
}

GJson _time(EventRow e, {required bool start}) {
  if (e.isAllDay) {
    return {
      'date': start ? e.startDate : e.endDateExclusive,
      'dateTime': null,
      'timeZone': null,
    };
  }
  final instant = (start ? e.startAtUtc : e.endAtUtc)!.toUtc();
  return {
    'date': null,
    'dateTime': instant.toIso8601String().replaceFirst('.000Z', 'Z'),
    'timeZone': e.timezoneId,
  };
}

String _exdate(EventRow series, String key) {
  if (series.isAllDay) {
    return 'EXDATE;VALUE=DATE:${key.replaceAll('-', '')}';
  }
  final wall = ZoneConverter.named(
    series.timezoneId,
  ).toWall(DateTime.parse(key));
  return 'EXDATE;TZID=${series.timezoneId}:${_date8(wall)}'
      'T${_two(wall.hour)}${_two(wall.minute)}${_two(wall.second)}';
}

/// [json] without null values (an insert body; PATCH keeps the nulls).
GJson withoutNulls(GJson json) => {
  for (final MapEntry(:key, :value) in json.entries)
    if (value != null) key: value is GJson ? withoutNulls(value) : value,
};

// ---------------------------------------------------------------- from Google

/// What WCalendar keeps of one Google event.
final class GoogleEventFields {
  const GoogleEventFields({
    required this.googleId,
    required this.cancelled,
    this.etag,
    this.recurringEventId,
    this.originalInstanceKey,
    this.title = '',
    this.description,
    this.location,
    this.url,
    this.startAtUtc,
    this.endAtUtc,
    this.startDate,
    this.endDateExclusive,
    this.timezoneId = 'UTC',
    this.isAllDay = false,
    this.categoryId,
    this.categoryName,
    this.categoryColorHex,
    this.colorOverrideHex,
    this.recurrenceRule,
    this.unsupportedRecurrence = false,
    this.exclusionKeys = const [],
    this.status = 'CONFIRMED',
    this.visibility = 'DEFAULT',
    this.reminderMinutes = const [],
    this.createdAt,
    this.updatedAt,
  });

  final String googleId;
  final String? etag;

  /// Deleted in Google (or, for an instance, the instance was removed).
  final bool cancelled;

  /// Set for a changed or cancelled instance of a series.
  final String? recurringEventId;
  final String? originalInstanceKey;

  final String title;
  final String? description;
  final String? location;
  final String? url;
  final DateTime? startAtUtc;
  final DateTime? endAtUtc;
  final String? startDate;
  final String? endDateExclusive;
  final String timezoneId;
  final bool isAllDay;
  final String? categoryId;
  final String? categoryName;
  final String? categoryColorHex;
  final String? colorOverrideHex;
  final String? recurrenceRule;

  /// The series uses rules WCalendar cannot expand: it is shown as one
  /// event and its recurrence is never written back.
  final bool unsupportedRecurrence;

  /// Instance keys from EXDATE.
  final List<String> exclusionKeys;
  final String status;
  final String visibility;
  final List<int> reminderMinutes;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isInstance => recurringEventId != null;

  /// The local row (clean, version 1: it matches Google).
  EventRow toRow({
    required String id,
    required String calendarId,
    String? seriesEventId,
    required DateTime now,
  }) => EventRow(
    id: id,
    calendarId: calendarId,
    title: title,
    description: description,
    location: location,
    url: url,
    startAtUtc: startAtUtc,
    endAtUtc: endAtUtc,
    startDate: startDate,
    endDateExclusive: endDateExclusive,
    timezoneId: timezoneId,
    isAllDay: isAllDay,
    categoryId: categoryId,
    categoryName: categoryName,
    categoryColorHex: categoryColorHex,
    colorOverrideHex: colorOverrideHex,
    recurrenceRule: seriesEventId == null ? recurrenceRule : null,
    seriesEventId: seriesEventId,
    originalInstanceKey: seriesEventId == null ? null : originalInstanceKey,
    status: status,
    visibility: visibility,
    createdAt: createdAt ?? now,
    updatedAt: updatedAt ?? now,
    version: 1,
    deletedAt: null,
    isDirty: false,
  );
}

/// Reads a Google event. [calendarZone] is used when the event has no
/// `timeZone`; [defaultReminders] when it uses the calendar's reminders.
GoogleEventFields eventFromGoogle(
  GJson g, {
  required String calendarZone,
  List<int> defaultReminders = const [],
}) {
  final id = g['id']! as String;
  final etag = g['etag'] as String?;
  final recurringEventId = g['recurringEventId'] as String?;
  final originalKey = instanceKeyFromGoogle(g['originalStartTime']);
  if (g['status'] == 'cancelled') {
    return GoogleEventFields(
      googleId: id,
      etag: etag,
      cancelled: true,
      recurringEventId: recurringEventId,
      originalInstanceKey: originalKey,
    );
  }
  final start = g['start'] as Map? ?? const {};
  final end = g['end'] as Map? ?? const {};
  final isAllDay = start['date'] != null;
  final zone = _validZone(start['timeZone'] as String?) ?? calendarZone;
  final private =
      ((g['extendedProperties'] as Map?)?['private'] as Map?) ?? const {};
  String? prop(String key) {
    final v = private[key];
    return v is String && v.isNotEmpty ? v : null;
  }

  // Colors: WCalendar's own choice, unless someone picked another color in
  // Google (its colorId differs from the one WCalendar set).
  var colorOverride = normalizeHex(prop(WcProps.color));
  final colorId = g['colorId'] as String?;
  if (colorId != prop(WcProps.colorId)) {
    colorOverride = colorId == null ? null : googleEventColors[colorId];
  }

  String? rule;
  var unsupported = false;
  final exclusions = <String>[];
  final recurrence = (g['recurrence'] as List?)?.cast<String>() ?? const [];
  if (recurrence.isNotEmpty && recurringEventId == null) {
    final rrules = <String>[];
    for (final line in recurrence) {
      final upper = line.toUpperCase();
      if (upper.startsWith('RRULE:')) {
        rrules.add(line.substring(6));
      } else if (upper.startsWith('EXDATE')) {
        exclusions.addAll(_exdateKeys(line, zone: zone, allDay: isAllDay));
      } else {
        unsupported = true; // RDATE, EXRULE
      }
    }
    final parsed = rrules.length == 1
        ? RecurrenceRule.tryParse(rrules.single)
        : null;
    if (parsed == null) unsupported = true;
    if (!unsupported) rule = parsed.toString();
  }

  final reminders = g['reminders'] as Map?;
  final minutes = reminders == null || reminders['useDefault'] == true
      ? defaultReminders
      : [
          for (final o in (reminders['overrides'] as List?) ?? const [])
            if (o is Map && o['method'] == 'popup')
              (o['minutes'] as num).toInt(),
        ];

  final visibility = g['visibility'];
  return GoogleEventFields(
    googleId: id,
    etag: etag,
    cancelled: false,
    recurringEventId: recurringEventId,
    originalInstanceKey: originalKey,
    title: g['summary'] as String? ?? '',
    description: _nonEmpty(g['description']),
    location: _nonEmpty(g['location']),
    url: prop(WcProps.url),
    startAtUtc: isAllDay ? null : _instant(start['dateTime']),
    endAtUtc: isAllDay ? null : _instant(end['dateTime']),
    startDate: isAllDay ? start['date'] as String : null,
    endDateExclusive: isAllDay
        ? end['date'] as String? ?? _nextDay(start['date'] as String)
        : null,
    timezoneId: zone,
    isAllDay: isAllDay,
    categoryId: prop(WcProps.categoryId),
    categoryName: prop(WcProps.categoryName),
    categoryColorHex: normalizeHex(prop(WcProps.categoryColor)),
    colorOverrideHex: colorOverride,
    recurrenceRule: rule,
    unsupportedRecurrence: unsupported,
    exclusionKeys: exclusions,
    status: prop(WcProps.status) == 'CANCELLED'
        ? 'CANCELLED'
        : g['status'] == 'tentative'
        ? 'TENTATIVE'
        : 'CONFIRMED',
    visibility: visibility == 'private' || visibility == 'confidential'
        ? 'PRIVATE'
        : 'DEFAULT',
    reminderMinutes: ([...minutes]..sort()).take(5).toList(),
    createdAt: _instant(g['created']),
    updatedAt: _instant(g['updated']),
  );
}

/// Instance keys of one `EXDATE` line, e.g.
/// `EXDATE;TZID=Europe/Berlin:20261221T090000,20261228T090000`,
/// `EXDATE:20261221T080000Z` or `EXDATE;VALUE=DATE:20261221`.
List<String> _exdateKeys(
  String line, {
  required String zone,
  required bool allDay,
}) {
  final colon = line.indexOf(':');
  if (colon < 0) return const [];
  var lineZone = zone;
  for (final param in line.substring(0, colon).split(';').skip(1)) {
    final eq = param.indexOf('=');
    if (eq > 0 && param.substring(0, eq).toUpperCase() == 'TZID') {
      lineZone = _validZone(param.substring(eq + 1)) ?? zone;
    }
  }
  final keys = <String>[];
  for (final value in line.substring(colon + 1).split(',')) {
    final m = RegExp(
      r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})(Z)?)?$',
    ).firstMatch(value.trim());
    if (m == null) continue;
    int g(int i) => int.parse(m.group(i)!);
    final date = DateTime.utc(g(1), g(2), g(3));
    if (allDay) {
      keys.add(instanceKeyFor(date: date));
      continue;
    }
    if (m.group(4) == null) continue; // a date in a timed series
    final wall = DateTime.utc(g(1), g(2), g(3), g(4), g(5), g(6));
    final instant = m.group(7) != null
        ? wall
        : ZoneConverter.named(lineZone).toInstant(wall);
    keys.add(instanceKeyFor(instantUtc: instant));
  }
  return keys;
}

String? _validZone(String? id) {
  if (id == null || id.isEmpty) return null;
  return locationOf(id).name == id ? id : null;
}

DateTime? _instant(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toUtc() : null;

String? _nonEmpty(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

String _nextDay(String date) =>
    isoDate(parseIsoDate(date).add(const Duration(days: 1)));

String _two(int n) => n.toString().padLeft(2, '0');

String _date8(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}${_two(d.month)}${_two(d.day)}';
