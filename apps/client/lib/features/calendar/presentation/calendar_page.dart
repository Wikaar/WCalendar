import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/layout/breakpoints.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/clock.dart';
import '../../../core/widgets/components.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/calendar_controller.dart';
import '../domain/calendar_navigation.dart';
import 'calendar_format.dart';
import 'calendar_labels.dart';
import 'mini_month_calendar.dart';

/// Calendar screen: toolbar, view body and (on very wide screens) the right
/// rail. The timeline itself is Phase 2; Phase 1 shows a placeholder body.
///
/// Keyboard (desktop): ←/→ previous/next period, T today, D/W/M/Y view.
class CalendarPage extends ConsumerWidget {
  const CalendarPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(calendarControllerProvider.notifier);
    final width = MediaQuery.sizeOf(context).width;
    final size = LayoutSize.of(width);
    final showRail = width >= rightRailMinWidth;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft):
            controller.previous,
        const SingleActivator(LogicalKeyboardKey.arrowRight): controller.next,
        const SingleActivator(LogicalKeyboardKey.keyT): controller.goToToday,
        const SingleActivator(LogicalKeyboardKey.keyD): () =>
            controller.setView(CalendarView.day),
        const SingleActivator(LogicalKeyboardKey.keyW): () =>
            controller.setView(CalendarView.week),
        const SingleActivator(LogicalKeyboardKey.keyM): () =>
            controller.setView(CalendarView.month),
        const SingleActivator(LogicalKeyboardKey.keyY): () =>
            controller.setView(CalendarView.year),
      },
      child: Focus(
        autofocus: size != LayoutSize.compact,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CalendarToolbar(compact: size == LayoutSize.compact),
              const Divider(),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Expanded(child: _CalendarBody()),
                    if (showRail) ...[
                      const VerticalDivider(width: 1),
                      const SizedBox(width: rightRailWidth, child: RightRail()),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Today, previous/next, period title and (non-compact) view selector.
class CalendarToolbar extends ConsumerWidget {
  const CalendarToolbar({required this.compact, super.key});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(calendarControllerProvider);
    final controller = ref.read(calendarControllerProvider.notifier);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final title = CalendarFormat(locale)
        .periodTitle(state.focusedDate, state.view);

    final navButtons = [
      IconButton(
        tooltip: l10n.actionPrevious,
        onPressed: controller.previous,
        icon: const Icon(Icons.chevron_left),
      ),
      IconButton(
        tooltip: l10n.actionNext,
        onPressed: controller.next,
        icon: const Icon(Icons.chevron_right),
      ),
    ];

    if (compact) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          WTokens.mobilePadding,
          WTokens.space2,
          WTokens.space1,
          WTokens.space2,
        ),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  style: theme.textTheme.titleMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            IconButton(
              tooltip: l10n.actionToday,
              onPressed: controller.goToToday,
              icon: const Icon(Icons.today_outlined),
            ),
            ...navButtons,
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: WTokens.contentPadding,
        vertical: WTokens.space3,
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: WTokens.space3,
        runSpacing: WTokens.space2,
        children: [
          OutlinedButton(
            onPressed: controller.goToToday,
            child: Text(l10n.actionToday),
          ),
          Row(mainAxisSize: MainAxisSize.min, children: navButtons),
          Semantics(
            header: true,
            child: Text(title, style: theme.textTheme.titleLarge),
          ),
          SegmentedButton<CalendarView>(
            showSelectedIcon: false,
            segments: [
              for (final view in CalendarView.values)
                ButtonSegment(value: view, label: Text(view.label(l10n))),
            ],
            selected: {state.view},
            onSelectionChanged: (selection) =>
                controller.setView(selection.single),
          ),
        ],
      ),
    );
  }
}

class _CalendarBody extends ConsumerWidget {
  const _CalendarBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final view = ref.watch(calendarControllerProvider.select((s) => s.view));
    return EmptyState(
      icon: switch (view) {
        CalendarView.day => Icons.view_day_outlined,
        CalendarView.week => Icons.view_week_outlined,
        CalendarView.month => Icons.calendar_view_month_outlined,
        CalendarView.year => Icons.calendar_today_outlined,
      },
      title: l10n.timelineComingTitle,
      message: l10n.timelineComingBody,
    );
  }
}

/// Mini month + agenda for the selected day.
class RightRail extends ConsumerWidget {
  const RightRail({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(calendarControllerProvider);
    final today = CalendarNavigation.dateOnly(ref.watch(clockProvider)());
    final colors = WColors.of(context);
    return ColoredBox(
      color: colors.palette.surface,
      child: ListView(
        padding: const EdgeInsets.all(WTokens.space5),
        children: [
          MiniMonthCalendar(
            selected: state.focusedDate,
            today: today,
            onSelected: ref.read(calendarControllerProvider.notifier).select,
          ),
          const SizedBox(height: WTokens.space6),
          Semantics(
            header: true,
            child: Text(
              l10n.agendaTitle,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          const SizedBox(height: WTokens.space2),
          Text(
            l10n.agendaEmpty,
            style: Theme.of(context).textTheme.bodyMedium!
                .copyWith(color: colors.palette.textSecondary),
          ),
        ],
      ),
    );
  }
}
