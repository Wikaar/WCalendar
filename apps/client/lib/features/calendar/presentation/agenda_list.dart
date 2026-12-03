import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../events/domain/occurrence.dart';
import '../../events/presentation/event_actions.dart';
import '../application/calendar_settings.dart';
import '../domain/calendar_navigation.dart';
import 'calendar_format.dart';

/// Occurrences of [day] as a list (right rail, mobile month view).
class AgendaList extends ConsumerWidget {
  const AgendaList({
    required this.day,
    required this.occurrences,
    this.shrinkWrap = false,
    this.padding = EdgeInsets.zero,
    super.key,
  });

  final DateTime day;

  /// May contain other days; filtered here.
  final List<EventOccurrence> occurrences;
  final bool shrinkWrap;
  final EdgeInsets padding;

  static List<EventOccurrence> forDay(List<EventOccurrence> all, DateTime day) {
    final next = CalendarNavigation.addDays(day, 1);
    return all
        .where(
          (o) =>
              o.start.isBefore(next) &&
              (o.end.isAfter(day) ||
                  (o.end == o.start && !o.start.isBefore(day))),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = WColors.of(context);
    final theme = Theme.of(context);
    final settings = ref.watch(calendarSettingsProvider);
    final format = CalendarFormat(
      Localizations.localeOf(context).toLanguageTag(),
    );
    final items = forDay(occurrences, day);
    if (items.isEmpty) {
      return Padding(
        padding: padding,
        child: Text(
          l10n.agendaEmpty,
          style: theme.textTheme.bodyMedium!.copyWith(
            color: colors.palette.textSecondary,
          ),
        ),
      );
    }
    return ListView.separated(
      shrinkWrap: shrinkWrap,
      physics: shrinkWrap ? const NeverScrollableScrollPhysics() : null,
      padding: padding,
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: WTokens.space1),
      itemBuilder: (context, i) {
        final o = items[i];
        final time = o.isAllDay
            ? l10n.allDay
            : format.timeRange(o.start, o.end, use24h: settings.use24h);
        return Semantics(
          button: true,
          label: '${o.event.title}, $time',
          excludeSemantics: true,
          child: Material(
            color: colors.tint(o.look.color),
            borderRadius: BorderRadius.circular(WTokens.radiusEvent),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => openEventDetails(context, ref, o),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      width: WTokens.categoryStripePx,
                      color: colors.stripe(o.look.color),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: WTokens.space3,
                          vertical: WTokens.space2,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              o.event.title,
                              style: theme.textTheme.bodyMedium!.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              time,
                              style: theme.textTheme.bodySmall!.copyWith(
                                color: colors.palette.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (o.isRecurring)
                      Padding(
                        padding: const EdgeInsets.all(WTokens.space2),
                        child: Icon(
                          Icons.repeat,
                          size: 16,
                          color: colors.palette.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
