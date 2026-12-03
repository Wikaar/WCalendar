import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/theme/category_colors.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/zone.dart';
import '../../../data/db/database.dart';
import '../../../data/db/journal.dart';
import '../../calendar/domain/calendar_navigation.dart';
import '../domain/event_draft.dart';
import '../domain/occurrence.dart';
import '../domain/recurrence.dart';

/// Local event store: queries visible occurrences and applies edits with the
/// recurrence rules of docs/DATA_MODEL.md ("Recurrence — single source of
/// truth"). Every mutation returns an [UndoAction].
class EventRepository {
  EventRepository(this._db, {required this.clock, required this.display});

  final AppDatabase _db;

  /// Real current instant.
  final DateTime Function() clock;
  final ZoneConverter display;

  static const _uuid = Uuid();

  // ---------------------------------------------------------------- queries

  /// Occurrences of visible calendars in the naive date range [[from], [to]).
  Stream<List<EventOccurrence>> watchRange(DateTime from, DateTime to) =>
      watchTables(_db, [
        _db.events,
        _db.eventExclusions,
        _db.categories,
        _db.calendars,
      ], () => occurrencesIn(from, to));

  Future<List<EventOccurrence>> occurrencesIn(
    DateTime from,
    DateTime to, {
    bool includeHidden = false,
  }) async {
    final fromUtc = display.toInstant(from);
    final toUtc = display.toInstant(to);
    final events =
        await (_db.select(_db.events)..where(
              (e) =>
                  e.deletedAt.isNull() &
                  (e.recurrenceRule.isNotNull() |
                      (e.isAllDay.equals(false) &
                          e.startAtUtc.isSmallerThanValue(toUtc) &
                          e.endAtUtc.isBiggerOrEqualValue(fromUtc)) |
                      (e.isAllDay.equals(true) &
                          e.startDate.isSmallerThanValue(isoDate(to)) &
                          e.endDateExclusive.isBiggerThanValue(isoDate(from)))),
            ))
            .get();
    // Overrides need their master even when the master starts later.
    final exclusions = await (_db.select(
      _db.eventExclusions,
    )..where((x) => x.deletedAt.isNull())).get();
    final calendars = {
      for (final c in await _db.select(_db.calendars).get()) c.id: c,
    };
    final categories = {
      for (final c in await _db.select(_db.categories).get()) c.id: c,
    };

    bool visible(EventRow e) {
      final calendar = calendars[e.calendarId];
      if (calendar == null || calendar.deletedAt != null) return false;
      return includeHidden || (calendar.isVisible && !calendar.isArchived);
    }

    return expandOccurrences(
      events: events.where(visible),
      exclusions: exclusions,
      from: from,
      to: to,
      display: display,
      look: (e) => lookOf(e, categories, calendars),
    );
  }

  /// Color precedence: event override, live category (own categories), the
  /// category snapshot (shared events), calendar color.
  static EventLook lookOf(
    EventRow e,
    Map<String, CategoryRow> categories,
    Map<String, CalendarRow> calendars,
  ) {
    final category = categories[e.categoryId];
    final liveCategory = category != null && category.deletedAt == null
        ? category
        : null;
    final calendar = calendars[e.calendarId];
    final color =
        CategoryColors.fromHex(e.colorOverrideHex) ??
        CategoryColors.fromHex(liveCategory?.colorHex) ??
        CategoryColors.fromHex(e.categoryColorHex) ??
        CategoryColors.fromHex(calendar?.colorHex) ??
        WCategory.work.color;
    return EventLook(
      color: color,
      categoryName: liveCategory?.name ?? e.categoryName,
      calendarName: calendar?.name,
    );
  }

  Future<List<ReminderRow>> remindersOf(String eventId) =>
      (_db.select(_db.reminders)
            ..where((r) => r.eventId.equals(eventId))
            ..orderBy([(r) => OrderingTerm(expression: r.minutesBefore)]))
          .get();

  Stream<List<ReminderRow>> watchReminders() =>
      _db.select(_db.reminders).watch();

  /// Editor state for [occurrence], including its reminders.
  Future<EventDraft> draftFor(EventOccurrence occurrence) async {
    final e = occurrence.event;
    final reminders = await remindersOf(e.id);
    final rule = occurrence.isOverride
        ? null
        : RecurrenceRule.tryParse(e.recurrenceRule);
    return EventDraft(
      title: e.title,
      isAllDay: e.isAllDay,
      start: occurrence.start,
      end: occurrence.end,
      calendarId: e.calendarId,
      categoryId: e.categoryId,
      colorOverrideHex: e.colorOverrideHex,
      rule: rule == null ? null : _untilForEditor(rule, e),
      reminderMinutes: [
        for (final r in reminders)
          if (r.isEnabled) r.minutesBefore,
      ],
      status: EventStatus.of(e.status),
      location: e.location,
      description: e.description,
      url: e.url,
    );
  }

  /// The editor works with an UNTIL date in the display zone.
  RecurrenceRule _untilForEditor(RecurrenceRule rule, EventRow e) {
    final until = rule.until;
    if (until == null || rule.untilIsDate) return rule;
    return rule.copyWith(
      until: () => CalendarNavigation.dateOnly(display.toWall(until)),
      untilIsDate: true,
    );
  }

  // -------------------------------------------------------------- mutations

  Future<UndoAction> create(EventDraft draft) => _mutate((j) async {
    final id = _uuid.v4();
    await j.putEvent(await _rowFromDraft(j, id, draft));
    await j.setReminders(id, _reminderRows(id, draft.reminderMinutes));
  });

  Future<UndoAction> update(
    EventOccurrence occurrence,
    EventDraft draft,
    EditScope scope,
  ) => _mutate((j) async {
    if (!occurrence.isRecurring) {
      await _replace(j, occurrence.event, draft, keepRule: false);
      return;
    }
    switch (scope) {
      case EditScope.thisEvent:
        await _updateInstance(j, occurrence, draft);
      case EditScope.all:
        await _updateSeries(j, occurrence, draft);
      case EditScope.thisAndFollowing:
        if (_isFirstInstance(occurrence)) {
          await _updateSeries(j, occurrence, draft);
        } else {
          await _splitSeries(j, occurrence, draft);
        }
    }
  });

  Future<UndoAction> delete(EventOccurrence occurrence, EditScope scope) =>
      _mutate((j) async {
        if (!occurrence.isRecurring) {
          await _tombstone(j, occurrence.event);
          return;
        }
        final master = occurrence.series!;
        final key = occurrence.instanceKey!;
        switch (scope) {
          case EditScope.thisEvent:
            await _exclude(j, master.id, key);
            if (occurrence.isOverride) await _tombstone(j, occurrence.event);
          case EditScope.all:
            await _deleteSeries(j, master);
          case EditScope.thisAndFollowing:
            if (_isFirstInstance(occurrence)) {
              await _deleteSeries(j, master);
            } else {
              await _truncate(j, master, key);
              await _forFollowing(j, master.id, key, retarget: null);
            }
        }
      });

  /// Drag/resize: moves only this occurrence (an instance of a series
  /// becomes an override; docs/DECISIONS.md D11).
  Future<UndoAction> moveTo(
    EventOccurrence occurrence,
    DateTime start,
    DateTime end,
  ) async {
    final draft = await draftFor(occurrence);
    draft
      ..start = start
      ..end = end;
    if (occurrence.isRecurring) draft.rule = null;
    return update(occurrence, draft, EditScope.thisEvent);
  }

  Future<UndoAction> _mutate(Future<void> Function(Journal j) body) async {
    final journal = Journal(_db, clock().toUtc());
    await _db.transaction(() => body(journal));
    return journal.undo;
  }

  // ---------------------------------------------------------------- helpers

  bool _isFirstInstance(EventOccurrence o) =>
      o.instanceKey == _firstKey(o.series!);

  String _firstKey(EventRow master) => master.isAllDay
      ? master.startDate!
      : instanceKeyFor(instantUtc: master.startAtUtc!.toUtc());

  /// Wall start (display zone) the instance [key] originally had.
  DateTime _originalStart(EventRow master, String key) => master.isAllDay
      ? parseIsoDate(key)
      : display.toWall(DateTime.parse(key).toUtc());

  Future<void> _replace(
    Journal j,
    EventRow base,
    EventDraft draft, {
    required bool keepRule,
  }) async {
    final row = await _rowFromDraft(j, base.id, draft, base: base);
    await j.putEvent(row);
    await j.setReminders(
      base.id,
      _reminderRows(base.id, draft.reminderMinutes),
    );
  }

  Future<void> _updateInstance(
    Journal j,
    EventOccurrence occurrence,
    EventDraft draft,
  ) async {
    final single = draft.copy()..rule = null;
    if (occurrence.isOverride) {
      await _replace(j, occurrence.event, single, keepRule: false);
      return;
    }
    final master = occurrence.series!;
    final id = _uuid.v4();
    final row = (await _rowFromDraft(j, id, single)).copyWith(
      seriesEventId: Value(master.id),
      originalInstanceKey: Value(occurrence.instanceKey),
      timezoneId: master.timezoneId,
    );
    await j.putEvent(row);
    await j.setReminders(id, _reminderRows(id, draft.reminderMinutes));
  }

  Future<void> _updateSeries(
    Journal j,
    EventOccurrence occurrence,
    EventDraft draft,
  ) async {
    final master = occurrence.series!;
    final original = _originalStart(master, occurrence.instanceKey!);
    final masterStart = master.isAllDay
        ? parseIsoDate(master.startDate!)
        : display.toWall(master.startAtUtc!.toUtc());
    final shift = draft.start.difference(original);
    final length = draft.end.difference(draft.start);
    final moved = draft.copy();
    if (draft.isAllDay) {
      final s = CalendarNavigation.addDays(
        CalendarNavigation.dateOnly(masterStart),
        (shift.inHours / 24).round(),
      );
      moved
        ..start = s
        ..end = CalendarNavigation.addDays(s, (length.inHours / 24).round());
    } else {
      moved
        ..start = masterStart.add(shift)
        ..end = masterStart.add(shift).add(length);
    }
    await _replace(j, master, moved, keepRule: true);
    final timingChanged =
        shift != Duration.zero || draft.isAllDay != master.isAllDay;
    if (draft.rule == null || timingChanged) {
      // Instance keys no longer match: drop overrides and exclusions.
      await _forFollowing(j, master.id, null, retarget: null);
    }
  }

  /// "This and following": end the old series before the instance and start
  /// a new series there.
  Future<void> _splitSeries(
    Journal j,
    EventOccurrence occurrence,
    EventDraft draft,
  ) async {
    final master = occurrence.series!;
    final key = occurrence.instanceKey!;
    final oldRule = RecurrenceRule.tryParse(master.recurrenceRule)!;
    final before = instancesBefore(master, key);
    await _truncate(j, master, key);

    var rule = draft.rule;
    if (rule != null && rule == _untilForEditor(oldRule, master)) {
      final count = oldRule.count;
      if (count != null) rule = rule.copyWith(count: () => count - before);
    }
    final id = _uuid.v4();
    final row = await _rowFromDraft(j, id, draft.copy()..rule = rule);
    await j.putEvent(row.copyWith(timezoneId: master.timezoneId));
    await j.setReminders(id, _reminderRows(id, draft.reminderMinutes));

    final sameTiming =
        draft.start == _originalStart(master, key) &&
        draft.isAllDay == master.isAllDay &&
        rule != null;
    await _forFollowing(j, master.id, key, retarget: sameTiming ? id : null);
  }

  /// Ends [master] just before the instance [key].
  Future<void> _truncate(Journal j, EventRow master, String key) async {
    final rule = RecurrenceRule.tryParse(master.recurrenceRule)!;
    final RecurrenceRule truncated;
    if (rule.count != null) {
      truncated = rule.copyWith(count: () => instancesBefore(master, key));
    } else if (master.isAllDay) {
      truncated = rule.copyWith(
        until: () => CalendarNavigation.addDays(parseIsoDate(key), -1),
        untilIsDate: true,
      );
    } else {
      truncated = rule.copyWith(
        until: () =>
            DateTime.parse(key).toUtc().subtract(const Duration(seconds: 1)),
        untilIsDate: false,
      );
    }
    await j.putEvent(
      master.copyWith(
        recurrenceRule: Value(truncated.toString()),
        updatedAt: j.now,
        isDirty: true,
      ),
    );
  }

  /// Overrides and exclusions of [masterId] with key ≥ [fromKey] (all when
  /// null) are moved to [retarget] or, when null, tombstoned.
  Future<void> _forFollowing(
    Journal j,
    String masterId,
    String? fromKey, {
    required String? retarget,
  }) async {
    bool selected(String key) => fromKey == null || key.compareTo(fromKey) >= 0;
    final overrides =
        await (_db.select(_db.events)..where(
              (e) => e.seriesEventId.equals(masterId) & e.deletedAt.isNull(),
            ))
            .get();
    for (final o in overrides.where((o) => selected(o.originalInstanceKey!))) {
      await j.putEvent(
        retarget == null
            ? o.copyWith(
                deletedAt: Value(j.now),
                updatedAt: j.now,
                isDirty: true,
              )
            : o.copyWith(
                seriesEventId: Value(retarget),
                updatedAt: j.now,
                isDirty: true,
              ),
      );
    }
    final exclusions =
        await (_db.select(_db.eventExclusions)..where(
              (x) => x.seriesEventId.equals(masterId) & x.deletedAt.isNull(),
            ))
            .get();
    for (final x in exclusions.where((x) => selected(x.originalInstanceKey))) {
      await j.putExclusion(
        retarget == null
            ? x.copyWith(
                deletedAt: Value(j.now),
                updatedAt: j.now,
                isDirty: true,
              )
            : x.copyWith(
                seriesEventId: retarget,
                updatedAt: j.now,
                isDirty: true,
              ),
      );
    }
  }

  Future<void> _deleteSeries(Journal j, EventRow master) async {
    await _forFollowing(j, master.id, null, retarget: null);
    await _tombstone(j, master);
  }

  Future<void> _tombstone(Journal j, EventRow row) => j.putEvent(
    row.copyWith(deletedAt: Value(j.now), updatedAt: j.now, isDirty: true),
  );

  Future<void> _exclude(Journal j, String masterId, String key) =>
      j.putExclusion(
        ExclusionRow(
          id: _uuid.v4(),
          seriesEventId: masterId,
          originalInstanceKey: key,
          createdAt: j.now,
          updatedAt: j.now,
          version: 0,
          isDirty: true,
        ),
      );

  Future<EventRow> _rowFromDraft(
    Journal j,
    String id,
    EventDraft d, {
    EventRow? base,
  }) async {
    final category = d.categoryId == null
        ? null
        : await (_db.select(
            _db.categories,
          )..where((c) => c.id.equals(d.categoryId!))).getSingleOrNull();
    final zoneId = base?.timezoneId ?? display.id;
    String? text(String? v) => v == null || v.trim().isEmpty ? null : v.trim();
    return EventRow(
      id: id,
      calendarId: d.calendarId,
      title: d.title.trim(),
      description: text(d.description),
      location: text(d.location),
      url: text(d.url),
      startAtUtc: d.isAllDay ? null : display.toInstant(d.start),
      endAtUtc: d.isAllDay ? null : display.toInstant(d.end),
      startDate: d.isAllDay ? isoDate(d.start) : null,
      endDateExclusive: d.isAllDay ? isoDate(d.end) : null,
      timezoneId: zoneId,
      isAllDay: d.isAllDay,
      categoryId: category?.id,
      categoryName: category?.name,
      categoryColorHex: category?.colorHex,
      colorOverrideHex: d.colorOverrideHex,
      recurrenceRule: _storedRule(d, zoneId)?.toString(),
      seriesEventId: base?.seriesEventId,
      originalInstanceKey: base?.originalInstanceKey,
      status: d.status.code,
      visibility: base?.visibility ?? 'DEFAULT',
      createdAt: base?.createdAt.toUtc() ?? j.now,
      updatedAt: j.now,
      version: base?.version ?? 0,
      isDirty: true,
    );
  }

  /// The editor's UNTIL is a date; timed series store the last instant of
  /// that day in the event zone (RFC 5545 requires UTC).
  RecurrenceRule? _storedRule(EventDraft d, String zoneId) {
    final rule = d.rule;
    if (rule == null || d.isAllDay || !rule.untilIsDate) return rule;
    final until = rule.until!;
    final endOfDay = DateTime.utc(
      until.year,
      until.month,
      until.day,
      23,
      59,
      59,
    );
    return rule.copyWith(
      until: () => ZoneConverter.named(zoneId).toInstant(endOfDay),
      untilIsDate: false,
    );
  }

  List<ReminderRow> _reminderRows(String eventId, List<int> minutes) => [
    for (final m in {...minutes}.toList()..sort())
      ReminderRow(
        id: _uuid.v4(),
        eventId: eventId,
        minutesBefore: m,
        channel: 'PUSH_LOCAL',
        isEnabled: true,
      ),
  ];
}
