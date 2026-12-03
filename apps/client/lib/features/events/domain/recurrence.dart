import '../../calendar/domain/calendar_navigation.dart';

/// Supported RRULE frequencies.
enum Frequency { daily, weekly, monthly, yearly }

/// The RRULE subset WCalendar supports (RFC 5545):
/// `FREQ=DAILY|WEEKLY|MONTHLY|YEARLY`, `INTERVAL`, `BYDAY` (weekly only,
/// plain weekdays), and either `COUNT` or `UNTIL`. Monthly and yearly rules
/// repeat on the start's day of month/month; months without that day are
/// skipped, as RFC 5545 requires (31st, 29 February).
final class RecurrenceRule {
  const RecurrenceRule({
    required this.frequency,
    this.interval = 1,
    this.weekdays = const {},
    this.count,
    this.until,
    this.untilIsDate = false,
  }) : assert(interval >= 1),
       assert(count == null || until == null);

  final Frequency frequency;
  final int interval;

  /// [DateTime.monday]..[DateTime.sunday]; weekly rules only. Empty means the
  /// weekday of the series start.
  final Set<int> weekdays;
  final int? count;

  /// Last allowed instance start: a UTC instant for timed series, a naive
  /// date ([untilIsDate]) for all-day series.
  final DateTime? until;
  final bool untilIsDate;

  bool get isEndless => count == null && until == null;

  RecurrenceRule copyWith({
    Frequency? frequency,
    int? interval,
    Set<int>? weekdays,
    int? Function()? count,
    DateTime? Function()? until,
    bool? untilIsDate,
  }) => RecurrenceRule(
    frequency: frequency ?? this.frequency,
    interval: interval ?? this.interval,
    weekdays: weekdays ?? this.weekdays,
    count: count != null ? count() : this.count,
    until: until != null ? until() : this.until,
    untilIsDate: untilIsDate ?? this.untilIsDate,
  );

  static const _dayCodes = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

  /// Parses an RRULE value (with or without the `RRULE:` prefix). Throws
  /// [FormatException] for parts outside the supported subset.
  static RecurrenceRule parse(String value) {
    var text = value.trim();
    if (text.toUpperCase().startsWith('RRULE:')) text = text.substring(6);
    Frequency? frequency;
    var interval = 1;
    final weekdays = <int>{};
    int? count;
    DateTime? until;
    var untilIsDate = false;
    for (final part in text.split(';')) {
      if (part.isEmpty) continue;
      final eq = part.indexOf('=');
      if (eq <= 0) throw FormatException('Invalid RRULE part', part);
      final key = part.substring(0, eq).toUpperCase();
      final val = part.substring(eq + 1).toUpperCase();
      switch (key) {
        case 'FREQ':
          frequency = switch (val) {
            'DAILY' => Frequency.daily,
            'WEEKLY' => Frequency.weekly,
            'MONTHLY' => Frequency.monthly,
            'YEARLY' => Frequency.yearly,
            _ => throw FormatException('Unsupported FREQ', val),
          };
        case 'INTERVAL':
          interval = int.parse(val);
          if (interval < 1) throw FormatException('Invalid INTERVAL', val);
        case 'BYDAY':
          for (final code in val.split(',')) {
            final index = _dayCodes.indexOf(code);
            if (index < 0) throw FormatException('Unsupported BYDAY', code);
            weekdays.add(index + 1);
          }
        case 'COUNT':
          count = int.parse(val);
          if (count < 1) throw FormatException('Invalid COUNT', val);
        case 'UNTIL':
          (until, untilIsDate) = _parseUntil(val);
        case 'WKST':
          if (val != 'MO') throw FormatException('Unsupported WKST', val);
        default:
          throw FormatException('Unsupported RRULE part', key);
      }
    }
    if (frequency == null) throw FormatException('FREQ is required', value);
    if (weekdays.isNotEmpty && frequency != Frequency.weekly) {
      throw FormatException('BYDAY is only supported for WEEKLY', value);
    }
    if (count != null && until != null) {
      throw FormatException('COUNT and UNTIL are exclusive', value);
    }
    return RecurrenceRule(
      frequency: frequency,
      interval: interval,
      weekdays: weekdays,
      count: count,
      until: until,
      untilIsDate: untilIsDate,
    );
  }

  /// Parses or returns null for empty/invalid input.
  static RecurrenceRule? tryParse(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    try {
      return parse(value);
    } on FormatException {
      return null;
    }
  }

  static (DateTime, bool) _parseUntil(String val) {
    final match = RegExp(r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})Z)?$')
        .firstMatch(val);
    if (match == null) throw FormatException('Unsupported UNTIL', val);
    int g(int i) => int.parse(match.group(i)!);
    if (match.group(4) == null) {
      return (DateTime.utc(g(1), g(2), g(3)), true);
    }
    return (DateTime.utc(g(1), g(2), g(3), g(4), g(5), g(6)), false);
  }

  @override
  String toString() {
    final parts = <String>[
      'FREQ=${frequency.name.toUpperCase()}',
      if (interval != 1) 'INTERVAL=$interval',
      if (frequency == Frequency.weekly && weekdays.isNotEmpty)
        'BYDAY=${(weekdays.toList()..sort()).map((d) => _dayCodes[d - 1]).join(',')}',
      if (count != null) 'COUNT=$count',
      if (until != null) 'UNTIL=${_formatUntil(until!, untilIsDate)}',
    ];
    return parts.join(';');
  }

  static String _formatUntil(DateTime value, bool isDate) {
    String two(int v) => v.toString().padLeft(2, '0');
    final date =
        '${value.year.toString().padLeft(4, '0')}'
        '${two(value.month)}${two(value.day)}';
    if (isDate) return date;
    final u = value.toUtc();
    return '$date'
        'T${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
  }

  @override
  bool operator ==(Object other) =>
      other is RecurrenceRule && other.toString() == toString();

  @override
  int get hashCode => toString().hashCode;

  /// Instance starts as naive wall values in the series' zone, ascending,
  /// beginning with [start] (which is always the first instance, even when
  /// it does not match BYDAY, as RFC 5545 DTSTART semantics require for the
  /// first instance count). Honors [count]; [until] must be checked by the
  /// caller because it needs zone conversion. Lazy and possibly infinite.
  Iterable<DateTime> wallStarts(DateTime start) sync* {
    var emitted = 0;
    bool more() => count == null || emitted < count!;
    DateTime at(int y, int m, int d) =>
        DateTime.utc(y, m, d, start.hour, start.minute, start.second);
    const maxSteps = 200000;

    switch (frequency) {
      case Frequency.daily:
        for (var k = 0; k < maxSteps && more(); k++) {
          emitted++;
          yield at(start.year, start.month, start.day + k * interval);
        }
      case Frequency.weekly:
        final days = weekdays.isEmpty ? {start.weekday} : weekdays;
        final ordered = days.toList()..sort();
        final weekStart = CalendarNavigation.startOfWeek(start);
        if (!days.contains(start.weekday)) {
          // DTSTART is always the first instance.
          emitted++;
          yield start;
        }
        for (var w = 0; w < maxSteps && more(); w++) {
          for (final day in ordered) {
            final candidate = at(
              weekStart.year,
              weekStart.month,
              weekStart.day + w * 7 * interval + (day - 1),
            );
            if (candidate.isBefore(start)) continue;
            if (!more()) return;
            emitted++;
            yield candidate;
          }
        }
      case Frequency.monthly:
        for (var k = 0; k < maxSteps && more(); k++) {
          final month = DateTime.utc(start.year, start.month + k * interval);
          if (start.day >
              CalendarNavigation.daysInMonth(month.year, month.month)) {
            continue;
          }
          emitted++;
          yield at(month.year, month.month, start.day);
        }
      case Frequency.yearly:
        for (var k = 0; k < maxSteps && more(); k++) {
          final year = start.year + k * interval;
          if (start.day > CalendarNavigation.daysInMonth(year, start.month)) {
            continue;
          }
          emitted++;
          yield at(year, start.month, start.day);
        }
    }
  }
}
