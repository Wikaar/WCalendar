import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/layout/breakpoints.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/zone.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../events/domain/occurrence.dart';
import '../application/calendar_controller.dart';
import '../application/calendar_settings.dart';
import '../domain/calendar_navigation.dart';
import 'calendar_format.dart';

/// Days of [occurrences] that have at least one event.
Set<DateTime> daysWithEvents(List<EventOccurrence> occurrences) {
  final days = <DateTime>{};
  for (final o in occurrences) {
    var day = CalendarNavigation.dateOnly(o.start);
    final last = o.end == o.start || o.isAllDay
        ? (o.isAllDay ? CalendarNavigation.addDays(o.end, -1) : day)
        : CalendarNavigation.dateOnly(
            o.end.subtract(const Duration(seconds: 1)),
          );
    for (var i = 0; i < 400 && !day.isAfter(last); i++) {
      days.add(day);
      day = CalendarNavigation.addDays(day, 1);
    }
  }
  return days;
}

/// Twelve mini months (docs/UX_SPEC.md S04): today and days with events are
/// highlighted; a month title opens the month, a day opens the day view.
class YearView extends ConsumerWidget {
  const YearView({required this.year, required this.occurrences, super.key});

  final int year;
  final List<EventOccurrence> occurrences;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final width = MediaQuery.sizeOf(context).width;
    final columns = switch (LayoutSize.of(width)) {
      LayoutSize.compact => 2,
      LayoutSize.medium => 3,
      LayoutSize.wide => width >= 1400 ? 4 : 3,
    };
    final marked = daysWithEvents(occurrences);
    return GridView.builder(
      padding: const EdgeInsets.all(WTokens.space4),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisSpacing: WTokens.space4,
        crossAxisSpacing: WTokens.space4,
        childAspectRatio: 0.92,
      ),
      itemCount: 12,
      itemBuilder: (context, i) =>
          _YearMonth(month: DateTime.utc(year, i + 1), marked: marked),
    );
  }
}

class _YearMonth extends ConsumerWidget {
  const _YearMonth({required this.month, required this.marked});

  final DateTime month;
  final Set<DateTime> marked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final settings = ref.watch(calendarSettingsProvider);
    final today = CalendarNavigation.dateOnly(ref.watch(wallNowProvider)());
    final colors = WColors.of(context);
    final theme = Theme.of(context);
    final format = CalendarFormat(
      Localizations.localeOf(context).toLanguageTag(),
    );
    final controller = ref.read(calendarControllerProvider.notifier);
    final days = CalendarNavigation.monthGrid(
      month,
      weekStart: settings.weekStart,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => controller.open(month, CalendarView.month),
            child: Text(
              format.monthName(month),
              style: theme.textTheme.titleSmall!.copyWith(
                color: colors.palette.textPrimary,
              ),
            ),
          ),
        ),
        Row(
          children: [
            for (final name in format.weekdayShort(
              weekStart: settings.weekStart,
            ))
              Expanded(
                child: ExcludeSemantics(
                  child: Text(
                    name.substring(0, 1).toUpperCase(),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall!.copyWith(
                      color: colors.palette.textMuted,
                    ),
                  ),
                ),
              ),
          ],
        ),
        Expanded(
          child: Column(
            children: [
              for (var row = 0; row < 6; row++)
                Expanded(
                  child: Row(
                    children: [
                      for (final day in days.skip(row * 7).take(7))
                        Expanded(
                          child: day.month != month.month
                              ? const SizedBox.shrink()
                              : _YearDay(
                                  day: day,
                                  isToday: day == today,
                                  hasEvents: marked.contains(day),
                                  label: [
                                    format.dayLabel(day),
                                    if (marked.contains(day)) l10n.hasEvents,
                                  ].join(', '),
                                  onTap: () =>
                                      controller.open(day, CalendarView.day),
                                ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _YearDay extends StatelessWidget {
  const _YearDay({
    required this.day,
    required this.isToday,
    required this.hasEvents,
    required this.label,
    required this.onTap,
  });

  final DateTime day;
  final bool isToday;
  final bool hasEvents;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = WColors.of(context);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        radius: 16,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: isToday
                    ? BoxDecoration(
                        color: colors.palette.primary,
                        shape: BoxShape.circle,
                      )
                    : null,
                child: Text(
                  '${day.day}',
                  style: Theme.of(context).textTheme.labelSmall!.copyWith(
                    color: isToday
                        ? const Color(0xFFFFFFFF)
                        : colors.palette.textPrimary,
                    fontWeight: hasEvents || isToday ? FontWeight.w700 : null,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  color: hasEvents
                      ? colors.palette.primary
                      : Colors.transparent,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
