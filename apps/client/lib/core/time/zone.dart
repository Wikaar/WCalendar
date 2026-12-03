import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'clock.dart';

/// Loads the IANA time zone database. Idempotent.
void initTimeZones() {
  if (_initialized) return;
  tz_data.initializeTimeZones();
  _initialized = true;
}

bool _initialized = false;

/// Resolves an IANA id, falling back to UTC for unknown ids.
tz.Location locationOf(String id) {
  initTimeZones();
  try {
    return tz.getLocation(id);
  } on tz.LocationNotFoundException {
    return tz.UTC;
  }
}

/// Converts between real instants and naive wall-clock values (see
/// `CalendarNavigation`) in one IANA time zone.
final class ZoneConverter {
  ZoneConverter(this.location);

  factory ZoneConverter.named(String id) => ZoneConverter(locationOf(id));

  final tz.Location location;

  String get id => location.name;

  /// Wall-clock components of [instant] in this zone, as a naive value.
  DateTime toWall(DateTime instant) {
    final t = tz.TZDateTime.from(instant, location);
    return DateTime.utc(t.year, t.month, t.day, t.hour, t.minute, t.second);
  }

  /// The instant of [wall] in this zone. A wall time that happens twice
  /// (clocks going back) is its first occurrence; one in a spring gap moves
  /// forward by the gap. The server does the same (`TimeZones.ToInstant`),
  /// so both agree on instance keys.
  DateTime toInstant(DateTime wall) {
    final instant = tz.TZDateTime(
      location,
      wall.year,
      wall.month,
      wall.day,
      wall.hour,
      wall.minute,
      wall.second,
    ).toUtc();
    final naive = DateTime.utc(
      wall.year,
      wall.month,
      wall.day,
      wall.hour,
      wall.minute,
      wall.second,
    );
    for (final back in const [Duration(hours: 1), Duration(minutes: 30)]) {
      final earlier = instant.subtract(back);
      if (toWall(earlier) == naive) return earlier;
    }
    return instant;
  }
}

/// IANA id of the zone the user sees times in (the device zone). Overridden
/// in `main()` after asking the platform, and in tests.
final displayTimeZoneIdProvider = Provider<String>((ref) => 'UTC');

final displayZoneProvider = Provider<ZoneConverter>(
  (ref) => ZoneConverter.named(ref.watch(displayTimeZoneIdProvider)),
);

/// Current wall-clock time in the display zone.
final wallNowProvider = Provider<DateTime Function()>((ref) {
  final clock = ref.watch(clockProvider);
  final zone = ref.watch(displayZoneProvider);
  return () => zone.toWall(clock());
});

/// ISO `yyyy-MM-dd` for naive dates (all-day events, instance keys).
String isoDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// Parses `yyyy-MM-dd` into a naive date.
DateTime parseIsoDate(String value) {
  final parts = value.split('-').map(int.parse).toList();
  return DateTime.utc(parts[0], parts[1], parts[2]);
}
