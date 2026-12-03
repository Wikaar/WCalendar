import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/zone.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../events/domain/occurrence.dart';
import '../application/calendar_controller.dart';
import '../application/calendar_settings.dart';
import '../domain/calendar_navigation.dart';
import 'agenda_list.dart';
import 'calendar_format.dart';

/// Month grid (docs/UX_SPEC.md S03). Desktop: up to three labels per day and
/// "+N"; selecting a day opens the day view. Mobile: colored dots and the
/// selected day's agenda below the grid.
class MonthView extends ConsumerWidget {
  const MonthView({
    required this.focused,
    required this.occurrences,
    required this.compact,
    super.key,
  });

  final DateTime focused;
  final List<EventOccurrence> occurrences;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(calendarSettingsProvider);
    final today = CalendarNavigation.dateOnly(ref.watch(wallNowProvider)());
    final format = CalendarFormat(
      Localizations.localeOf(context).toLanguageTag(),
    );
    final colors = WColors.of(context);
    final theme = Theme.of(context);
    final days = CalendarNavigation.monthGrid(
      focused,
      weekStart: settings.weekStart,
    );
    final byDay = {
      for (final day in days) day: AgendaList.forDay(occurrences, day),
    };

    final header = Row(
      children: [
        for (final name in format.weekdayShort(weekStart: settings.weekStart))
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: WTokens.space2),
              child: ExcludeSemantics(
                child: Text(
                  name,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall!.copyWith(
                    color: colors.palette.textMuted,
                  ),
                ),
              ),
            ),
          ),
      ],
    );

    Widget grid(double rowHeight) => Column(
      children: [
        for (var row = 0; row < 6; row++)
          SizedBox(
            height: rowHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final day in days.skip(row * 7).take(7))
                  Expanded(
                    child: _MonthCell(
                      day: day,
                      inMonth: day.month == focused.month,
                      isToday: day == today,
                      isSelected: compact && day == focused,
                      items: byDay[day]!,
                      compact: compact,
                      label: format.dayLabel(day),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );

    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          grid(52),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              WTokens.mobilePadding,
              WTokens.space3,
              WTokens.mobilePadding,
              WTokens.space2,
            ),
            child: Semantics(
              header: true,
              child: Text(
                format.dayMonth(focused),
                style: theme.textTheme.titleSmall,
              ),
            ),
          ),
          Expanded(
            child: AgendaList(
              day: focused,
              occurrences: byDay[focused] ?? const [],
              padding: const EdgeInsets.fromLTRB(
                WTokens.mobilePadding,
                0,
                WTokens.mobilePadding,
                96,
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        const Divider(),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) =>
                grid((constraints.maxHeight / 6).floorToDouble()),
          ),
        ),
      ],
    );
  }
}

class _MonthCell extends ConsumerWidget {
  const _MonthCell({
    required this.day,
    required this.inMonth,
    required this.isToday,
    required this.isSelected,
    required this.items,
    required this.compact,
    required this.label,
  });

  final DateTime day;
  final bool inMonth;
  final bool isToday;
  final bool isSelected;
  final List<EventOccurrence> items;
  final bool compact;
  final String label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = WColors.of(context);
    final theme = Theme.of(context);
    final controller = ref.read(calendarControllerProvider.notifier);

    final number = Container(
      width: 26,
      height: 26,
      alignment: Alignment.center,
      decoration: isToday
          ? BoxDecoration(color: colors.palette.primary, shape: BoxShape.circle)
          : isSelected
          ? BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: colors.palette.primary, width: 1.5),
            )
          : null,
      child: Text(
        '${day.day}',
        style: theme.textTheme.labelMedium!.copyWith(
          color: isToday
              ? const Color(0xFFFFFFFF)
              : inMonth
              ? colors.palette.textPrimary
              : colors.palette.textMuted,
          fontWeight: isToday || isSelected ? FontWeight.w700 : null,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );

    final semantics = [
      if (isToday) l10n.todayDay(label) else label,
      if (items.isNotEmpty) l10n.eventsCount(items.length),
    ].join(', ');

    return Semantics(
      button: true,
      selected: isSelected,
      label: semantics,
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            right: BorderSide(color: colors.palette.border, width: 0.5),
            bottom: BorderSide(color: colors.palette.border, width: 0.5),
          ),
          color: inMonth
              ? null
              : colors.palette.surfaceMuted.withValues(alpha: 0.4),
        ),
        child: InkWell(
          onTap: () {
            if (!compact || isSelected) {
              controller.open(day, CalendarView.day);
            } else {
              controller.select(day);
            }
          },
          child: compact
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    number,
                    const SizedBox(height: 3),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (final o in items.take(4))
                          Container(
                            width: 5,
                            height: 5,
                            margin: const EdgeInsets.symmetric(horizontal: 1),
                            decoration: BoxDecoration(
                              color: colors.stripe(o.look.color),
                              shape: BoxShape.circle,
                            ),
                          ),
                      ],
                    ),
                  ],
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    const labelHeight = 20.0;
                    final room = ((constraints.maxHeight - 32) / labelHeight)
                        .floor()
                        .clamp(0, 3);
                    final shown = items.length > room
                        ? (room - 1).clamp(0, 3)
                        : items.length;
                    return Padding(
                      padding: const EdgeInsets.all(3),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Align(alignment: Alignment.topLeft, child: number),
                          const SizedBox(height: 2),
                          for (final o in items.take(shown))
                            _MonthLabel(occurrence: o, height: labelHeight),
                          if (items.length > shown)
                            Padding(
                              padding: const EdgeInsets.only(left: 4, top: 1),
                              child: Text(
                                l10n.moreCount(items.length - shown),
                                style: theme.textTheme.labelSmall!.copyWith(
                                  color: colors.palette.textSecondary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }
}

class _MonthLabel extends ConsumerWidget {
  const _MonthLabel({required this.occurrence, required this.height});

  final EventOccurrence occurrence;
  final double height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = WColors.of(context);
    final theme = Theme.of(context);
    final settings = ref.watch(calendarSettingsProvider);
    final o = occurrence;
    final format = CalendarFormat(
      Localizations.localeOf(context).toLanguageTag(),
    );
    return Container(
      height: height - 2,
      margin: const EdgeInsets.only(bottom: 2),
      decoration: BoxDecoration(
        color: o.isAllDay ? colors.tint(o.look.color) : null,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        children: [
          Container(
            width: 4,
            margin: const EdgeInsets.symmetric(vertical: 2),
            decoration: BoxDecoration(
              color: colors.stripe(o.look.color),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  if (!o.isAllDay)
                    TextSpan(
                      text: '${format.time(o.start, use24h: settings.use24h)} ',
                      style: theme.textTheme.labelSmall!.copyWith(
                        color: colors.palette.textSecondary,
                      ),
                    ),
                  TextSpan(
                    text: o.event.title,
                    style: theme.textTheme.labelSmall!.copyWith(
                      color: colors.palette.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
