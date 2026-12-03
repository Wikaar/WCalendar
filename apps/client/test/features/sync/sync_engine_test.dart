import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:wcalendar/data/db/database.dart';
import 'package:wcalendar/features/sync/application/sync_engine.dart';
import 'package:wcalendar/features/sync/data/api_client.dart';

import '../../support.dart';
import '../events/test_rows.dart';
import 'fake_sync_server.dart';

void main() {
  late AppDatabase db;
  late FakeSyncServer server;

  SyncEngine engine() =>
      SyncEngine(db, server.client(), userId: FakeSyncServer.userId);

  Future<EventRow> event(String id) async =>
      (db.select(db.events)..where((e) => e.id.equals(id))).getSingle();

  Future<int> pending() async => (await db.select(db.outbox).get()).length;

  setUp(() async {
    db = testDatabase();
    server = FakeSyncServer();
  });
  tearDown(() => db.close());

  /// A device that is linked and up to date.
  Future<SyncEngine> linked() async {
    final e = engine();
    await e.link(keepLocal: true);
    await e.sync();
    return e;
  }

  test('every local write is queued once until it is sent', () async {
    // The seeded calendar and categories are queued from the start.
    expect(await pending(), 9);
    await db
        .into(db.events)
        .insert(
          timedEvent(
            'e1',
            DateTime.utc(2026, 12, 3, 9),
            DateTime.utc(2026, 12, 3, 10),
          ),
        );
    await (db.update(db.events)..where((e) => e.id.equals('e1'))).write(
      EventsCompanion(
        title: const Value('Новое'),
        updatedAt: Value(DateTime.utc(2026, 12, 4)),
      ),
    );
    expect(await pending(), 10);

    // A device-local column is not a change.
    final calendar = await db.select(db.calendars).getSingle();
    await (db.update(db.calendars)..where((c) => c.id.equals(calendar.id)))
        .write(const CalendarsCompanion(isVisible: Value(false)));
    expect(await pending(), 10);
  });

  test('linking adopts the account defaults and uploads local data', () async {
    final localCalendar = (await db.select(db.calendars).getSingle()).id;
    await db
        .into(db.events)
        .insert(
          timedEvent(
            'e1',
            DateTime.utc(2026, 12, 3, 9),
            DateTime.utc(2026, 12, 3, 10),
          ).copyWith(calendarId: localCalendar),
        );
    final e = engine();
    expect(await e.hasLocalData(), isTrue);
    await e.link(keepLocal: true);
    await e.sync();

    final calendars = await db.select(db.calendars).get();
    expect(calendars.single.id, FakeSyncServer.defaultCalendarId);
    expect((await event('e1')).calendarId, FakeSyncServer.defaultCalendarId);
    expect((await event('e1')).isDirty, isFalse);
    expect((await db.select(db.categories).get()).map((c) => c.id), [
      for (var i = 0; i < 8; i++) 'server-category-$i',
    ]);
    expect(
      server.row('event', 'e1')!['calendarId'],
      FakeSyncServer.defaultCalendarId,
    );
    expect(
      server.rows.keys.where((k) => k.startsWith('calendar:')),
      hasLength(1),
    );
    expect(await pending(), 0);
    expect(await e.isLinked, isTrue);
  });

  test('replace drops local data for the account data', () async {
    await db
        .into(db.events)
        .insert(
          timedEvent(
            'local',
            DateTime.utc(2026, 12, 3, 9),
            DateTime.utc(2026, 12, 3, 10),
          ),
        );
    await engine().link(keepLocal: false);
    expect(await db.select(db.events).get(), isEmpty);
    expect(await pending(), 0);
    expect(
      (await db.select(db.calendars).getSingle()).id,
      FakeSyncServer.defaultCalendarId,
    );
  });

  test('offline changes are sent after a restart, once', () async {
    await linked();
    server.offline = true;
    await db
        .into(db.events)
        .insert(
          timedEvent(
            'e1',
            DateTime.utc(2026, 12, 3, 9),
            DateTime.utc(2026, 12, 3, 10),
          ).copyWith(calendarId: FakeSyncServer.defaultCalendarId),
        );
    await expectLater(engine().sync(), throwsA(isA<NetworkException>()));
    expect(await pending(), 1);

    // Back online with a fresh engine (app restart): the queue is in SQLite.
    server.offline = false;
    await engine().sync();
    expect(server.row('event', 'e1')!['version'], 1);
    expect((await event('e1')).version, 1);

    // Edit and delete, also queued.
    await (db.update(db.events)..where((e) => e.id.equals('e1'))).write(
      EventsCompanion(
        title: const Value('Изменено'),
        updatedAt: Value(DateTime.utc(2026, 12, 4)),
        isDirty: const Value(true),
      ),
    );
    await engine().sync();
    expect(server.row('event', 'e1')!['title'], 'Изменено');
    await (db.update(db.events)..where((e) => e.id.equals('e1'))).write(
      EventsCompanion(
        deletedAt: Value(DateTime.utc(2026, 12, 5)),
        updatedAt: Value(DateTime.utc(2026, 12, 5)),
        isDirty: const Value(true),
      ),
    );
    await engine().sync();
    expect(server.row('event', 'e1')!['deleted'], isTrue);
    expect(await pending(), 0);
  });

  test('a lost response is retried with the same mutation id', () async {
    await linked();
    await db
        .into(db.events)
        .insert(
          timedEvent(
            'e1',
            DateTime.utc(2026, 12, 3, 9),
            DateTime.utc(2026, 12, 3, 10),
          ).copyWith(calendarId: FakeSyncServer.defaultCalendarId),
        );
    server.loseNextResponse = true;
    await expectLater(engine().sync(), throwsA(isA<NetworkException>()));
    expect(server.row('event', 'e1')!['version'], 1); // applied on the server

    await engine().sync();
    expect(server.row('event', 'e1')!['version'], 1); // not applied twice
    expect((await event('e1')).isDirty, isFalse);
    expect(await pending(), 0);
  });

  test(
    'remote changes arrive; unsent local edits are not overwritten',
    () async {
      final e = await linked();
      server.create('event', {
        'id': 'remote',
        'calendarId': FakeSyncServer.defaultCalendarId,
        'title': 'С другого устройства',
        'startAt': '2026-12-10T09:00:00Z',
        'endAt': '2026-12-10T10:00:00Z',
        'timezoneId': 'UTC',
        'isAllDay': false,
        'reminders': [
          {'minutesBefore': 10, 'channel': 'PUSH_LOCAL', 'isEnabled': true},
        ],
      });
      await e.sync();
      expect((await event('remote')).title, 'С другого устройства');
      expect(await db.select(db.reminders).get(), hasLength(1));
      expect(await pending(), 0); // writing server rows queues nothing

      // Both sides edit the same version.
      server.offline = true;
      await (db.update(db.events)..where((x) => x.id.equals('remote'))).write(
        EventsCompanion(
          title: const Value('Моя версия'),
          updatedAt: Value(DateTime.utc(2026, 12, 4)),
          isDirty: const Value(true),
        ),
      );
      server.offline = false;
      server.edit('event', 'remote', {'title': 'Их версия'});
      await e.sync();

      expect((await event('remote')).title, 'Моя версия');
      final conflict = await db.select(db.syncConflicts).getSingle();
      expect(conflict.code, ConflictCodes.versionConflict);
      expect(server.row('event', 'remote')!['title'], 'Их версия');

      // Keep mine: sent again on top of the server version.
      await e.resolve(conflict, keepMine: true);
      await e.sync();
      expect(server.row('event', 'remote')!['title'], 'Моя версия');
      expect(await db.select(db.syncConflicts).get(), isEmpty);
      expect((await event('remote')).isDirty, isFalse);
    },
  );

  test('taking the server version replaces the local edit', () async {
    final e = await linked();
    server.create('task', {
      'id': 't1',
      'title': 'Купить молоко',
      'timezoneId': 'UTC',
      'priority': 'NORMAL',
      'dueHasTime': false,
    });
    await e.sync();
    await (db.update(db.tasks)..where((t) => t.id.equals('t1'))).write(
      TasksCompanion(
        title: const Value('Купить кефир'),
        updatedAt: Value(DateTime.utc(2026, 12, 4)),
        isDirty: const Value(true),
      ),
    );
    server.delete('task', 't1');
    await e.sync();
    final conflict = await db.select(db.syncConflicts).getSingle();
    expect(conflict.code, ConflictCodes.deletedOnServer);

    await e.resolve(conflict, keepMine: false);
    final task = await (db.select(
      db.tasks,
    )..where((t) => t.id.equals('t1'))).getSingle();
    expect(task.deletedAt, isNotNull);
    expect(await pending(), 0);
  });

  test(
    'a row deleted remotely while kept locally comes back as a copy',
    () async {
      final e = await linked();
      server.create('task', {
        'id': 't1',
        'title': 'Позвонить',
        'timezoneId': 'UTC',
        'priority': 'NORMAL',
        'dueHasTime': false,
      });
      await e.sync();
      await (db.update(db.tasks)..where((t) => t.id.equals('t1'))).write(
        TasksCompanion(
          title: const Value('Позвонить маме'),
          updatedAt: Value(DateTime.utc(2026, 12, 4)),
          isDirty: const Value(true),
        ),
      );
      server.delete('task', 't1');
      await e.sync();
      await e.resolve(
        await db.select(db.syncConflicts).getSingle(),
        keepMine: true,
      );
      await e.sync();

      final live = await (db.select(
        db.tasks,
      )..where((t) => t.deletedAt.isNull())).get();
      expect(live.single.title, 'Позвонить маме');
      expect(live.single.id, isNot('t1'));
      expect(server.row('task', live.single.id)!['title'], 'Позвонить маме');
    },
  );

  test('an instance excluded on two devices keeps one exclusion', () async {
    final e = await linked();
    server.create('event', {
      'id': 'series',
      'calendarId': FakeSyncServer.defaultCalendarId,
      'title': 'Йога',
      'startAt': '2026-12-07T17:00:00Z',
      'endAt': '2026-12-07T18:00:00Z',
      'timezoneId': 'UTC',
      'isAllDay': false,
      'recurrenceRule': 'FREQ=WEEKLY;COUNT=4',
    });
    await e.sync();
    server.create('exclusion', {
      'id': 'theirs',
      'seriesEventId': 'series',
      'originalInstanceKey': '2026-12-14T17:00:00.000Z',
    });
    await db
        .into(db.eventExclusions)
        .insert(
          EventExclusionsCompanion.insert(
            id: 'mine',
            seriesEventId: 'series',
            originalInstanceKey: '2026-12-14T17:00:00.000Z',
            createdAt: testNow,
            updatedAt: testNow,
          ),
        );
    await e.sync();
    final exclusions = await (db.select(
      db.eventExclusions,
    )..where((x) => x.deletedAt.isNull())).get();
    expect(exclusions.single.id, 'theirs');
    expect(await db.select(db.syncConflicts).get(), isEmpty);
  });
}
