import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/layout/breakpoints.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/components.dart';
import '../../../data/db/database.dart';
import '../../../data/providers.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../calendar/application/calendar_settings.dart';
import '../../calendar/domain/calendar_navigation.dart';
import '../../calendar/presentation/calendar_format.dart';
import '../domain/event_draft.dart';
import '../domain/occurrence.dart';
import '../domain/recurrence.dart';
import 'event_texts.dart';

enum DetailsAction { edit, duplicate, delete }

/// Event details (docs/UX_SPEC.md S06): a bottom sheet on phones, a dialog
/// elsewhere.
Future<DetailsAction?> showEventDetails(
  BuildContext context,
  EventOccurrence occurrence,
) {
  final compact =
      LayoutSize.of(MediaQuery.sizeOf(context).width) == LayoutSize.compact;
  if (compact) {
    return showModalBottomSheet<DetailsAction>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SafeArea(child: EventDetails(occurrence: occurrence)),
    );
  }
  return showDialog<DetailsAction>(
    context: context,
    builder: (_) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: EventDetails(occurrence: occurrence),
      ),
    ),
  );
}

final _remindersOfProvider = FutureProvider.autoDispose
    .family<List<ReminderRow>, String>(
      (ref, eventId) => ref.watch(eventRepositoryProvider).remindersOf(eventId),
    );

class EventDetails extends ConsumerWidget {
  const EventDetails({required this.occurrence, super.key});

  final EventOccurrence occurrence;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = WColors.of(context);
    final settings = ref.watch(calendarSettingsProvider);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final format = CalendarFormat(locale);
    final o = occurrence;
    final e = o.event;
    final reminders = ref.watch(_remindersOfProvider(e.id)).value ?? const [];
    final rule = RecurrenceRule.tryParse(o.series?.recurrenceRule);
    final status = EventStatus.of(e.status);

    final String when;
    if (o.isAllDay) {
      final last = CalendarNavigation.addDays(o.end, -1);
      when = CalendarNavigation.isSameDay(o.start, last)
          ? '${format.dayMonth(o.start)} · ${l10n.allDay}'
          : '${format.longDate(o.start)} – ${format.longDate(last)} · ${l10n.allDay}';
    } else if (CalendarNavigation.isSameDay(o.start, o.end) ||
        o.end ==
            CalendarNavigation.addDays(
              CalendarNavigation.dateOnly(o.start),
              1,
            )) {
      when =
          '${format.dayMonth(o.start)} · '
          '${format.timeRange(o.start, o.end, use24h: settings.use24h)} · '
          '${durationLabel(l10n, o.duration)}';
    } else {
      when =
          '${format.longDate(o.start)} ${format.time(o.start, use24h: settings.use24h)} – '
          '${format.longDate(o.end)} ${format.time(o.end, use24h: settings.use24h)}';
    }

    Widget row(IconData icon, Widget child) => Padding(
      padding: const EdgeInsets.only(bottom: WTokens.space3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: colors.palette.textSecondary),
          const SizedBox(width: WTokens.space3),
          Expanded(child: child),
        ],
      ),
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyE): () =>
            Navigator.of(context).pop(DetailsAction.edit),
        const SingleActivator(LogicalKeyboardKey.delete): () =>
            Navigator.of(context).pop(DetailsAction.delete),
      },
      child: Focus(
        autofocus: true,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            WTokens.space5,
            WTokens.space4,
            WTokens.space5,
            WTokens.space4,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      width: WTokens.categoryStripePx,
                      decoration: BoxDecoration(
                        color: colors.stripe(o.look.color),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(width: WTokens.space3),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Semantics(
                            header: true,
                            child: Text(
                              e.title,
                              style: theme.textTheme.titleLarge!.copyWith(
                                decoration: status == EventStatus.cancelled
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                          ),
                          const SizedBox(height: WTokens.space1),
                          Text(
                            when,
                            style: theme.textTheme.bodyMedium!.copyWith(
                              color: colors.palette.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: WTokens.space4),
              if (status != EventStatus.confirmed)
                row(Icons.info_outline, Text(status.label(l10n))),
              if (rule != null)
                row(Icons.repeat, Text(recurrenceSummary(l10n, format, rule))),
              row(
                Icons.calendar_today_outlined,
                Wrap(
                  spacing: WTokens.space2,
                  runSpacing: WTokens.space2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(o.look.calendarName ?? ''),
                    if (o.look.categoryName != null)
                      CategoryChip(
                        name: o.look.categoryName!,
                        color: o.look.color,
                      ),
                  ],
                ),
              ),
              if (e.location != null)
                row(Icons.place_outlined, SelectableText(e.location!)),
              if (e.url != null) row(Icons.link, SelectableText(e.url!)),
              if (e.description != null)
                row(Icons.notes, SelectableText(e.description!)),
              if (reminders.isNotEmpty)
                row(
                  Icons.notifications_none,
                  Text(
                    reminders
                        .where((r) => r.isEnabled)
                        .map((r) => reminderLabel(l10n, r.minutesBefore))
                        .join(', '),
                  ),
                ),
              const SizedBox(height: WTokens.space2),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: WTokens.space2,
                runSpacing: WTokens.space2,
                children: [
                  TextButton.icon(
                    style: TextButton.styleFrom(foregroundColor: colors.danger),
                    onPressed: () =>
                        Navigator.of(context).pop(DetailsAction.delete),
                    icon: const Icon(Icons.delete_outline),
                    label: Text(l10n.actionDelete),
                  ),
                  TextButton.icon(
                    onPressed: () =>
                        Navigator.of(context).pop(DetailsAction.duplicate),
                    icon: const Icon(Icons.copy_outlined),
                    label: Text(l10n.actionDuplicate),
                  ),
                  FilledButton.icon(
                    onPressed: () =>
                        Navigator.of(context).pop(DetailsAction.edit),
                    icon: const Icon(Icons.edit_outlined),
                    label: Text(l10n.actionEdit),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "30 мин", "1 ч 30 мин", "2 дн.".
String durationLabel(AppLocalizations l10n, Duration d) {
  final minutes = d.inMinutes;
  if (minutes >= 1440 && minutes % 1440 == 0) {
    return l10n.durationDays(minutes ~/ 1440);
  }
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h == 0) return l10n.durationMinutes(m);
  if (m == 0) return l10n.durationHours(h);
  return l10n.durationHoursMinutes(h, m);
}
