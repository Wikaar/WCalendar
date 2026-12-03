import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/undo_snackbar.dart';
import '../../../core/time/zone.dart';
import '../../../data/providers.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../calendar/application/calendar_settings.dart';
import '../../calendar/domain/calendar_navigation.dart';
import '../../reminders/application/notifications.dart';
import '../domain/event_draft.dart';
import '../domain/occurrence.dart';
import 'event_details.dart';
import 'event_editor.dart';

/// Default start for "Create event": the next full hour today, 09:00 on
/// other days.
DateTime defaultEventStart(DateTime day, DateTime now) {
  if (CalendarNavigation.isSameDay(day, now)) {
    final next = DateTime.utc(now.year, now.month, now.day, now.hour + 1);
    return next;
  }
  return CalendarNavigation.dateOnly(day).add(const Duration(hours: 9));
}

/// Opens the editor for a new event and saves it. [prefill] wins over
/// [start]/[end]; [onSaved] runs after the event was stored.
Future<bool> openNewEvent(
  BuildContext context,
  WidgetRef ref, {
  DateTime? start,
  DateTime? end,
  bool allDay = false,
  EventDraft? prefill,
  Future<void> Function()? onSaved,
}) async {
  final calendars = await ref.read(calendarRepositoryProvider).calendars();
  final usable = calendars.where((c) => !c.isArchived).toList();
  if (usable.isEmpty || !context.mounted) return false;
  final defaultCalendar = usable.firstWhere(
    (c) => c.isDefault,
    orElse: () => usable.first,
  );
  final settings = ref.read(calendarSettingsProvider);
  final now = ref.read(wallNowProvider)();
  final s = start ?? defaultEventStart(now, now);
  final draft =
      prefill ??
      EventDraft(
        title: '',
        isAllDay: allDay,
        start: allDay ? CalendarNavigation.dateOnly(s) : s,
        end:
            end ??
            (allDay
                ? CalendarNavigation.addDays(CalendarNavigation.dateOnly(s), 1)
                : s.add(const Duration(hours: 1))),
        calendarId: defaultCalendar.id,
        reminderMinutes: [?settings.defaultReminderMinutes],
      );

  final result = await showEventEditor(context, draft: draft, isNew: true);
  if (result is! EditorSaved || !context.mounted) return false;
  final l10n = AppLocalizations.of(context);
  final undo = await ref.read(eventRepositoryProvider).create(result.draft);
  await onSaved?.call();
  if (!context.mounted) return true;
  showUndoSnackBar(context, l10n.eventCreated, undo);
  await _ensureNotificationPermission(ref, result.draft);
  return true;
}

Future<void> openEventDetails(
  BuildContext context,
  WidgetRef ref,
  EventOccurrence occurrence,
) async {
  final action = await showEventDetails(context, occurrence);
  if (!context.mounted || action == null) return;
  switch (action) {
    case DetailsAction.edit:
      await editOccurrence(context, ref, occurrence);
    case DetailsAction.duplicate:
      await duplicateOccurrence(context, ref, occurrence);
    case DetailsAction.delete:
      await deleteOccurrence(context, ref, occurrence);
  }
}

Future<void> editOccurrence(
  BuildContext context,
  WidgetRef ref,
  EventOccurrence occurrence,
) async {
  final repo = ref.read(eventRepositoryProvider);
  final draft = await repo.draftFor(occurrence);
  if (!context.mounted) return;
  final result = await showEventEditor(
    context,
    draft: draft,
    isNew: false,
    isSeriesInstance: occurrence.isOverride,
  );
  if (!context.mounted || result == null) return;
  switch (result) {
    case EditorSaved(:final draft):
      var scope = EditScope.thisEvent;
      if (occurrence.isRecurring) {
        final chosen = await askEditScope(context, delete: false);
        if (chosen == null || !context.mounted) return;
        scope = chosen;
      }
      final l10n = AppLocalizations.of(context);
      final undo = await repo.update(occurrence, draft, scope);
      if (!context.mounted) return;
      showUndoSnackBar(context, l10n.eventSaved, undo);
      await _ensureNotificationPermission(ref, draft);
    case EditorDuplicate():
      await duplicateOccurrence(context, ref, occurrence);
    case EditorDelete():
      await deleteOccurrence(context, ref, occurrence);
  }
}

Future<void> duplicateOccurrence(
  BuildContext context,
  WidgetRef ref,
  EventOccurrence occurrence,
) async {
  final draft = await ref.read(eventRepositoryProvider).draftFor(occurrence);
  if (!context.mounted) return;
  await openNewEvent(context, ref, prefill: draft);
}

Future<void> deleteOccurrence(
  BuildContext context,
  WidgetRef ref,
  EventOccurrence occurrence,
) async {
  final l10n = AppLocalizations.of(context);
  EditScope scope;
  if (occurrence.isRecurring) {
    final chosen = await askEditScope(context, delete: true);
    if (chosen == null) return;
    scope = chosen;
  } else {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deleteEventTitle),
        content: Text(l10n.deleteEventBody(occurrence.event.title)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.actionCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.actionDelete),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    scope = EditScope.thisEvent;
  }
  final undo = await ref
      .read(eventRepositoryProvider)
      .delete(occurrence, scope);
  if (!context.mounted) return;
  showUndoSnackBar(context, l10n.eventDeleted, undo);
}

/// Drag/resize result. Instances of a series are moved alone
/// (docs/DECISIONS.md D11).
Future<void> moveOccurrence(
  BuildContext context,
  WidgetRef ref,
  EventOccurrence occurrence,
  DateTime start,
  DateTime end,
) async {
  final l10n = AppLocalizations.of(context);
  final undo = await ref
      .read(eventRepositoryProvider)
      .moveTo(occurrence, start, end);
  if (!context.mounted) return;
  showUndoSnackBar(context, l10n.eventMoved, undo);
}

/// "Only this event / This and following / All events" (docs/PRODUCT_SPEC.md
/// §5.3). Returns null when cancelled.
Future<EditScope?> askEditScope(BuildContext context, {required bool delete}) {
  final l10n = AppLocalizations.of(context);
  return showDialog<EditScope>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(delete ? l10n.scopeDeleteTitle : l10n.scopeEditTitle),
      children: [
        for (final (scope, label) in [
          (EditScope.thisEvent, l10n.scopeThis),
          (EditScope.thisAndFollowing, l10n.scopeFollowing),
          (EditScope.all, l10n.scopeAll),
        ])
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(scope),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(label),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.actionCancel),
            ),
          ),
        ),
      ],
    ),
  );
}

Future<void> _ensureNotificationPermission(
  WidgetRef ref,
  EventDraft draft,
) async {
  if (draft.reminderMinutes.isEmpty) return;
  await ref
      .read(reminderControllerProvider.notifier)
      .requestPermissionIfNeeded();
}
