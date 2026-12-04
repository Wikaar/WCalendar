import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../../data/db/database.dart';
import '../application/sync_backend.dart';
import '../application/sync_engine.dart' show ConflictCodes, SyncKeys;
import '../data/api_client.dart';
import '../data/entity_codec.dart';
import 'google_api.dart';
import 'google_links.dart';
import 'google_mapping.dart';

enum _Outcome {
  /// Sent (or nothing to send): the row matches Google.
  done,

  /// Depends on something not sent yet (its calendar, its series): later.
  wait,

  /// Became a [SyncConflicts] row; the local row stays as the user left it.
  conflict,
}

/// A Google calendar as the sync sees it.
final class GoogleCalendarInfo {
  const GoogleCalendarInfo({
    required this.googleId,
    required this.localId,
    required this.zone,
    required this.defaultReminders,
  });

  final String googleId;
  final String localId;
  final String zone;
  final List<int> defaultReminders;
}

/// Syncs the local database with the user's Google Calendar instead of a
/// WCalendar server (docs/DECISIONS.md D19). The outbox and the conflict
/// list work as with [SyncEngine]:
///
/// * **push** walks the outbox in order and changes Google with PATCH only
///   (never PUT, so attendees, conferencing and other Google fields stay),
///   `If-Match` detects concurrent edits; categories and tasks stay on the
///   device;
/// * **pull** reads each calendar with `syncToken` (a full reload when Google
///   answers 410) and writes only rows that really changed — every write
///   would otherwise start another sync;
/// * unsent local changes win until they are sent or become a conflict.
final class GoogleSyncEngine implements SyncBackend {
  GoogleSyncEngine(
    this._db,
    this._api, {
    required this.accountId,
    required this.timeZone,
    DateTime Function()? clock,
  }) : _codec = EntityCodec(_db),
       _links = GoogleLinks(_db),
       _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final GoogleApi _api;
  final EntityCodec _codec;
  final GoogleLinks _links;
  final DateTime Function() _clock;

  /// `google:<sub>`: whose data the device holds ([SyncKeys.account]).
  final String accountId;

  /// Zone of calendars created on this device.
  final String timeZone;

  static const tokenPrefix = 'google.syncToken:';
  static const _uuid = Uuid();
  static const _linkType = SyncTypes.event;

  // ------------------------------------------------------------------ meta

  @override
  Future<String?> meta(String key) => readSyncMeta(_db, key);

  Future<void> setMeta(String key, String? value) =>
      writeSyncMeta(_db, key, value);

  @override
  Future<void> sync({DateTime? now}) async {
    await _links.ensure();
    final calendars = await pullCalendars();
    await push();
    for (final calendar in calendars) {
      await _pullEvents(calendar);
    }
    await setMeta(
      SyncKeys.lastSyncAt,
      (now ?? _clock()).toUtc().toIso8601String(),
    );
  }

  // ------------------------------------------------------------------ calendars

  Future<List<Json>> _calendarList() async {
    final entries = <Json>[];
    String? page;
    do {
      final r =
          await _api.get(
                ['users', 'me', 'calendarList'],
                query: {
                  'showHidden': 'true',
                  'maxResults': '250',
                  'pageToken': ?page,
                },
              )
              as Json;
      entries.addAll(((r['items'] as List?) ?? const []).cast<Json>());
      page = r['nextPageToken'] as String?;
    } while (page != null);
    return entries;
  }

  static String? _role(Object? accessRole) => switch (accessRole) {
    'owner' => 'OWNER',
    'writer' => 'EDITOR',
    'reader' => 'VIEWER',
    _ => null, // freeBusyReader: no event details to show
  };

  /// Applies the calendar list; returns the calendars to read events from.
  Future<List<GoogleCalendarInfo>> pullCalendars() async {
    final entries = await _calendarList();
    final now = _clock().toUtc();
    final infos = <GoogleCalendarInfo>[];
    await _db.transaction(() async {
      final seen = <String>{};
      for (final e in entries) {
        final role = _role(e['accessRole']);
        if (role == null || e['deleted'] == true) continue;
        final googleId = e['id']! as String;
        seen.add(googleId);
        final link = await _links.byGoogle(
          SyncTypes.calendar,
          googleId,
          googleId,
        );
        final localId =
            link?.localId ?? localIdForGoogle('calendar', googleId);
        if (link == null) {
          await _links.put(
            GoogleLink(
              entityType: SyncTypes.calendar,
              localId: localId,
              googleId: googleId,
              calendarId: googleId,
            ),
          );
        }
        final zone = e['timeZone'] as String?;
        infos.add(
          GoogleCalendarInfo(
            googleId: googleId,
            localId: localId,
            zone: zone != null && zone.isNotEmpty ? zone : timeZone,
            defaultReminders: [
              for (final r in (e['defaultReminders'] as List?) ?? const [])
                if (r is Map && r['method'] == 'popup')
                  (r['minutes'] as num).toInt(),
            ],
          ),
        );

        final existing = await (_db.select(
          _db.calendars,
        )..where((c) => c.id.equals(localId))).getSingleOrNull();
        if (existing != null && existing.isDirty) continue;
        final primary = e['primary'] == true;
        // The primary calendar is named after the account's email in the
        // API; keep the local name unless one was set in Google.
        final name =
            e['summaryOverride'] as String? ??
            (primary && existing != null
                ? existing.name
                : e['summary'] as String? ?? '');
        final row = CalendarRow(
          id: localId,
          name: name,
          description: e['description'] as String?,
          colorHex:
              normalizeHex(e['backgroundColor'] as String?) ??
              existing?.colorHex ??
              '#2878F0',
          isDefault: primary,
          isArchived: existing?.isArchived ?? false,
          role: role,
          isVisible: existing?.isVisible ?? true,
          sortOrder: existing?.sortOrder ?? await _nextCalendarOrder(),
          createdAt: existing?.createdAt ?? now,
          updatedAt: existing?.updatedAt ?? now,
          version: 1,
          deletedAt: null,
          isDirty: false,
        );
        if (existing != null &&
            mapEquals(existing.toJson(), row.toJson())) {
          continue;
        }
        await _db
            .into(_db.calendars)
            .insertOnConflictUpdate(
              row.copyWith(updatedAt: now).toCompanion(false),
            );
      }
      // Calendars removed in Google (or access ended).
      for (final link in await _links.all(SyncTypes.calendar)) {
        if (seen.contains(link.googleId)) continue;
        final local = await _codec.row(SyncTypes.calendar, link.localId);
        if (local != null && local.isDirty && local.deletedAt != null) {
          continue; // deleted here, push removes it in Google
        }
        await _purgeCalendar(link);
      }
    });
    return infos;
  }

  Future<void> _purgeCalendar(GoogleLink calendar) async {
    final events = await (_db.select(
      _db.events,
    )..where((e) => e.calendarId.equals(calendar.localId))).get();
    for (final e in events) {
      final exclusions = await (_db.select(
        _db.eventExclusions,
      )..where((x) => x.seriesEventId.equals(e.id))).get();
      for (final x in exclusions) {
        await _forget(SyncTypes.exclusion, x.id);
      }
      await _forget(SyncTypes.event, e.id);
      await _links.remove(SyncTypes.event, e.id);
    }
    await _forget(SyncTypes.calendar, calendar.localId);
    await _links.remove(SyncTypes.calendar, calendar.localId);
    await setMeta('$tokenPrefix${calendar.googleId}', null);
  }

  Future<void> _forget(String type, String id) async {
    await _dropEntries(type, id);
    await _clearConflict(type, id);
    final row = await _codec.row(type, id);
    if (row != null && (row.deletedAt == null || row.isDirty)) {
      await _codec.putDeleted(type, id);
    }
  }

  // ------------------------------------------------------------------ push

  /// Sends queued local changes, oldest first; each entity once per call.
  Future<void> push() async {
    final handled = <String>{};
    while (true) {
      final entries = await (_db.select(
        _db.outbox,
      )..orderBy([(o) => OrderingTerm(expression: o.seq)])).get();
      final entry = entries
          .where((e) => !handled.contains('${e.entityType}:${e.entityId}'))
          .firstOrNull;
      if (entry == null) return;
      final type = entry.entityType;
      final id = entry.entityId;
      handled.add('$type:$id');
      // An edit made while this is on the way gets a new entry (the
      // trigger only coalesces into entries without a mutation id).
      await _db.customUpdate(
        "UPDATE outbox SET mutation_id = 'google' "
        'WHERE entity_type = ? AND entity_id = ?',
        variables: [Variable(type), Variable(id)],
        updates: {_db.outbox},
      );
      final outcome = await _pushOne(type, id);
      switch (outcome) {
        case _Outcome.done:
          await _db.customUpdate(
            "DELETE FROM outbox WHERE mutation_id = 'google' "
            'AND entity_type = ? AND entity_id = ?',
            variables: [Variable(type), Variable(id)],
            updates: {_db.outbox},
          );
          final row = await _codec.row(type, id);
          if (row != null && row.isDirty && !await _hasEntries(type, id)) {
            final synced =
                type != SyncTypes.category && type != SyncTypes.task;
            await _codec.setClean(type, id, version: synced ? 1 : null);
          }
        case _Outcome.conflict:
          await _dropEntries(type, id);
        case _Outcome.wait:
          break;
      }
    }
  }

  Future<_Outcome> _pushOne(String type, String id) async {
    final row = await _codec.row(type, id);
    if (row == null) return _Outcome.done;
    try {
      return switch (row.data) {
        final CalendarRow c => await _pushCalendar(c),
        final EventRow e => await _pushEvent(e),
        final ExclusionRow x => await _pushExclusion(x),
        // Categories and tasks stay on this device in Google mode.
        _ => _Outcome.done,
      };
    } on ApiException catch (e) {
      if (e.status == 404 || e.status == 410) {
        await _storeConflict(type, id, ConflictCodes.deletedOnServer, null);
        return _Outcome.conflict;
      }
      if (e.status == 400 || e.status == 403) {
        await _storeConflict(type, id, e.code, null);
        return _Outcome.conflict;
      }
      rethrow; // 401, 429, 5xx: try again later
    }
  }

  Future<_Outcome> _pushCalendar(CalendarRow c) async {
    final link = await _links.byLocal(SyncTypes.calendar, c.id);
    if (c.deletedAt != null) {
      if (link == null) return _Outcome.done;
      await _deleteIfPresent(
        c.role == 'OWNER' && !c.isDefault
            ? ['calendars', link.googleId]
            : ['users', 'me', 'calendarList', link.googleId],
      );
      await _links.remove(SyncTypes.calendar, c.id);
      await setMeta('$tokenPrefix${link.googleId}', null);
      return _Outcome.done;
    }
    final colors = {
      'backgroundColor': c.colorHex.toLowerCase(),
      'foregroundColor': '#ffffff',
    };
    if (link == null) {
      final created =
          await _api.post(
                ['calendars'],
                body: {
                  'summary': c.name,
                  'description': ?c.description,
                  'timeZone': timeZone,
                },
              )
              as Json;
      final googleId = created['id']! as String;
      await _links.put(
        GoogleLink(
          entityType: SyncTypes.calendar,
          localId: c.id,
          googleId: googleId,
          calendarId: googleId,
        ),
      );
      await _db.customUpdate(
        "UPDATE calendars SET role = 'OWNER' WHERE id = ?",
        variables: [Variable(c.id)],
        updates: {_db.calendars},
      );
      await _api.patch(
        ['users', 'me', 'calendarList', googleId],
        query: {'colorRgbFormat': 'true'},
        body: colors,
      );
      return _Outcome.done;
    }
    final owner = c.role == 'OWNER' && !c.isDefault;
    if (owner) {
      await _api.patch(
        ['calendars', link.googleId],
        body: {'summary': c.name, 'description': c.description},
      );
    }
    await _api.patch(
      ['users', 'me', 'calendarList', link.googleId],
      query: {'colorRgbFormat': 'true'},
      body: {...colors, if (!owner) 'summaryOverride': c.name},
    );
    return _Outcome.done;
  }

  Future<_Outcome> _pushEvent(EventRow e) async {
    final link = await _links.byLocal(_linkType, e.id);
    if (e.deletedAt != null) {
      if (link == null) return _Outcome.done;
      await _deleteIfPresent([
        'calendars',
        link.calendarId,
        'events',
        link.googleId,
      ]);
      await _links.remove(_linkType, e.id);
      return _Outcome.done;
    }
    final calendar = await _links.byLocal(SyncTypes.calendar, e.calendarId);
    if (calendar == null) return _Outcome.wait;
    final reminders = await (_db.select(
      _db.reminders,
    )..where((r) => r.eventId.equals(e.id))).get();

    if (e.seriesEventId != null) {
      // A changed instance: PATCH Google's instance of the series.
      final master = await _links.byLocal(_linkType, e.seriesEventId!);
      if (master == null) return _Outcome.wait;
      if (master.unsupportedRecurrence) return _Outcome.done;
      final googleId =
          link?.googleId ??
          googleInstanceId(master.googleId, e.originalInstanceKey!);
      final result = await _patchEvent(
        e.id,
        master.calendarId,
        googleId,
        eventToGoogle(event: e, reminders: reminders, includeRecurrence: false),
        ifMatch: link?.etag,
      );
      if (result == null) return _Outcome.conflict;
      await _links.put(
        GoogleLink(
          entityType: _linkType,
          localId: e.id,
          googleId: googleId,
          calendarId: master.calendarId,
          etag: result['etag'] as String?,
        ),
      );
      return _Outcome.done;
    }

    final exclusions = await (_db.select(
      _db.eventExclusions,
    )..where((x) => x.seriesEventId.equals(e.id) & x.deletedAt.isNull())).get();
    final body = eventToGoogle(
      event: e,
      reminders: reminders,
      exclusionKeys: [for (final x in exclusions) x.originalInstanceKey],
      includeRecurrence: !(link?.unsupportedRecurrence ?? false),
    );

    if (link == null) {
      // The id comes from the client, so another device finds the same
      // local id, and a retried insert cannot create a duplicate.
      final googleId = googleIdForLocal(e.id);
      Json result;
      try {
        result =
            await _api.post(
                  ['calendars', calendar.googleId, 'events'],
                  body: withoutNulls({...body, 'id': googleId}),
                )
                as Json;
      } on ApiException catch (x) {
        if (x.status != 409) rethrow;
        result =
            await _api.patch(
                  ['calendars', calendar.googleId, 'events', googleId],
                  body: body,
                )
                as Json;
      }
      await _links.put(
        GoogleLink(
          entityType: _linkType,
          localId: e.id,
          googleId: googleId,
          calendarId: calendar.googleId,
          etag: result['etag'] as String?,
        ),
      );
      return _Outcome.done;
    }

    var current = link;
    if (link.calendarId != calendar.googleId) {
      final moved =
          await _api.post(
                ['calendars', link.calendarId, 'events', link.googleId, 'move'],
                query: {'destination': calendar.googleId},
              )
              as Json;
      current = link.copyWith(
        calendarId: calendar.googleId,
        etag: moved['etag'] as String?,
      );
      await _links.put(current);
      for (final instance in await _links.all(
        _linkType,
        calendarId: link.calendarId,
      )) {
        if (instance.googleId.startsWith('${link.googleId}_')) {
          await _links.put(instance.copyWith(calendarId: calendar.googleId));
        }
      }
    }
    final result = await _patchEvent(
      e.id,
      current.calendarId,
      current.googleId,
      body,
      ifMatch: current.etag,
    );
    if (result == null) return _Outcome.conflict;
    await _links.put(current.copyWith(etag: result['etag'] as String?));
    return _Outcome.done;
  }

  /// PATCH with `If-Match`; on 412 (changed in Google meanwhile) stores a
  /// conflict with Google's version and returns null.
  Future<Json?> _patchEvent(
    String localId,
    String calendarId,
    String googleId,
    Json body, {
    String? ifMatch,
  }) async {
    final path = ['calendars', calendarId, 'events', googleId];
    try {
      return await _api.patch(path, body: body, ifMatch: ifMatch) as Json;
    } on ApiException catch (e) {
      if (e.status != 412) rethrow;
    }
    Json? current;
    try {
      current = await _api.get(path) as Json;
    } on ApiException catch (e) {
      if (e.status != 404 && e.status != 410) rethrow;
    }
    final deleted = current == null || current['status'] == 'cancelled';
    await _storeConflict(
      _linkType,
      localId,
      deleted ? ConflictCodes.deletedOnServer : ConflictCodes.versionConflict,
      deleted
          ? null
          : {
              'title': current['summary'] as String? ?? '',
              'etag': current['etag'],
            },
    );
    return null;
  }

  /// An exclusion changes the series' EXDATE list in Google.
  Future<_Outcome> _pushExclusion(ExclusionRow x) async {
    final master = await _links.byLocal(_linkType, x.seriesEventId);
    // Not sent yet: the series' insert carries its exclusions.
    if (master == null || master.unsupportedRecurrence) return _Outcome.done;
    final series = await (_db.select(
      _db.events,
    )..where((e) => e.id.equals(x.seriesEventId))).getSingleOrNull();
    if (series == null ||
        series.deletedAt != null ||
        series.isDirty ||
        series.recurrenceRule == null) {
      return _Outcome.done; // the series' own change sends its recurrence
    }
    final exclusions = await (_db.select(
      _db.eventExclusions,
    )..where((e) => e.seriesEventId.equals(series.id) & e.deletedAt.isNull())).get();
    final body = eventToGoogle(
      event: series,
      reminders: const [],
      exclusionKeys: [for (final e in exclusions) e.originalInstanceKey],
    );
    try {
      final result =
          await _api.patch(
                ['calendars', master.calendarId, 'events', master.googleId],
                body: {'recurrence': body['recurrence']},
              )
              as Json;
      await _links.put(master.copyWith(etag: result['etag'] as String?));
    } on ApiException catch (e) {
      if (e.status != 404 && e.status != 410) rethrow;
    }
    return _Outcome.done;
  }

  Future<void> _deleteIfPresent(List<String> path) async {
    try {
      await _api.delete(path);
    } on ApiException catch (e) {
      if (e.status != 404 && e.status != 410) rethrow;
    }
  }

  // ------------------------------------------------------------------ pull

  Future<void> _pullEvents(GoogleCalendarInfo calendar) async {
    final key = '$tokenPrefix${calendar.googleId}';
    var token = await meta(key);
    final items = <Json>[];
    String? nextToken;
    while (true) {
      items.clear();
      try {
        String? page;
        do {
          final r =
              await _api.get(
                    ['calendars', calendar.googleId, 'events'],
                    query: {
                      'showDeleted': 'true',
                      'maxResults': '250',
                      'syncToken': ?token,
                      'pageToken': ?page,
                    },
                  )
                  as Json;
          items.addAll(((r['items'] as List?) ?? const []).cast<Json>());
          page = r['nextPageToken'] as String?;
          nextToken = r['nextSyncToken'] as String? ?? nextToken;
        } while (page != null);
        break;
      } on ApiException catch (e) {
        if (e.status == 410 && token != null) {
          token = null; // token expired: read everything again
          continue;
        }
        if (e.status == 403 || e.status == 404) {
          debugPrint('Skipping calendar ${calendar.googleId}: $e');
          return;
        }
        rethrow;
      }
    }
    final full = token == null;
    // Series before their instances.
    final ordered = [
      ...items.where((g) => g['recurringEventId'] == null),
      ...items.where((g) => g['recurringEventId'] != null),
    ];
    await _db.transaction(() async {
      final seen = <String>{};
      final excluded = <String, Set<String>>{};
      for (final g in ordered) {
        await _applyEvent(g, calendar, seen, excluded);
      }
      if (full) await _removeStale(calendar, seen, excluded);
      if (nextToken != null) await setMeta(key, nextToken);
    });
  }

  Future<void> _applyEvent(
    Json g,
    GoogleCalendarInfo calendar,
    Set<String> seen,
    Map<String, Set<String>> excluded,
  ) async {
    final f = eventFromGoogle(
      g,
      calendarZone: calendar.zone,
      defaultReminders: calendar.defaultReminders,
    );
    seen.add(f.googleId);
    final link = await _links.byGoogle(
      _linkType,
      calendar.googleId,
      f.googleId,
    );
    final now = _clock().toUtc();

    if (f.isInstance) {
      final master = await _links.byGoogle(
        _linkType,
        calendar.googleId,
        f.recurringEventId!,
      );
      final key = f.originalInstanceKey;
      if (master == null || key == null || master.unsupportedRecurrence) {
        return;
      }
      if (f.cancelled) {
        excluded.putIfAbsent(master.localId, () => {}).add(key);
        await _ensureExclusion(master.localId, key, now);
        if (link != null) {
          await _deleteIfClean(link.localId);
          await _links.remove(_linkType, link.localId);
        }
        return;
      }
      final existing = link != null
          ? await _event(link.localId)
          : await (_db.select(_db.events)..where(
                  (e) =>
                      e.seriesEventId.equals(master.localId) &
                      e.originalInstanceKey.equals(key) &
                      e.deletedAt.isNull(),
                ))
                .getSingleOrNull();
      if (existing != null && existing.isDirty) return;
      final localId =
          link?.localId ??
          existing?.id ??
          localIdForGoogle(calendar.googleId, f.googleId);
      if (!_unchanged(link, f, existing)) {
        await _write(
          f.toRow(
            id: localId,
            calendarId: calendar.localId,
            seriesEventId: master.localId,
            now: now,
          ),
          f.reminderMinutes,
          existing,
        );
      }
      await _links.put(
        GoogleLink(
          entityType: _linkType,
          localId: localId,
          googleId: f.googleId,
          calendarId: calendar.googleId,
          etag: f.etag,
        ),
      );
      await _removeExclusion(master.localId, key);
      return;
    }

    if (f.cancelled) {
      if (link == null) return;
      final existing = await _event(link.localId);
      if (existing != null && existing.isDirty) return;
      await _deleteIfClean(link.localId);
      for (final override in await (_db.select(
        _db.events,
      )..where((e) => e.seriesEventId.equals(link.localId))).get()) {
        await _deleteIfClean(override.id);
        await _links.remove(_linkType, override.id);
      }
      await _links.remove(_linkType, link.localId);
      return;
    }

    var localId = link?.localId;
    if (localId == null) {
      localId = localIdForGoogle(calendar.googleId, f.googleId);
      // The same event in another calendar (an invitation's copy).
      if (await _links.byLocal(_linkType, localId) != null) {
        localId = localIdForGoogle(
          calendar.googleId,
          f.googleId,
          derived: true,
        );
      }
    }
    final existing = await _event(localId);
    if (existing != null && existing.isDirty) return;
    if (!_unchanged(link, f, existing)) {
      await _write(
        f.toRow(id: localId, calendarId: calendar.localId, now: now),
        f.reminderMinutes,
        existing,
      );
    }
    await _links.put(
      GoogleLink(
        entityType: _linkType,
        localId: localId,
        googleId: f.googleId,
        calendarId: calendar.googleId,
        etag: f.etag,
        flags: f.unsupportedRecurrence
            ? GoogleLinkFlags.unsupportedRecurrence
            : 0,
      ),
    );
    final keys = excluded.putIfAbsent(localId, () => {});
    for (final key in f.exclusionKeys) {
      keys.add(key);
      await _ensureExclusion(localId, key, now);
    }
  }

  /// The local row already shows this Google version.
  static bool _unchanged(
    GoogleLink? link,
    GoogleEventFields f,
    EventRow? existing,
  ) =>
      existing != null &&
      existing.deletedAt == null &&
      link?.etag != null &&
      link!.etag == f.etag;

  Future<EventRow?> _event(String id) => (_db.select(
    _db.events,
  )..where((e) => e.id.equals(id))).getSingleOrNull();

  /// Writes [row] and its reminders unless they already match: every write
  /// to a synced table starts another sync.
  Future<void> _write(EventRow row, List<int> minutes, EventRow? existing) async {
    final reminders = await (_db.select(
      _db.reminders,
    )..where((r) => r.eventId.equals(row.id))).get();
    final current = ([
      for (final r in reminders)
        if (r.isEnabled) r.minutesBefore,
    ]..sort()).take(5).toList();
    final sameReminders = listEquals(current, minutes);
    // Compared as JSON (instants as milliseconds): rows read back from
    // SQLite carry local DateTimes, which never equal UTC ones.
    final sameRow =
        existing != null &&
        mapEquals(
          existing
              .copyWith(createdAt: row.createdAt, updatedAt: row.updatedAt)
              .toJson(),
          row.toJson(),
        );
    if (sameRow && sameReminders) return;
    if (!sameRow) {
      await _db.into(_db.events).insertOnConflictUpdate(row.toCompanion(false));
    }
    if (!sameReminders) {
      await (_db.delete(
        _db.reminders,
      )..where((r) => r.eventId.equals(row.id))).go();
      for (final m in minutes) {
        await _db
            .into(_db.reminders)
            .insert(
              RemindersCompanion.insert(
                id: _uuid.v4(),
                eventId: row.id,
                minutesBefore: m,
              ),
            );
      }
    }
  }

  Future<void> _deleteIfClean(String id) async {
    final row = await _event(id);
    if (row == null || row.isDirty || row.deletedAt != null) return;
    await _codec.putDeleted(SyncTypes.event, id, version: 1);
  }

  Future<void> _ensureExclusion(String seriesId, String key, DateTime now) async {
    final rows = await (_db.select(_db.eventExclusions)..where(
          (x) =>
              x.seriesEventId.equals(seriesId) &
              x.originalInstanceKey.equals(key),
        ))
        .get();
    if (rows.any((x) => x.deletedAt == null || x.isDirty)) return;
    await _db
        .into(_db.eventExclusions)
        .insertOnConflictUpdate(
          ExclusionRow(
            id: rows.firstOrNull?.id ?? exclusionIdFor(seriesId, key),
            seriesEventId: seriesId,
            originalInstanceKey: key,
            createdAt: now,
            updatedAt: now,
            version: 1,
            deletedAt: null,
            isDirty: false,
          ).toCompanion(false),
        );
  }

  Future<void> _removeExclusion(String seriesId, String key) async {
    final rows = await (_db.select(_db.eventExclusions)..where(
          (x) =>
              x.seriesEventId.equals(seriesId) &
              x.originalInstanceKey.equals(key) &
              x.deletedAt.isNull() &
              x.isDirty.equals(false),
        ))
        .get();
    for (final x in rows) {
      await _codec.putDeleted(SyncTypes.exclusion, x.id, version: 1);
    }
  }

  /// After a full read: rows Google no longer has go (unless changed here).
  Future<void> _removeStale(
    GoogleCalendarInfo calendar,
    Set<String> seen,
    Map<String, Set<String>> excluded,
  ) async {
    for (final link in await _links.all(
      _linkType,
      calendarId: calendar.googleId,
    )) {
      if (seen.contains(link.googleId)) continue;
      final row = await _event(link.localId);
      if (row != null && row.isDirty) continue;
      await _deleteIfClean(link.localId);
      await _links.remove(_linkType, link.localId);
    }
    for (final MapEntry(key: seriesId, value: keys) in excluded.entries) {
      final rows = await (_db.select(_db.eventExclusions)..where(
            (x) =>
                x.seriesEventId.equals(seriesId) &
                x.deletedAt.isNull() &
                x.isDirty.equals(false),
          ))
          .get();
      for (final x in rows) {
        if (!keys.contains(x.originalInstanceKey)) {
          await _codec.putDeleted(SyncTypes.exclusion, x.id, version: 1);
        }
      }
    }
  }

  // ------------------------------------------------------------------ linking

  @override
  Future<bool> hasLocalData() => deviceHasOwnData(_db);

  /// [keepLocal]: everything on the device is uploaded and its default
  /// calendar becomes the primary Google calendar. Otherwise the device
  /// starts fresh (new default categories, the default calendar linked to
  /// the primary one) and gets the events from Google.
  @override
  Future<void> link({required bool keepLocal}) async {
    // Ask Google first: if that fails, nothing local has changed.
    final list = await _calendarList();
    final primary = list
        .where((e) => e['primary'] == true)
        .map((e) => e['id']! as String)
        .firstOrNull;
    await _db.transaction(() async {
      if (!keepLocal) {
        await clearLocalData(_db);
        final seed = _db.seed;
        if (seed != null) await seed.apply(_db);
      }
      await _links.ensure();
      if (primary != null) {
        final local =
            await (_db.select(_db.calendars)..where(
                  (c) =>
                      c.isDefault & c.deletedAt.isNull() & c.version.equals(0),
                ))
                .get();
        if (local.isNotEmpty) {
          final id = local.first.id;
          await _links.put(
            GoogleLink(
              entityType: SyncTypes.calendar,
              localId: id,
              googleId: primary,
              calendarId: primary,
            ),
          );
          await _db.customUpdate(
            "UPDATE calendars SET version = 1, is_dirty = 0, role = 'OWNER' "
            'WHERE id = ?',
            variables: [Variable(id)],
            updates: {_db.calendars},
          );
          await _dropEntries(SyncTypes.calendar, id);
        }
      }
      if (keepLocal) await enqueueUnsyncedRows(_db);
      await setMeta(SyncKeys.account, accountId);
    });
  }

  // ------------------------------------------------------------------ conflicts

  @override
  Future<void> resolve(
    SyncConflictRow conflict, {
    required bool keepMine,
  }) => _db.transaction(() async {
    await _links.ensure();
    final type = conflict.entityType;
    final id = conflict.entityId;
    final server = conflict.serverJson == null
        ? null
        : decodeJson(conflict.serverJson!);
    await _clearConflict(type, id);
    final local = await _codec.row(type, id);
    if (local == null) return;
    final link = await _links.byLocal(type, id);
    if (keepMine) {
      if (conflict.code == ConflictCodes.versionConflict) {
        // Send again on top of Google's version.
        if (link != null) {
          await _links.put(link.copyWith(etag: server?['etag'] as String?));
        }
        await _enqueue(type, id);
      } else if (conflict.code == ConflictCodes.deletedOnServer &&
          local.deletedAt == null) {
        // Insert again with the same id (Google restores it).
        await _links.remove(type, id);
        await _enqueue(type, id);
      }
      return;
    }
    await _dropEntries(type, id);
    if (conflict.code == ConflictCodes.deletedOnServer ||
        (link == null && local.version == 0)) {
      await _codec.putDeleted(type, id);
      await _links.remove(type, id);
      return;
    }
    // Take Google's version: the next sync reads the calendar again.
    await _codec.setClean(type, id);
    if (link != null) {
      await _links.clearEtag(type, id);
      await setMeta('$tokenPrefix${link.calendarId}', null);
    }
  });

  // ------------------------------------------------------------------ helpers

  Future<void> _enqueue(String type, String id) => _db.customStatement(
    'INSERT INTO outbox (entity_type, entity_id, created_at) '
    "VALUES (?, ?, CAST(strftime('%s', 'now') AS INTEGER))",
    [type, id],
  );

  Future<void> _storeConflict(
    String type,
    String id,
    String code,
    Json? server,
  ) => _db
      .into(_db.syncConflicts)
      .insertOnConflictUpdate(
        SyncConflictRow(
          entityType: type,
          entityId: id,
          code: code,
          serverJson: server == null ? null : encodeJson(server),
          createdAt: _clock().toUtc(),
        ),
      );

  Future<void> _clearConflict(String type, String id) => (_db.delete(
    _db.syncConflicts,
  )..where((c) => c.entityType.equals(type) & c.entityId.equals(id))).go();

  Future<void> _dropEntries(String type, String id) => (_db.delete(
    _db.outbox,
  )..where((o) => o.entityType.equals(type) & o.entityId.equals(id))).go();

  Future<bool> _hasEntries(String type, String id) async =>
      (await (_db.select(_db.outbox)
                ..where(
                  (o) => o.entityType.equals(type) & o.entityId.equals(id),
                )
                ..limit(1))
              .get())
          .isNotEmpty;

  Future<int> _nextCalendarOrder() async {
    final max = _db.calendars.sortOrder.max();
    final row = await (_db.selectOnly(
      _db.calendars,
    )..addColumns([max])).getSingle();
    return (row.read(max) ?? -1) + 1;
  }
}
