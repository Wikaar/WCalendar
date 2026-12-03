import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/layout/breakpoints.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/zone.dart';
import '../../../data/providers.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../events/domain/occurrence.dart';
import '../../events/presentation/event_actions.dart';
import '../application/calendar_controller.dart';
import '../application/calendar_settings.dart';
import '../domain/calendar_navigation.dart';
import 'agenda_list.dart';
import 'calendar_format.dart';
import 'calendar_labels.dart';
import 'mini_month_calendar.dart';
import 'month_view.dart';
import 'timeline/timeline_view.dart';
import 'year_view.dart';

/// Calendar screen: toolbar, the current view and (on very wide screens) the
/// right rail.
///
/// Keyboard (desktop): ←/→ previous/next period, T today, D/W/M/Y view,
/// N new event.
class CalendarPage extends ConsumerWidget {
  const CalendarPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(calendarControllerProvider.notifier);
    final width = MediaQuery.sizeOf(context).width;
    final size = LayoutSize.of(width);
    final compact = size == LayoutSize.compact;
    final showRail = width >= rightRailMinWidth;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            controller.previous(compact: compact),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            controller.next(compact: compact),
        const SingleActivator(LogicalKeyboardKey.keyT): controller.goToToday,
        const SingleActivator(LogicalKeyboardKey.keyD): () =>
            controller.setView(CalendarView.day),
        const SingleActivator(LogicalKeyboardKey.keyW): () =>
            controller.setView(CalendarView.week),
        const SingleActivator(LogicalKeyboardKey.keyM): () =>
            controller.setView(CalendarView.month),
        const SingleActivator(LogicalKeyboardKey.keyY): () =>
            controller.setView(CalendarView.year),
        const SingleActivator(LogicalKeyboardKey.keyN): () =>
            unawaited(_createForFocused(context, ref)),
      },
      child: Focus(
        autofocus: !compact,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CalendarToolbar(compact: compact),
              const Divider(),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _CalendarBody(compact: compact)),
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

/// New event on the focused day (shell "Create" button, N key).
Future<void> _createForFocused(BuildContext context, WidgetRef ref) {
  final focused = ref.read(calendarControllerProvider).focusedDate;
  final now = ref.read(wallNowProvider)();
  return openNewEvent(context, ref, start: defaultEventStart(focused, now));
}

/// Opens the editor for a new event on the calendar's focused day.
Future<void> createEventForFocusedDay(BuildContext context, WidgetRef ref) =>
    _createForFocused(context, ref);

/// Today, previous/next, period title (opens a date picker) and the view
/// selector (non-compact).
class CalendarToolbar extends ConsumerWidget {
  const CalendarToolbar({required this.compact, super.key});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(calendarControllerProvider);
    final settings = ref.watch(calendarSettingsProvider);
    final controller = ref.read(calendarControllerProvider.notifier);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final title = CalendarFormat(locale).periodTitle(
      state.focusedDate,
      state.view,
      weekStart: settings.weekStart,
      compact: compact,
    );

    Future<void> pickDate() async {
      final f = state.focusedDate;
      final picked = await showDatePicker(
        context: context,
        initialDate: DateTime(f.year, f.month, f.day),
        firstDate: DateTime(1900),
        lastDate: DateTime(2200),
        helpText: l10n.pickDate,
      );
      if (picked != null) {
        controller.select(DateTime.utc(picked.year, picked.month, picked.day));
      }
    }

    final navButtons = [
      IconButton(
        tooltip: l10n.actionPrevious,
        onPressed: () => controller.previous(compact: compact),
        icon: const Icon(Icons.chevron_left),
      ),
      IconButton(
        tooltip: l10n.actionNext,
        onPressed: () => controller.next(compact: compact),
        icon: const Icon(Icons.chevron_right),
      ),
    ];

    final titleButton = Semantics(
      header: true,
      button: true,
      hint: l10n.pickDate,
      child: InkWell(
        onTap: pickDate,
        borderRadius: BorderRadius.circular(WTokens.radiusEvent),
        child: ConstrainedBox(
          // At least 48 px tall: an accessible tap target on touch screens.
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: WTokens.space1,
              vertical: WTokens.space1,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                title,
                style: compact
                    ? theme.textTheme.titleMedium
                    : theme.textTheme.titleLarge,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
      ),
    );

    if (compact) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          WTokens.mobilePadding - WTokens.space1,
          WTokens.space2,
          WTokens.space1,
          WTokens.space2,
        ),
        child: Row(
          children: [
            Expanded(
              child: Align(alignment: Alignment.centerLeft, child: titleButton),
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
          titleButton,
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
  const _CalendarBody({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(calendarControllerProvider);
    final settings = ref.watch(calendarSettingsProvider);
    final controller = ref.read(calendarControllerProvider.notifier);
    final range = CalendarNavigation.range(
      state.focusedDate,
      state.view,
      weekStart: settings.weekStart,
      compact: compact,
    );
    final occurrences =
        ref.watch(occurrencesProvider(range)).value ??
        const <EventOccurrence>[];

    final Widget view = switch (state.view) {
      CalendarView.day || CalendarView.week => TimelineView(
        days: CalendarNavigation.visibleDays(
          state.focusedDate,
          state.view,
          weekStart: settings.weekStart,
          compact: compact,
        ),
        occurrences: occurrences,
      ),
      CalendarView.month => MonthView(
        focused: state.focusedDate,
        occurrences: occurrences,
        compact: compact,
      ),
      CalendarView.year => YearView(
        year: state.focusedDate.year,
        occurrences: occurrences,
      ),
    };

    if (!compact) return view;
    // Phones: swipe left/right to page.
    return GestureDetector(
      onHorizontalDragEnd: (details) {
        final v = details.primaryVelocity ?? 0;
        if (v.abs() < 300) return;
        v < 0
            ? controller.next(compact: true)
            : controller.previous(compact: true);
      },
      child: view,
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
    final settings = ref.watch(calendarSettingsProvider);
    final today = CalendarNavigation.dateOnly(ref.watch(wallNowProvider)());
    final colors = WColors.of(context);
    final day = state.focusedDate;
    final occurrences =
        ref
            .watch(
              occurrencesProvider((day, CalendarNavigation.addDays(day, 1))),
            )
            .value ??
        const <EventOccurrence>[];
    return ColoredBox(
      color: colors.palette.surface,
      child: ListView(
        padding: const EdgeInsets.all(WTokens.space5),
        children: [
          MiniMonthCalendar(
            selected: state.focusedDate,
            today: today,
            weekStart: settings.weekStart,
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
          AgendaList(day: day, occurrences: occurrences, shrinkWrap: true),
        ],
      ),
    );
  }
}
