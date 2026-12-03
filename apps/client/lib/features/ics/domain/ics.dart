import 'dart:convert';

import 'package:timezone/timezone.dart' as tz;

import '../../../core/time/zone.dart';
import '../../events/domain/recurrence.dart';

/// One VEVENT read from an iCalendar file (RFC 5545), already mapped onto
/// WCalendar's model: UTC instants for timed events, ISO dates (end
/// exclusive) for all-day events, a supported RRULE or none.
final class IcsEvent {
  IcsEvent({
    required this.uid,
    required this.title,
    required this.isAllDay,
    required this.timezoneId,
    this.recurrenceKey,
    this.description,
    this.location,
    this.url,
    this.startUtc,
    this.endUtc,
    this.startDate,
    this.endDateExclusive,
    this.rule,
    this.exdateKeys = const [],
    this.status = 'CONFIRMED',
    this.isPrivate = false,
    this.cancelled = false,
    this.reminderMinutes = const [],
  });

  final String uid;

  /// Instance key of the instance this VEVENT changes (RECURRENCE-ID).
  final String? recurrenceKey;
  final String title;
  final String? description;
  final String? location;
  final String? url;
  final bool isAllDay;
  final DateTime? startUtc;
  final DateTime? endUtc;
  final String? startDate;
  final String? endDateExclusive;
  final String timezoneId;
  final String? rule;
  final List<String> exdateKeys;
  final String status;
  final bool isPrivate;

  /// A cancelled instance (STATUS:CANCELLED with RECURRENCE-ID).
  final bool cancelled;
  final List<int> reminderMinutes;
}

/// A problem in one VEVENT; the other events are still imported.
final class IcsIssue {
  const IcsIssue(this.title, this.message);

  /// SUMMARY of the event (or its UID).
  final String title;
  final String message;
}

final class IcsParseResult {
  IcsParseResult({
    required this.events,
    required this.errors,
    required this.warnings,
    this.calendarName,
  });

  final List<IcsEvent> events;

  /// Events that were skipped.
  final List<IcsIssue> errors;

  /// Events imported with a simplification (e.g. an unsupported repeat).
  final List<IcsIssue> warnings;

  /// X-WR-CALNAME.
  final String? calendarName;

  int get seriesCount => events.where((e) => e.rule != null).length;
}

/// Thrown when the text is not an iCalendar file at all.
final class IcsFormatException implements Exception {
  const IcsFormatException(this.message);
  final String message;
  @override
  String toString() => 'IcsFormatException: $message';
}

final class _Prop {
  _Prop(this.name, this.params, this.value);
  final String name;
  final Map<String, String> params;
  final String value;
}

/// Reads iCalendar text. [defaultZone] is used for floating times and for
/// time zones that are not IANA ids.
IcsParseResult parseIcs(String text, {required String defaultZone}) {
  initTimeZones();
  final lines = _unfold(text);
  if (!lines.any((l) => l.toUpperCase() == 'BEGIN:VCALENDAR')) {
    throw const IcsFormatException(
      'Not an iCalendar file (no BEGIN:VCALENDAR).',
    );
  }
  final events = <IcsEvent>[];
  final errors = <IcsIssue>[];
  final warnings = <IcsIssue>[];
  String? calendarName;
  var calendarZone = defaultZone;

  final stack = <String>[];
  List<_Prop>? event;
  List<int>? alarms;
  List<_Prop>? alarm;
  for (final line in lines) {
    if (line.isEmpty) continue;
    final prop = _parseLine(line);
    if (prop == null) continue;
    if (prop.name == 'BEGIN') {
      final kind = prop.value.toUpperCase();
      stack.add(kind);
      if (kind == 'VEVENT') {
        event = [];
        alarms = [];
      } else if (kind == 'VALARM' && event != null) {
        alarm = [];
      }
      continue;
    }
    if (prop.name == 'END') {
      final kind = prop.value.toUpperCase();
      if (stack.isNotEmpty) stack.removeLast();
      if (kind == 'VALARM' && alarm != null) {
        final minutes = _alarmMinutes(alarm);
        if (minutes != null) alarms?.add(minutes);
        alarm = null;
      } else if (kind == 'VEVENT' && event != null) {
        final summary = _first(event, 'SUMMARY')?.value ?? '';
        try {
          final (parsed, warning) = _event(
            event,
            alarms ?? const [],
            calendarZone,
          );
          events.add(parsed);
          if (warning != null) warnings.add(IcsIssue(parsed.title, warning));
        } on IcsFormatException catch (e) {
          errors.add(
            IcsIssue(
              summary.isEmpty
                  ? (_first(event, 'UID')?.value ?? '?')
                  : _unescape(summary),
              e.message,
            ),
          );
        }
        event = null;
        alarms = null;
      }
      continue;
    }
    if (alarm != null) {
      alarm.add(prop);
    } else if (event != null && stack.isNotEmpty && stack.last == 'VEVENT') {
      event.add(prop);
    } else if (stack.length == 1) {
      if (prop.name == 'X-WR-CALNAME') calendarName = _unescape(prop.value);
      if (prop.name == 'X-WR-TIMEZONE' && _zone(prop.value) != null) {
        calendarZone = _zone(prop.value)!;
      }
    }
  }
  return IcsParseResult(
    events: events,
    errors: errors,
    warnings: warnings,
    calendarName: calendarName,
  );
}

(IcsEvent, String?) _event(
  List<_Prop> props,
  List<int> alarms,
  String calendarZone,
) {
  String? warning;
  final uid = _first(props, 'UID')?.value.trim();
  if (uid == null || uid.isEmpty) {
    throw const IcsFormatException('No UID.');
  }
  final start = _first(props, 'DTSTART');
  if (start == null) throw const IcsFormatException('No start (DTSTART).');
  final title = _unescape(_first(props, 'SUMMARY')?.value ?? '').trim();
  final s = _time(start, calendarZone);
  final zone = s.zone;

  String? recurrenceKey;
  if (_first(props, 'RECURRENCE-ID') case final rid?) {
    final r = _time(rid, calendarZone);
    recurrenceKey = r.date ?? r.utc!.toUtc().toIso8601String();
  }

  final statusText = _first(props, 'STATUS')?.value.toUpperCase();
  final status = switch (statusText) {
    'TENTATIVE' => 'TENTATIVE',
    'CANCELLED' => 'CANCELLED',
    _ => 'CONFIRMED',
  };
  final classText = _first(props, 'CLASS')?.value.toUpperCase();

  DateTime? startUtc;
  DateTime? endUtc;
  String? startDate;
  String? endDate;
  if (s.date != null) {
    startDate = s.date;
    final end = _first(props, 'DTEND');
    final duration = _first(props, 'DURATION');
    final startDay = DateTime.parse(startDate!);
    var endDay = startDay.add(const Duration(days: 1));
    if (end != null) {
      final e = _time(end, calendarZone);
      if (e.date != null && DateTime.parse(e.date!).isAfter(startDay)) {
        endDay = DateTime.parse(e.date!);
      }
    } else if (duration != null) {
      final d = _duration(duration.value);
      if (d != null && d.inDays > 0) {
        endDay = startDay.add(Duration(days: d.inDays));
      }
    }
    endDate = _isoDate(endDay);
  } else {
    startUtc = s.utc;
    final end = _first(props, 'DTEND');
    final duration = _first(props, 'DURATION');
    endUtc = startUtc;
    if (end != null) {
      final e = _time(end, calendarZone);
      final value =
          e.utc ??
          (e.date != null ? DateTime.parse('${e.date}T00:00:00Z') : null);
      if (value != null && !value.isBefore(startUtc!)) endUtc = value;
    } else if (duration != null) {
      final d = _duration(duration.value);
      if (d != null && !d.isNegative) endUtc = startUtc!.add(d);
    }
  }

  String? rule;
  final exdates = <String>[];
  if (recurrenceKey == null) {
    final rrules = props.where((p) => p.name == 'RRULE').toList();
    if (rrules.length > 1) {
      warning = 'Несколько правил повторения: используется только первое.';
    }
    if (rrules.isNotEmpty) {
      try {
        rule = RecurrenceRule.parse(rrules.first.value).toString();
      } on Object {
        warning = 'Повторение не поддерживается: импортировано только первое событие.';
      }
    }
    if (props.any((p) => p.name == 'RDATE')) {
      warning ??= 'Дополнительные даты (RDATE) не поддерживаются.';
    }
    if (rule != null) {
      for (final ex in props.where((p) => p.name == 'EXDATE')) {
        for (final part in ex.value.split(',')) {
          final t = _time(_Prop('EXDATE', ex.params, part.trim()), zone);
          exdates.add(
            s.date != null
                ? (t.date ?? _isoDate(t.utc!))
                : (t.utc ?? DateTime.parse('${t.date}T00:00:00Z'))
                      .toUtc()
                      .toIso8601String(),
          );
        }
      }
    }
  }

  return (
    IcsEvent(
      uid: uid,
      recurrenceKey: recurrenceKey,
      title: title.isEmpty ? '' : _clip(title, 300)!,
      description: _clip(_textOrNull(_first(props, 'DESCRIPTION')), 10000),
      location: _clip(_textOrNull(_first(props, 'LOCATION')), 500),
      url: _clip(_first(props, 'URL')?.value.trim(), 2000),
      isAllDay: s.date != null,
      startUtc: startUtc,
      endUtc: endUtc,
      startDate: startDate,
      endDateExclusive: endDate,
      timezoneId: zone,
      rule: rule,
      exdateKeys: exdates,
      status: status == 'CANCELLED' && recurrenceKey == null
          ? 'CANCELLED'
          : status == 'CANCELLED'
          ? 'CONFIRMED'
          : status,
      isPrivate: classText == 'PRIVATE' || classText == 'CONFIDENTIAL',
      cancelled: status == 'CANCELLED' && recurrenceKey != null,
      reminderMinutes: alarms.take(5).toList(),
    ),
    warning,
  );
}

final class _Time {
  _Time({required this.zone, this.utc, this.date});
  final DateTime? utc;
  final String? date;
  final String zone;
}

_Time _time(_Prop p, String fallbackZone) {
  final value = p.value.trim();
  final tzid = p.params['TZID'];
  final zone = tzid == null ? fallbackZone : (_zone(tzid) ?? fallbackZone);
  if (p.params['VALUE']?.toUpperCase() == 'DATE' ||
      RegExp(r'^\d{8}$').hasMatch(value)) {
    final m = RegExp(r'^(\d{4})(\d{2})(\d{2})$').firstMatch(value);
    if (m == null) throw IcsFormatException('Bad date "$value".');
    return _Time(zone: zone, date: '${m[1]}-${m[2]}-${m[3]}');
  }
  final m = RegExp(r'^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})(Z?)$')
      .firstMatch(value);
  if (m == null) throw IcsFormatException('Bad date-time "$value".');
  final parts = [for (var i = 1; i <= 6; i++) int.parse(m[i]!)];
  if (m[7] == 'Z') {
    return _Time(
      zone: tzid == null ? fallbackZone : zone,
      utc: DateTime.utc(
        parts[0],
        parts[1],
        parts[2],
        parts[3],
        parts[4],
        parts[5],
      ),
    );
  }
  final location = locationOf(zone);
  final local = tz.TZDateTime(
    location,
    parts[0],
    parts[1],
    parts[2],
    parts[3],
    parts[4],
    parts[5],
  );
  return _Time(
    zone: zone,
    utc: DateTime.fromMillisecondsSinceEpoch(
      local.millisecondsSinceEpoch,
      isUtc: true,
    ),
  );
}

/// An IANA id, or the IANA id of a common Windows zone name; null if unknown.
String? _zone(String id) {
  final trimmed = id.trim().replaceAll('"', '');
  final mapped = _windowsZones[trimmed] ?? trimmed;
  initTimeZones();
  try {
    tz.getLocation(mapped);
    return mapped;
  } on Object {
    return null;
  }
}

const _windowsZones = {
  'UTC': 'UTC',
  'GMT Standard Time': 'Europe/London',
  'W. Europe Standard Time': 'Europe/Berlin',
  'Central Europe Standard Time': 'Europe/Budapest',
  'Central European Standard Time': 'Europe/Warsaw',
  'Romance Standard Time': 'Europe/Paris',
  'E. Europe Standard Time': 'Europe/Chisinau',
  'FLE Standard Time': 'Europe/Kiev',
  'GTB Standard Time': 'Europe/Bucharest',
  'Russian Standard Time': 'Europe/Moscow',
  'Belarus Standard Time': 'Europe/Minsk',
  'Turkey Standard Time': 'Europe/Istanbul',
  'Ekaterinburg Standard Time': 'Asia/Yekaterinburg',
  'N. Central Asia Standard Time': 'Asia/Novosibirsk',
  'Eastern Standard Time': 'America/New_York',
  'Central Standard Time': 'America/Chicago',
  'Mountain Standard Time': 'America/Denver',
  'Pacific Standard Time': 'America/Los_Angeles',
  'China Standard Time': 'Asia/Shanghai',
  'Tokyo Standard Time': 'Asia/Tokyo',
  'India Standard Time': 'Asia/Kolkata',
};

/// Minutes before the start for `TRIGGER:-PT15M` (relative to the start).
int? _alarmMinutes(List<_Prop> alarm) {
  final trigger = _first(alarm, 'TRIGGER');
  if (trigger == null) return null;
  if (trigger.params['VALUE']?.toUpperCase() == 'DATE-TIME') return null;
  if (trigger.params['RELATED']?.toUpperCase() == 'END') return null;
  final d = _duration(trigger.value);
  if (d == null || d > Duration.zero) return null;
  return -d.inMinutes;
}

/// RFC 5545 duration (`-PT15M`, `P1D`, `PT1H30M`, `P1W`).
Duration? _duration(String text) {
  final m = RegExp(
    r'^([+-])?P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$',
  ).firstMatch(text.trim().toUpperCase());
  if (m == null) return null;
  int n(int i) => int.tryParse(m[i] ?? '') ?? 0;
  final d = Duration(
    days: n(2) * 7 + n(3),
    hours: n(4),
    minutes: n(5),
    seconds: n(6),
  );
  return m[1] == '-' ? -d : d;
}

List<String> _unfold(String text) {
  final out = <String>[];
  for (final raw in const LineSplitter().convert(text.replaceAll('﻿', ''))) {
    if ((raw.startsWith(' ') || raw.startsWith('\t')) && out.isNotEmpty) {
      out[out.length - 1] += raw.substring(1);
    } else {
      out.add(raw);
    }
  }
  return out;
}

_Prop? _parseLine(String line) {
  // The value starts after the first ':' outside quoted parameter values.
  var inQuotes = false;
  var colon = -1;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (c == '"') inQuotes = !inQuotes;
    if (c == ':' && !inQuotes) {
      colon = i;
      break;
    }
  }
  if (colon < 0) return null;
  final head = line.substring(0, colon);
  final value = line.substring(colon + 1);
  final parts = <String>[];
  var current = StringBuffer();
  inQuotes = false;
  for (var i = 0; i < head.length; i++) {
    final c = head[i];
    if (c == '"') inQuotes = !inQuotes;
    if (c == ';' && !inQuotes) {
      parts.add(current.toString());
      current = StringBuffer();
    } else {
      current.write(c);
    }
  }
  parts.add(current.toString());
  final params = <String, String>{};
  for (final p in parts.skip(1)) {
    final eq = p.indexOf('=');
    if (eq > 0) {
      params[p.substring(0, eq).toUpperCase()] = p
          .substring(eq + 1)
          .replaceAll('"', '');
    }
  }
  return _Prop(parts.first.toUpperCase(), params, value);
}

_Prop? _first(List<_Prop> props, String name) {
  for (final p in props) {
    if (p.name == name) return p;
  }
  return null;
}

String? _textOrNull(_Prop? p) {
  if (p == null) return null;
  final text = _unescape(p.value).trim();
  return text.isEmpty ? null : text;
}

String _unescape(String value) => value.replaceAllMapped(
  RegExp(r'\\([\\;,nN])'),
  (m) => switch (m[1]) {
    'n' || 'N' => '\n',
    final c => c!,
  },
);

String? _clip(String? text, int max) =>
    text == null || text.length <= max ? text : text.substring(0, max);

String _isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

// --------------------------------------------------------------------- write

/// One VEVENT to write.
final class IcsOutEvent {
  const IcsOutEvent({
    required this.uid,
    required this.title,
    required this.isAllDay,
    required this.timezoneId,
    required this.updatedAt,
    this.recurrenceKey,
    this.description,
    this.location,
    this.url,
    this.startUtc,
    this.endUtc,
    this.startDate,
    this.endDateExclusive,
    this.rule,
    this.exdateKeys = const [],
    this.status = 'CONFIRMED',
    this.isPrivate = false,
    this.reminderMinutes = const [],
  });

  final String uid;
  final String? recurrenceKey;
  final String title;
  final String? description;
  final String? location;
  final String? url;
  final bool isAllDay;
  final DateTime? startUtc;
  final DateTime? endUtc;
  final String? startDate;
  final String? endDateExclusive;
  final String timezoneId;
  final String? rule;
  final List<String> exdateKeys;
  final String status;
  final bool isPrivate;
  final List<int> reminderMinutes;
  final DateTime updatedAt;
}

/// Writes an iCalendar file (CRLF, folded at 75 octets). Series use their
/// IANA TZID so repeats keep their wall-clock time across DST; single
/// events use UTC.
String writeIcs({
  required String calendarName,
  required List<IcsOutEvent> events,
  required DateTime now,
}) {
  final out = <String>[
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//WCalendar//WCalendar//RU',
    'CALSCALE:GREGORIAN',
    'METHOD:PUBLISH',
    'X-WR-CALNAME:${_escape(calendarName)}',
  ];
  final stamp = _utc(now);
  for (final e in events) {
    final zoned = e.rule != null && !e.isAllDay && e.timezoneId != 'UTC';
    String timed(String name, DateTime instant) {
      if (!zoned) return '$name:${_utc(instant)}';
      final local = tz.TZDateTime.from(instant, locationOf(e.timezoneId));
      return '$name;TZID=${e.timezoneId}:${_local(local)}';
    }

    out
      ..add('BEGIN:VEVENT')
      ..add('UID:${_escape(e.uid)}')
      ..add('DTSTAMP:$stamp')
      ..add('LAST-MODIFIED:${_utc(e.updatedAt)}');
    if (e.recurrenceKey case final key?) {
      out.add(
        key.length == 10
            ? 'RECURRENCE-ID;VALUE=DATE:${key.replaceAll('-', '')}'
            : 'RECURRENCE-ID:${_utc(DateTime.parse(key))}',
      );
    }
    if (e.isAllDay) {
      out
        ..add('DTSTART;VALUE=DATE:${e.startDate!.replaceAll('-', '')}')
        ..add('DTEND;VALUE=DATE:${e.endDateExclusive!.replaceAll('-', '')}');
    } else {
      out
        ..add(timed('DTSTART', e.startUtc!))
        ..add(timed('DTEND', e.endUtc!));
    }
    out.add('SUMMARY:${_escape(e.title)}');
    if (e.description case final d?) out.add('DESCRIPTION:${_escape(d)}');
    if (e.location case final l?) out.add('LOCATION:${_escape(l)}');
    if (e.url case final u?) out.add('URL:$u');
    if (e.rule case final r?) out.add('RRULE:$r');
    if (e.exdateKeys.isNotEmpty) {
      out.add(
        e.isAllDay
            ? 'EXDATE;VALUE=DATE:${e.exdateKeys.map((k) => k.replaceAll('-', '')).join(',')}'
            : 'EXDATE:${e.exdateKeys.map((k) => _utc(DateTime.parse(k))).join(',')}',
      );
    }
    if (e.status != 'CONFIRMED') out.add('STATUS:${e.status}');
    if (e.isPrivate) out.add('CLASS:PRIVATE');
    for (final m in e.reminderMinutes) {
      out
        ..add('BEGIN:VALARM')
        ..add('ACTION:DISPLAY')
        ..add('DESCRIPTION:${_escape(e.title)}')
        ..add('TRIGGER:-PT${m}M')
        ..add('END:VALARM');
    }
    out.add('END:VEVENT');
  }
  out.add('END:VCALENDAR');
  return '${out.map(_fold).join('\r\n')}\r\n';
}

String _escape(String text) => text
    .replaceAll(r'\', r'\\')
    .replaceAll(';', r'\;')
    .replaceAll(',', r'\,')
    .replaceAll('\r\n', r'\n')
    .replaceAll('\n', r'\n');

String _two(int n) => n.toString().padLeft(2, '0');

String _utc(DateTime d) {
  final u = d.toUtc();
  return '${u.year.toString().padLeft(4, '0')}${_two(u.month)}${_two(u.day)}'
      'T${_two(u.hour)}${_two(u.minute)}${_two(u.second)}Z';
}

String _local(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}${_two(d.month)}${_two(d.day)}'
    'T${_two(d.hour)}${_two(d.minute)}${_two(d.second)}';

/// Folds a content line at 75 octets without splitting UTF-8 sequences.
String _fold(String line) {
  final bytes = utf8.encode(line);
  if (bytes.length <= 75) return line;
  final out = StringBuffer();
  var count = 0;
  var limit = 75;
  for (final rune in line.runes) {
    final char = String.fromCharCode(rune);
    final size = utf8.encode(char).length;
    if (count + size > limit) {
      out.write('\r\n ');
      count = 0;
      limit = 74; // the leading space counts
    }
    out.write(char);
    count += size;
  }
  return out.toString();
}
