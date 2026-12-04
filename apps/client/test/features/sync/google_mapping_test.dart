import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:wcalendar/core/time/zone.dart';
import 'package:wcalendar/data/db/database.dart';
import 'package:wcalendar/features/events/domain/occurrence.dart';
import 'package:wcalendar/features/sync/google/google_mapping.dart';

import '../events/test_rows.dart';

ReminderRow _reminder(int minutes, {bool enabled = true}) => ReminderRow(
  id: 'r$minutes',
  eventId: 'e',
  minutesBefore: minutes,
  channel: 'PUSH_LOCAL',
  isEnabled: enabled,
);

void main() {
  setUpAll(initTimeZones);

  group('ids', () {
    test('a local UUID is the Google id and comes back unchanged', () {
      const local = '0b0c7a52-6d34-4c1e-9a55-0d6f5e0a1b2c';
      final google = googleIdForLocal(local);
      expect(google, '0b0c7a526d344c1e9a550d6f5e0a1b2c');
      expect(RegExp(r'^[0-9a-v]{5,1024}$').hasMatch(google), isTrue);
      expect(localIdForGoogle('cal', google), local);
    });

    test('other Google ids map to a stable UUID per calendar', () {
      final a = localIdForGoogle('cal1', 'abc123xyz');
      expect(a, localIdForGoogle('cal1', 'abc123xyz'));
      expect(a, isNot(localIdForGoogle('cal2', 'abc123xyz')));
      expect(
        localIdForGoogle(
          'cal1',
          '0b0c7a526d344c1e9a550d6f5e0a1b2c',
          derived: true,
        ),
        isNot('0b0c7a52-6d34-4c1e-9a55-0d6f5e0a1b2c'),
      );
    });

    test('instance ids', () {
      expect(
        googleInstanceId('m1', '2026-12-07T08:00:00.000Z'),
        'm1_20261207T080000Z',
      );
      expect(googleInstanceId('m1', '2026-12-24'), 'm1_20261224');
      expect(
        instanceKeyFromGoogle({'dateTime': '2026-12-07T09:00:00+01:00'}),
        instanceKeyFor(instantUtc: DateTime.utc(2026, 12, 7, 8)),
      );
      expect(instanceKeyFromGoogle({'date': '2026-12-24'}), '2026-12-24');
    });
  });

  group('to Google', () {
    test('timed series with exclusions, reminders, category and color', () {
      final e =
          timedEvent(
            'e',
            DateTime.utc(2026, 12, 7, 9),
            DateTime.utc(2026, 12, 7, 10),
            zone: 'Europe/Berlin',
            rule: 'FREQ=WEEKLY;BYDAY=MO,WE',
          ).copyWith(
            title: 'Планёрка',
            description: const Value('Повестка'),
            url: const Value('https://meet.test/x'),
            categoryId: const Value('c1'),
            categoryName: const Value('Работа'),
            categoryColorHex: const Value('#2878F0'),
            visibility: 'PRIVATE',
            status: 'TENTATIVE',
          );
      final g = eventToGoogle(
        event: e,
        reminders: [
          for (final m in [60, 10, 5, 15, 30, 120, 10]) _reminder(m),
          _reminder(1, enabled: false),
        ],
        exclusionKeys: [
          instanceKeyFor(instantUtc: DateTime.utc(2026, 12, 9, 8)),
        ],
      );
      expect(g['summary'], 'Планёрка');
      expect(g['description'], 'Повестка');
      expect(g['start'], {
        'date': null,
        'dateTime': '2026-12-07T08:00:00Z',
        'timeZone': 'Europe/Berlin',
      });
      expect(g['recurrence'], [
        'RRULE:FREQ=WEEKLY;BYDAY=MO,WE',
        'EXDATE;TZID=Europe/Berlin:20261209T090000',
      ]);
      expect((g['reminders']! as Map)['overrides'], [
        for (final m in [5, 10, 15, 30, 60]) {'method': 'popup', 'minutes': m},
      ]);
      expect(g['status'], 'tentative');
      expect(g['visibility'], 'private');
      expect(g['colorId'], '9'); // Blueberry for blue
      final private = (g['extendedProperties']! as Map)['private'] as Map;
      expect(private['wcCategoryName'], 'Работа');
      expect(private['wcUrl'], 'https://meet.test/x');
      expect(private['wcColor'], isNull);
      expect(private['wcColorId'], '9');
    });

    test('an override never sends recurrence; unsupported series neither', () {
      final override = timedEvent(
        'o',
        DateTime.utc(2026, 12, 7, 11),
        DateTime.utc(2026, 12, 7, 12),
        seriesId: 'm',
        instanceKey: '2026-12-07T09:00:00.000Z',
      );
      expect(
        eventToGoogle(event: override, reminders: const []),
        isNot(contains('recurrence')),
      );
      final series = timedEvent(
        's',
        DateTime.utc(2026, 12, 7, 9),
        DateTime.utc(2026, 12, 7, 10),
        rule: 'FREQ=DAILY',
      );
      expect(
        eventToGoogle(
          event: series,
          reminders: const [],
          includeRecurrence: false,
        ),
        isNot(contains('recurrence')),
      );
    });

    test('all-day events use dates and EXDATE;VALUE=DATE', () {
      final e = allDayEvent(
        'a',
        DateTime.utc(2026, 12, 24),
        DateTime.utc(2026, 12, 25),
        rule: 'FREQ=YEARLY',
      );
      final g = eventToGoogle(
        event: e,
        reminders: const [],
        exclusionKeys: ['2027-12-24'],
      );
      expect(g['start'], {
        'date': '2026-12-24',
        'dateTime': null,
        'timeZone': null,
      });
      expect(g['end'], {
        'date': '2026-12-25',
        'dateTime': null,
        'timeZone': null,
      });
      expect(g['recurrence'], [
        'RRULE:FREQ=YEARLY',
        'EXDATE;VALUE=DATE:20271224',
      ]);
      expect(withoutNulls(g)['start'], {'date': '2026-12-24'});
    });

    test('EXDATE keeps the wall time across a DST change', () {
      // 09:00 Berlin is 08:00 UTC in winter and 07:00 UTC in summer.
      final e = timedEvent(
        'e',
        DateTime.utc(2026, 3, 23, 9),
        DateTime.utc(2026, 3, 23, 10),
        zone: 'Europe/Berlin',
        rule: 'FREQ=WEEKLY',
      );
      final g = eventToGoogle(
        event: e,
        reminders: const [],
        exclusionKeys: [
          instanceKeyFor(instantUtc: DateTime.utc(2026, 3, 30, 7)),
        ],
      );
      expect(
        (g['recurrence']! as List).last,
        'EXDATE;TZID=Europe/Berlin:20260330T090000',
      );
    });

    test('colors: the nearest Google color', () {
      expect(nearestGoogleColorId('#DC2127'), '11');
      expect(nearestGoogleColorId('#20A66A'), '10');
      expect(nearestGoogleColorId(null), isNull);
    });
  });

  group('from Google', () {
    test('timed series with EXDATE in several forms', () {
      final f = eventFromGoogle({
        'id': 'g1',
        'etag': '"1"',
        'summary': 'Йога',
        'start': {
          'dateTime': '2026-10-19T19:00:00+03:00',
          'timeZone': 'Europe/Moscow',
        },
        'end': {
          'dateTime': '2026-10-19T20:00:00+03:00',
          'timeZone': 'Europe/Moscow',
        },
        'recurrence': [
          'RRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20261231T235959Z',
          'EXDATE;TZID=Europe/Moscow:20261026T190000,20261102T190000',
          'EXDATE:20261109T160000Z',
        ],
        'reminders': {
          'useDefault': false,
          'overrides': [
            {'method': 'email', 'minutes': 60},
            {'method': 'popup', 'minutes': 15},
          ],
        },
        'visibility': 'confidential',
        'created': '2026-10-01T10:00:00.000Z',
        'updated': '2026-10-02T10:00:00.000Z',
      }, calendarZone: 'UTC');
      expect(f.title, 'Йога');
      expect(f.timezoneId, 'Europe/Moscow');
      expect(f.startAtUtc, DateTime.utc(2026, 10, 19, 16));
      expect(f.recurrenceRule, 'FREQ=WEEKLY;BYDAY=MO;UNTIL=20261231T235959Z');
      expect(f.unsupportedRecurrence, isFalse);
      expect(f.exclusionKeys, [
        '2026-10-26T16:00:00.000Z',
        '2026-11-02T16:00:00.000Z',
        '2026-11-09T16:00:00.000Z',
      ]);
      expect(f.reminderMinutes, [15]);
      expect(f.visibility, 'PRIVATE');
      expect(f.updatedAt, DateTime.utc(2026, 10, 2, 10));
    });

    test('EXDATE in the fall-back hour takes the first occurrence', () {
      // 25 October 2026, 02:30 happens twice in Berlin.
      final f = eventFromGoogle({
        'id': 'g',
        'start': {
          'dateTime': '2026-10-18T02:30:00+02:00',
          'timeZone': 'Europe/Berlin',
        },
        'end': {
          'dateTime': '2026-10-18T03:00:00+02:00',
          'timeZone': 'Europe/Berlin',
        },
        'recurrence': [
          'RRULE:FREQ=WEEKLY',
          'EXDATE;TZID=Europe/Berlin:20261025T023000',
        ],
      }, calendarZone: 'UTC');
      final first = ZoneConverter.named('Europe/Berlin')
          .toInstant(DateTime.utc(2026, 10, 25, 2, 30));
      expect(first, DateTime.utc(2026, 10, 25, 0, 30));
      expect(f.exclusionKeys, [instanceKeyFor(instantUtc: first)]);
    });

    test('all-day events, the calendar zone and default reminders', () {
      final f = eventFromGoogle(
        {
          'id': 'g',
          'start': {'date': '2026-12-24'},
          'end': {'date': '2026-12-27'},
          'recurrence': ['RRULE:FREQ=YEARLY', 'EXDATE;VALUE=DATE:20271224'],
        },
        calendarZone: 'Europe/Berlin',
        defaultReminders: const [30, 10],
      );
      expect(f.isAllDay, isTrue);
      expect(f.startDate, '2026-12-24');
      expect(f.endDateExclusive, '2026-12-27');
      expect(f.timezoneId, 'Europe/Berlin');
      expect(f.exclusionKeys, ['2027-12-24']);
      expect(f.reminderMinutes, [10, 30]);
    });

    test('rules beyond the subset make a single event', () {
      for (final recurrence in [
        ['RRULE:FREQ=MONTHLY;BYDAY=1MO'],
        ['RRULE:FREQ=DAILY', 'RDATE:20261225T100000Z'],
        ['RRULE:FREQ=WEEKLY;WKST=SU'],
      ]) {
        final f = eventFromGoogle({
          'id': 'g',
          'start': {'dateTime': '2026-12-07T10:00:00Z'},
          'end': {'dateTime': '2026-12-07T11:00:00Z'},
          'recurrence': recurrence,
        }, calendarZone: 'UTC');
        expect(f.unsupportedRecurrence, isTrue, reason: '$recurrence');
        expect(f.recurrenceRule, isNull);
      }
    });

    test('colors: our own colorId keeps the category color; a color chosen '
        'in Google becomes the event color', () {
      Map<String, Object?> g(String? colorId) => {
        'id': 'g',
        'start': {'date': '2026-12-24'},
        'end': {'date': '2026-12-25'},
        'colorId': colorId,
        'extendedProperties': {
          'private': {
            'wcCategoryColor': '#2878f0',
            'wcColorId': '9',
            'wcStatus': 'CANCELLED',
          },
        },
      };
      final own = eventFromGoogle(g('9'), calendarZone: 'UTC');
      expect(own.categoryColorHex, '#2878F0');
      expect(own.colorOverrideHex, isNull);
      expect(own.status, 'CANCELLED');
      expect(
        eventFromGoogle(g('4'), calendarZone: 'UTC').colorOverrideHex,
        '#FF887C',
      );
    });

    test('instances and cancelled events', () {
      final instance = eventFromGoogle({
        'id': 'm_20261207T080000Z',
        'recurringEventId': 'm',
        'originalStartTime': {'dateTime': '2026-12-07T09:00:00+01:00'},
        'start': {'dateTime': '2026-12-07T11:00:00+01:00'},
        'end': {'dateTime': '2026-12-07T12:00:00+01:00'},
      }, calendarZone: 'Europe/Berlin');
      expect(instance.isInstance, isTrue);
      expect(instance.originalInstanceKey, '2026-12-07T08:00:00.000Z');
      final cancelled = eventFromGoogle({
        'id': 'x',
        'status': 'cancelled',
      }, calendarZone: 'UTC');
      expect(cancelled.cancelled, isTrue);
    });

    test('round trip keeps every field WCalendar stores', () {
      final e =
          timedEvent(
            'e',
            DateTime.utc(2026, 12, 7, 9),
            DateTime.utc(2026, 12, 7, 10, 30),
            zone: 'America/New_York',
            rule: 'FREQ=DAILY;INTERVAL=2;COUNT=5',
          ).copyWith(
            location: const Value('Офис'),
            categoryId: const Value('c'),
            categoryName: const Value('Спорт'),
            categoryColorHex: const Value('#20A66A'),
            colorOverrideHex: const Value('#E5484D'),
          );
      final google = {
        'id': 'g',
        ...withoutNulls(eventToGoogle(event: e, reminders: [_reminder(10)])),
      };
      final f = eventFromGoogle(google, calendarZone: 'UTC');
      final back = f.toRow(id: 'e', calendarId: 'cal', now: DateTime.utc(2026));
      expect(
        back.startAtUtc!.millisecondsSinceEpoch,
        e.startAtUtc!.millisecondsSinceEpoch,
      );
      expect(
        back.endAtUtc!.millisecondsSinceEpoch,
        e.endAtUtc!.millisecondsSinceEpoch,
      );
      expect(back.timezoneId, 'America/New_York');
      expect(back.recurrenceRule, e.recurrenceRule);
      expect(back.location, 'Офис');
      expect(back.categoryName, 'Спорт');
      expect(back.categoryColorHex, '#20A66A');
      expect(back.colorOverrideHex, '#E5484D');
      expect(f.reminderMinutes, [10]);
    });
  });
}
