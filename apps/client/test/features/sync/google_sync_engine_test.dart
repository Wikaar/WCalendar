import 'dart:async';

import 'package:drift/drift.dart' show TableUpdateQuery, Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:wcalendar/data/db/database.dart';
import 'package:wcalendar/features/events/domain/occurrence.dart';
import 'package:wcalendar/features/sync/application/sync_engine.dart';
import 'package:wcalendar/features/sync/google/google_links.dart';
import 'package:wcalendar/features/sync/google/google_sync_engine.dart';

import '../../support.dart';
import '../events/test_rows.dart';
import 'fake_google_calendar.dart';

const _primary = FakeGoogleCalendar.primaryId;
const _id = '0b0c7a52-6d34-4c1e-9a55-0d6f5e0a1b2c';
const _gid = '0b0c7a526d344c1e9a550d6f5e0a1b2c';

void main() {
  late AppDatabase db;
  late FakeGoogleCalendar google;

  GoogleSyncEngine engine([AppDatabase? database]) => GoogleSyncEngine(
    database ?? db,
    google.api(),
    accountId: 'google:1',
    timeZone: 'Europe/Berlin',
    clock: () => DateTime.utc(2026, 12, 4, 12),
  );

  Future<String> defaultCalendar([AppDatabase? database]) async {
    final d = database ?? db;
    return (await (d.select(
      d.calendars,
    )..where((c) => c.isDefault)).getSingle()).id;
  }

  Future<EventRow?> event(String id) =>
      (db.select(db.events)..where((e) => e.id.equals(id))).getSingleOrNull();

  Future<void> edit(String id, EventsCompanion fields) =>
      (db.update(db.events)..where((e) => e.id.equals(id))).write(
        fields.copyWith(
          isDirty: const Value(true),
          updatedAt: Value(DateTime.utc(2026, 12, 4, 13)),
        ),
      );

  /// Counts writes to the synced tables (each one would start a sync).
  Future<int> writesDuring(Future<void> Function() body) async {
    var writes = 0;
    final sub = db
        .tableUpdates(
          TableUpdateQuery.onAllTables([
            db.calendars,
            db.categories,
            db.events,
            db.eventExclusions,
            db.tasks,
            db.reminders,
          ]),
        )
        .listen((_) => writes++);
    await body();
    await pumpEventQueue();
    await sub.cancel();
    return writes;
  }

  setUp(() {
    db = testDatabase();
    google = FakeGoogleCalendar();
  });
  tearDown(() => db.close());

  Future<GoogleSyncEngine> linked() async {
    final e = engine();
    await e.link(keepLocal: true);
    await e.sync();
    return e;
  }

  /// A timed event at 09:00 Berlin on 7 December 2026, in the default
  /// calendar.
  Future<void> addMeeting({String? rule}) async {
    await db
        .into(db.events)
        .insert(
          timedEvent(
            _id,
            DateTime.utc(2026, 12, 7, 9),
            DateTime.utc(2026, 12, 7, 10),
            zone: 'Europe/Berlin',
            rule: rule,
          ).copyWith(
            calendarId: await defaultCalendar(),
            title: 'Планёрка',
            categoryId: const Value('cat-work'),
            categoryName: const Value('Работа'),
            categoryColorHex: const Value('#E5484D'),
          ),
        );
    await db
        .into(db.reminders)
        .insert(
          RemindersCompanion.insert(id: 'r1', eventId: _id, minutesBefore: 10),
        );
  }

  test('link: the default calendar becomes the primary one; categories and '
      'tasks stay on the device', () async {
    await linked();
    final calendar = await (db.select(
      db.calendars,
    )..where((c) => c.isDefault)).getSingle();
    expect(calendar.name, 'Личный');
    expect(calendar.role, 'OWNER');
    expect(calendar.colorHex, '#9FE1E7');
    expect(calendar.isDirty, isFalse);
    expect(await db.select(db.outbox).get(), isEmpty);
    expect(
      (await db.select(db.categories).get()).every((c) => !c.isDirty),
      isTrue,
    );
    expect(google.requests.where((r) => r.startsWith('POST')), isEmpty);
    expect(await engine().meta(SyncKeys.account), 'google:1');
  });

  test('create, change in Google, change here, delete; a pull without '
      'changes writes nothing', () async {
    final e = await linked();
    await addMeeting();
    await e.sync();

    final g = google.event(_primary, _gid)!;
    expect(g['summary'], 'Планёрка');
    expect(g['start'], {
      'dateTime': '2026-12-07T08:00:00Z',
      'timeZone': 'Europe/Berlin',
    });
    expect(g['reminders'], {
      'useDefault': false,
      'overrides': [
        {'method': 'popup', 'minutes': 10},
      ],
    });
    expect(g['colorId'], '11'); // Tomato, the closest to #E5484D
    final private = (g['extendedProperties']! as Map)['private'] as Map;
    expect(private['wcCategoryId'], 'cat-work');
    expect(private['wcCategoryColor'], '#E5484D');
    var local = (await event(_id))!;
    expect(local.isDirty, isFalse);
    expect(await db.select(db.outbox).get(), isEmpty);

    expect(await writesDuring(e.sync), 0);

    google.edit(_primary, _gid, {'summary': 'Перенесено', 'location': 'Офис'});
    await e.sync();
    local = (await event(_id))!;
    expect(local.title, 'Перенесено');
    expect(local.location, 'Офис');
    expect(local.categoryName, 'Работа');
    expect(local.colorOverrideHex, isNull);
    expect(local.isDirty, isFalse);
    expect(await writesDuring(e.sync), 0);

    await edit(_id, const EventsCompanion(title: Value('Ретро')));
    await e.sync();
    expect(google.event(_primary, _gid)!['summary'], 'Ретро');
    expect(google.event(_primary, _gid)!['location'], 'Офис');
    expect(await writesDuring(e.sync), 0);

    await edit(
      _id,
      EventsCompanion(deletedAt: Value(DateTime.utc(2026, 12, 5))),
    );
    await e.sync();
    expect(google.event(_primary, _gid)!['status'], 'cancelled');
    expect(await db.select(db.outbox).get(), isEmpty);
    expect(await GoogleLinks(db).byLocal(SyncTypes.event, _id), isNull);
  });

  test('another device finds the same local id', () async {
    final e = await linked();
    await addMeeting();
    await e.sync();

    final other = testDatabase();
    addTearDown(other.close);
    final second = engine(other);
    await second.link(keepLocal: false);
    await second.sync();
    final copy = await (other.select(
      other.events,
    )..where((x) => x.id.equals(_id))).getSingle();
    expect(copy.title, 'Планёрка');
    expect(copy.calendarId, await defaultCalendar(other));
    expect(copy.startAtUtc!.toUtc(), DateTime.utc(2026, 12, 7, 8));
    expect(copy.timezoneId, 'Europe/Berlin');
    expect(copy.categoryColorHex, '#E5484D');
  });

  test('series: exclusions are EXDATE, cancelled and changed instances come '
      'back as exclusions and overrides', () async {
    final e = await linked();
    await addMeeting(rule: 'FREQ=WEEKLY;COUNT=4');
    final key14 = instanceKeyFor(instantUtc: DateTime.utc(2026, 12, 14, 8));
    await db
        .into(db.eventExclusions)
        .insert(
          EventExclusionsCompanion.insert(
            id: 'x14',
            seriesEventId: _id,
            originalInstanceKey: key14,
            createdAt: DateTime.utc(2026, 12, 4),
            updatedAt: DateTime.utc(2026, 12, 4),
          ),
        );
    await e.sync();
    expect(google.event(_primary, _gid)!['recurrence'], [
      'RRULE:FREQ=WEEKLY;COUNT=4',
      'EXDATE;TZID=Europe/Berlin:20261214T090000',
    ]);

    // Deleted and moved instances in Google.
    google
      ..put(_primary, {
        'id': '${_gid}_20261221T080000Z',
        'recurringEventId': _gid,
        'originalStartTime': {'dateTime': '2026-12-21T09:00:00+01:00'},
        'status': 'cancelled',
      })
      ..put(_primary, {
        'id': '${_gid}_20261228T080000Z',
        'recurringEventId': _gid,
        'originalStartTime': {'dateTime': '2026-12-28T09:00:00+01:00'},
        'summary': 'Планёрка позже',
        'start': {
          'dateTime': '2026-12-28T11:00:00+01:00',
          'timeZone': 'Europe/Berlin',
        },
        'end': {
          'dateTime': '2026-12-28T12:00:00+01:00',
          'timeZone': 'Europe/Berlin',
        },
      });
    await e.sync();
    final exclusions = await db.select(db.eventExclusions).get();
    expect(
      exclusions.map((x) => x.originalInstanceKey),
      unorderedEquals([key14, '2026-12-21T08:00:00.000Z']),
    );
    final override = await (db.select(
      db.events,
    )..where((x) => x.seriesEventId.equals(_id))).getSingle();
    expect(override.originalInstanceKey, '2026-12-28T08:00:00.000Z');
    expect(override.title, 'Планёрка позже');
    expect(override.startAtUtc!.toUtc(), DateTime.utc(2026, 12, 28, 10));
    expect(await writesDuring(e.sync), 0);

    // Changing the override here patches Google's instance.
    await edit(override.id, const EventsCompanion(title: Value('Финал')));
    await e.sync();
    expect(
      google.event(_primary, '${_gid}_20261228T080000Z')!['summary'],
      'Финал',
    );
    expect(google.event(_primary, _gid)!['summary'], 'Планёрка');

    // A new override of the first instance.
    await db
        .into(db.events)
        .insert(
          timedEvent(
            'e1b2c3d4-0000-4000-8000-000000000001',
            DateTime.utc(2026, 12, 7, 15),
            DateTime.utc(2026, 12, 7, 16),
            zone: 'Europe/Berlin',
            seriesId: _id,
            instanceKey: instanceKeyFor(
              instantUtc: DateTime.utc(2026, 12, 7, 8),
            ),
          ).copyWith(calendarId: await defaultCalendar(), title: 'После обеда'),
        );
    await e.sync();
    final first = google.event(_primary, '${_gid}_20261207T080000Z')!;
    expect(first['summary'], 'После обеда');
    expect((first['start']! as Map)['dateTime'], '2026-12-07T14:00:00Z');
  });

  test('all-day events use dates', () async {
    final e = await linked();
    await db
        .into(db.events)
        .insert(
          allDayEvent(
            _id,
            DateTime.utc(2026, 12, 24),
            DateTime.utc(2026, 12, 27),
          ).copyWith(calendarId: await defaultCalendar()),
        );
    await e.sync();
    final g = google.event(_primary, _gid)!;
    expect(g['start'], {'date': '2026-12-24'});
    expect(g['end'], {'date': '2026-12-27'});

    google.edit(_primary, _gid, {
      'end': {'date': '2026-12-28'},
    });
    await e.sync();
    expect((await event(_id))!.endDateExclusive, '2026-12-28');
  });

  test('a change in Google and here at the same time is a conflict', () async {
    final e = await linked();
    await addMeeting();
    await e.sync();

    google.edit(_primary, _gid, {'summary': 'Из Google'});
    await edit(_id, const EventsCompanion(title: Value('С телефона')));
    await e.sync();

    final conflict = await db.select(db.syncConflicts).getSingle();
    expect(conflict.code, ConflictCodes.versionConflict);
    expect(conflict.serverJson, contains('Из Google'));
    expect((await event(_id))!.title, 'С телефона');
    expect(google.event(_primary, _gid)!['summary'], 'Из Google');

    await e.resolve(conflict, keepMine: true);
    await e.sync();
    expect(google.event(_primary, _gid)!['summary'], 'С телефона');
    expect(await db.select(db.syncConflicts).get(), isEmpty);

    // Taking Google's version instead.
    google.edit(_primary, _gid, {'summary': 'Снова Google'});
    await edit(_id, const EventsCompanion(title: Value('Снова телефон')));
    await e.sync();
    await e.resolve(
      await db.select(db.syncConflicts).getSingle(),
      keepMine: false,
    );
    await e.sync();
    expect((await event(_id))!.title, 'Снова Google');
    expect((await event(_id))!.isDirty, isFalse);

    // Deleted in Google, changed here.
    google.cancel(_primary, _gid);
    await edit(_id, const EventsCompanion(title: Value('Ещё правка')));
    await e.sync();
    expect(
      (await db.select(db.syncConflicts).getSingle()).code,
      ConflictCodes.deletedOnServer,
    );
  });

  test('series with rules beyond the subset show as one event and keep '
      'their recurrence in Google', () async {
    final e = await linked();
    google.put(_primary, {
      'id': 'monthly1',
      'summary': 'Первый понедельник',
      'start': {
        'dateTime': '2026-12-07T18:00:00+01:00',
        'timeZone': 'Europe/Berlin',
      },
      'end': {
        'dateTime': '2026-12-07T19:00:00+01:00',
        'timeZone': 'Europe/Berlin',
      },
      'recurrence': ['RRULE:FREQ=MONTHLY;BYDAY=1MO'],
    });
    await e.sync();
    final local = await (db.select(
      db.events,
    )..where((x) => x.title.equals('Первый понедельник'))).getSingle();
    expect(local.recurrenceRule, isNull);
    final link = await GoogleLinks(db).byLocal(SyncTypes.event, local.id);
    expect(link!.unsupportedRecurrence, isTrue);
    // The calendar's default reminder applies.
    final reminders = await (db.select(
      db.reminders,
    )..where((r) => r.eventId.equals(local.id))).get();
    expect(reminders.single.minutesBefore, 30);

    await edit(local.id, const EventsCompanion(title: Value('Клуб')));
    await e.sync();
    final sent = google.bodies['PATCH /calendars/$_primary/events/monthly1']!;
    expect(sent.containsKey('recurrence'), isFalse);
    expect(google.event(_primary, 'monthly1')!['recurrence'], [
      'RRULE:FREQ=MONTHLY;BYDAY=1MO',
    ]);
    expect(google.event(_primary, 'monthly1')!['summary'], 'Клуб');
  });

  test(
    'an expired sync token reloads the calendar and drops what is gone',
    () async {
      final e = await linked();
      await addMeeting();
      await e.sync();
      google.events[_primary]!.remove(_gid);
      google.expireTokens = true;
      await e.sync();
      expect((await event(_id))!.deletedAt, isNotNull);
    },
  );

  test('moving an event to another calendar uses move', () async {
    final e = await linked();
    google.calendars['family@group.test'] = {
      'id': 'family@group.test',
      'summary': 'Семья',
      'accessRole': 'writer',
      'backgroundColor': '#e5484d',
      'timeZone': 'Europe/Berlin',
    };
    await addMeeting();
    await e.sync();
    final family = await (db.select(
      db.calendars,
    )..where((c) => c.name.equals('Семья'))).getSingle();
    expect(family.role, 'EDITOR');

    await edit(_id, EventsCompanion(calendarId: Value(family.id)));
    await e.sync();
    expect(
      google.requests,
      contains('POST /calendars/$_primary/events/$_gid/move'),
    );
    expect(google.event('family@group.test', _gid)!['summary'], 'Планёрка');
    expect(google.event(_primary, _gid)!['status'], 'cancelled');
    expect((await event(_id))!.calendarId, family.id);
    expect(await writesDuring(e.sync), 0);
  });
}
