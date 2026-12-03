import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wcalendar/core/time/zone.dart';
import 'package:wcalendar/data/db/database.dart';
import 'package:wcalendar/features/events/domain/occurrence.dart';
import 'package:wcalendar/features/reminders/domain/scheduled_reminder.dart';

import '../events/test_rows.dart';

ReminderRow reminder(String eventId, int minutes, {bool enabled = true}) =>
    ReminderRow(
      id: '$eventId-$minutes',
      eventId: eventId,
      minutesBefore: minutes,
      channel: 'PUSH_LOCAL',
      isEnabled: enabled,
    );

EventLook look(EventRow _) => const EventLook(color: Color(0xFF2563EB));

void main() {
  setUpAll(initTimeZones);

  test('timed and all-day reminders within the window, sorted', () {
    final zone = ZoneConverter.named('Europe/Berlin');
    final occurrences = expandOccurrences(
      events: [
        timedEvent(
          'a',
          DateTime.utc(2026, 12, 3, 15),
          DateTime.utc(2026, 12, 3, 16),
          zone: 'Europe/Berlin',
        ),
        allDayEvent('b', DateTime.utc(2026, 12, 4), DateTime.utc(2026, 12, 5)),
      ],
      exclusions: const [],
      from: DateTime.utc(2026, 12, 1),
      to: DateTime.utc(2026, 12, 10),
      display: zone,
      look: look,
    );

    final result = remindersBetween(
      occurrences: occurrences,
      remindersByEvent: {
        'a': [reminder('a', 15), reminder('a', 30, enabled: false)],
        'b': [reminder('b', 60)],
      },
      display: zone,
      fromUtc: DateTime.utc(2026, 12, 3, 10),
      toUtc: DateTime.utc(2026, 12, 10),
    );

    expect(result.map((r) => r.fireAtUtc), [
      // 15:00 Berlin (14:00 UTC) minus 15 minutes.
      DateTime.utc(2026, 12, 3, 13, 45),
      // 09:00 Berlin on 4 December minus one hour.
      DateTime.utc(2026, 12, 4, 7),
    ]);
    expect(result.first.notificationId, isNot(result.last.notificationId));
  });

  test('reminders already due are skipped', () {
    final zone = ZoneConverter.named('UTC');
    final result = remindersBetween(
      occurrences: expandOccurrences(
        events: [
          timedEvent(
            'a',
            DateTime.utc(2026, 12, 3, 10, 10),
            DateTime.utc(2026, 12, 3, 11),
          ),
        ],
        exclusions: const [],
        from: DateTime.utc(2026, 12, 3),
        to: DateTime.utc(2026, 12, 4),
        display: zone,
        look: look,
      ),
      remindersByEvent: {
        'a': [reminder('a', 15), reminder('a', 5)],
      },
      display: zone,
      fromUtc: DateTime.utc(2026, 12, 3, 10),
      toUtc: DateTime.utc(2026, 12, 4),
    );
    expect(result.single.minutesBefore, 5);
  });
}
