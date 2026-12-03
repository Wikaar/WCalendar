import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../data/db/database.dart';
import '../domain/ics.dart';

/// Counts of one ICS import.
final class IcsImportSummary {
  const IcsImportSummary({
    required this.created,
    required this.updated,
    required this.skipped,
  });

  final int created;
  final int updated;
  final int skipped;
}

/// Imports parsed ICS events into a calendar and exports a calendar as ICS.
/// Imported rows are ordinary local changes: they are synced like any edit.
final class IcsRepository {
  IcsRepository(this._db, {required this.clock});

  final AppDatabase _db;
  final DateTime Function() clock;
  static const _uuid = Uuid();

  /// Ids derive from the calendar and the event UID, so importing the same
  /// file again updates the events instead of duplicating them.
  static String eventIdFor(String calendarId, String uid, [String? key]) =>
      _uuid.v5(
        Namespace.url.value,
        'wcalendar:ics:$calendarId:$uid${key == null ? '' : ':$key'}',
      );

  Future<IcsImportSummary> import(IcsParseResult parsed, String calendarId) =>
      _db.transaction(() async {
        final now = clock().toUtc();
        var created = 0;
        var updated = 0;
        var skipped = 0;
        final masters = <String, EventRow>{};

        Future<bool> write(IcsEvent e, String id, {EventRow? master}) async {
          final old = await (_db.select(
            _db.events,
          )..where((x) => x.id.equals(id))).getSingleOrNull();
          final row = EventsCompanion(
            id: Value(id),
            calendarId: Value(calendarId),
            title: Value(e.title),
            description: Value(e.description),
            location: Value(e.location),
            url: Value(e.url),
            startAtUtc: Value(e.startUtc),
            endAtUtc: Value(e.endUtc),
            startDate: Value(e.startDate),
            endDateExclusive: Value(e.endDateExclusive),
            timezoneId: Value(e.timezoneId),
            isAllDay: Value(e.isAllDay),
            recurrenceRule: Value(master == null ? e.rule : null),
            seriesEventId: Value(master?.id),
            originalInstanceKey: Value(master == null ? null : e.recurrenceKey),
            status: Value(e.status),
            visibility: Value(e.isPrivate ? 'PRIVATE' : 'DEFAULT'),
            updatedAt: Value(now),
            deletedAt: const Value(null),
            isDirty: const Value(true),
          );
          if (old == null) {
            await _db
                .into(_db.events)
                .insert(
                  row.copyWith(createdAt: Value(now), version: const Value(0)),
                );
            created++;
          } else {
            await (_db.update(
              _db.events,
            )..where((x) => x.id.equals(id))).write(row);
            updated++;
          }
          await (_db.delete(
            _db.reminders,
          )..where((r) => r.eventId.equals(id))).go();
          for (final m in e.reminderMinutes) {
            await _db
                .into(_db.reminders)
                .insert(
                  RemindersCompanion.insert(
                    id: _uuid.v4(),
                    eventId: id,
                    minutesBefore: m,
                  ),
                );
          }
          return true;
        }

        for (final e in parsed.events.where((e) => e.recurrenceKey == null)) {
          final id = eventIdFor(calendarId, e.uid);
          await write(e, id);
          final row = await (_db.select(
            _db.events,
          )..where((x) => x.id.equals(id))).getSingle();
          masters[e.uid] = row;
          for (final key in e.exdateKeys) {
            await _exclude(id, key, now);
          }
        }

        for (final e in parsed.events.where((e) => e.recurrenceKey != null)) {
          final master = masters[e.uid];
          if (master == null || master.recurrenceRule == null) {
            skipped++;
            continue;
          }
          final key = e.recurrenceKey!;
          final id = eventIdFor(calendarId, e.uid, key);
          if (e.cancelled) {
            await _exclude(master.id, key, now);
            continue;
          }
          // Another live override of this instance (e.g. edited in the app).
          final other =
              await (_db.select(_db.events)..where(
                    (x) =>
                        x.seriesEventId.equals(master.id) &
                        x.originalInstanceKey.equals(key) &
                        x.deletedAt.isNull() &
                        x.id.equals(id).not(),
                  ))
                  .get();
          if (other.isNotEmpty) {
            skipped++;
            continue;
          }
          await write(e, id, master: master);
        }
        return IcsImportSummary(
          created: created,
          updated: updated,
          skipped: skipped + parsed.errors.length,
        );
      });

  Future<void> _exclude(String seriesId, String key, DateTime now) async {
    final live =
        await (_db.select(_db.eventExclusions)..where(
              (x) =>
                  x.seriesEventId.equals(seriesId) &
                  x.originalInstanceKey.equals(key) &
                  x.deletedAt.isNull(),
            ))
            .get();
    if (live.isNotEmpty) return;
    await _db
        .into(_db.eventExclusions)
        .insert(
          EventExclusionsCompanion.insert(
            id: _uuid.v4(),
            seriesEventId: seriesId,
            originalInstanceKey: key,
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  /// All live events of [calendarId] as an iCalendar file.
  Future<String> export(String calendarId) async {
    final calendar = await (_db.select(
      _db.calendars,
    )..where((c) => c.id.equals(calendarId))).getSingle();
    final events =
        await (_db.select(_db.events)..where(
              (e) => e.calendarId.equals(calendarId) & e.deletedAt.isNull(),
            ))
            .get();
    final ids = events.map((e) => e.id).toList();
    final exclusions = await (_db.select(
      _db.eventExclusions,
    )..where((x) => x.seriesEventId.isIn(ids) & x.deletedAt.isNull())).get();
    final reminders = await (_db.select(
      _db.reminders,
    )..where((r) => r.eventId.isIn(ids))).get();
    final byId = {for (final e in events) e.id: e};

    IcsOutEvent out(EventRow e) {
      final master = e.seriesEventId == null ? null : byId[e.seriesEventId];
      return IcsOutEvent(
        uid: master?.id ?? e.id,
        recurrenceKey: master == null ? null : e.originalInstanceKey,
        title: e.title,
        description: e.description,
        location: e.location,
        url: e.url,
        isAllDay: e.isAllDay,
        startUtc: e.startAtUtc,
        endUtc: e.endAtUtc,
        startDate: e.startDate,
        endDateExclusive: e.endDateExclusive,
        timezoneId: e.timezoneId,
        rule: e.recurrenceRule,
        exdateKeys: [
          for (final x in exclusions)
            if (x.seriesEventId == e.id) x.originalInstanceKey,
        ]..sort(),
        status: e.status,
        isPrivate: e.visibility == 'PRIVATE',
        reminderMinutes: [
          for (final r in reminders)
            if (r.eventId == e.id && r.isEnabled) r.minutesBefore,
        ],
        updatedAt: e.updatedAt,
      );
    }

    // Overrides whose series is gone are exported as plain events.
    final sorted = [...events]
      ..sort(
        (a, b) =>
            (a.seriesEventId == null ? 0 : 1) -
            (b.seriesEventId == null ? 0 : 1),
      );
    return writeIcs(
      calendarName: calendar.name,
      events: [
        for (final e in sorted)
          if (e.seriesEventId == null || byId.containsKey(e.seriesEventId))
            out(e)
          else
            out(e.copyWith(seriesEventId: const Value(null))),
      ],
      now: clock(),
    );
  }
}
