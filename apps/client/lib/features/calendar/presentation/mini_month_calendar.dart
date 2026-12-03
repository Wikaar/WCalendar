import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../domain/calendar_navigation.dart';
import 'calendar_format.dart';

/// Compact month grid for the desktop right rail and date picking.
/// Keyboard: the grid is one Tab stop (the selected day); arrows move by a
/// day or a week, Enter/Space selects.
class MiniMonthCalendar extends StatefulWidget {
  const MiniMonthCalendar({
    required this.selected,
    required this.today,
    required this.onSelected,
    this.weekStart = DateTime.monday,
    super.key,
  });

  final DateTime selected;
  final DateTime today;
  final ValueChanged<DateTime> onSelected;
  final int weekStart;

  @override
  State<MiniMonthCalendar> createState() => _MiniMonthCalendarState();
}

class _MiniMonthCalendarState extends State<MiniMonthCalendar> {
  late DateTime _month = DateTime.utc(
    widget.selected.year,
    widget.selected.month,
  );

  final _dayFocus = FocusNode(debugLabel: 'mini month day');

  @override
  void dispose() {
    _dayFocus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (!_dayFocus.hasFocus || event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      LogicalKeyboardKey.arrowUp => -7,
      LogicalKeyboardKey.arrowDown => 7,
      _ => 0,
    };
    if (step == 0) return KeyEventResult.ignored;
    widget.onSelected(CalendarNavigation.addDays(widget.selected, step));
    // The focus node moves to the newly selected cell: keep it focused.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _dayFocus.requestFocus();
    });
    return KeyEventResult.handled;
  }

  @override
  void didUpdateWidget(MiniMonthCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!CalendarNavigation.isSameDay(oldWidget.selected, widget.selected)) {
      _month = DateTime.utc(widget.selected.year, widget.selected.month);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final format = CalendarFormat(locale);
    final theme = Theme.of(context);
    final colors = WColors.of(context);
    final days = CalendarNavigation.monthGrid(
      _month,
      weekStart: widget.weekStart,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                format.monthTitle(_month),
                style: theme.textTheme.titleSmall,
              ),
            ),
            IconButton(
              tooltip: l10n.actionPrevious,
              iconSize: 20,
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(
                () => _month = CalendarNavigation.addMonths(_month, -1),
              ),
              icon: const Icon(Icons.chevron_left),
            ),
            IconButton(
              tooltip: l10n.actionNext,
              iconSize: 20,
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(
                () => _month = CalendarNavigation.addMonths(_month, 1),
              ),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        const SizedBox(height: WTokens.space2),
        Row(
          children: [
            for (final name in format.weekdayShort(weekStart: widget.weekStart))
              Expanded(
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
          ],
        ),
        const SizedBox(height: WTokens.space1),
        Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _onKey,
          child: Column(
            children: [
              for (var row = 0; row < 6; row++)
                Row(
                  children: [
                    for (final day in days.skip(row * 7).take(7))
                      Expanded(
                        child: _DayCell(
                          day: day,
                          inMonth: day.month == _month.month,
                          isToday: CalendarNavigation.isSameDay(
                            day,
                            widget.today,
                          ),
                          isSelected: CalendarNavigation.isSameDay(
                            day,
                            widget.selected,
                          ),
                          focusNode: _isTabStop(day, days) ? _dayFocus : null,
                          label: format.dayLabel(day),
                          onTap: () => widget.onSelected(day),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

extension on _MiniMonthCalendarState {
  /// The selected day, or the first of the shown month when the selection
  /// is elsewhere.
  bool _isTabStop(DateTime day, List<DateTime> days) {
    final shown = days.any(
      (d) => CalendarNavigation.isSameDay(d, widget.selected),
    );
    return shown
        ? CalendarNavigation.isSameDay(day, widget.selected)
        : CalendarNavigation.isSameDay(day, _month);
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.inMonth,
    required this.isToday,
    required this.isSelected,
    required this.label,
    required this.onTap,
    this.focusNode,
  });

  /// Set on the one day that takes keyboard focus.
  final FocusNode? focusNode;

  final DateTime day;
  final bool inMonth;
  final bool isToday;
  final bool isSelected;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = WColors.of(context);
    final p = colors.palette;
    final textColor = isSelected
        ? const Color(0xFFFFFFFF)
        : !inMonth
        ? p.textMuted
        : p.textPrimary;

    final semanticsLabel = isSelected
        ? l10n.selectedDay(label)
        : isToday
        ? l10n.todayDay(label)
        : label;

    return Semantics(
      button: true,
      selected: isSelected,
      label: semanticsLabel,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.all(1),
        child: AspectRatio(
          aspectRatio: 1,
          child: Material(
            color: isSelected ? p.primary : Colors.transparent,
            shape: CircleBorder(
              side: isToday && !isSelected
                  ? BorderSide(color: p.primary, width: 1.5)
                  : BorderSide.none,
            ),
            child: InkWell(
              customBorder: const CircleBorder(),
              focusNode: focusNode,
              canRequestFocus: focusNode != null,
              onTap: onTap,
              child: Center(
                child: Text(
                  '${day.day}',
                  style: Theme.of(context).textTheme.labelMedium!.copyWith(
                    color: textColor,
                    fontWeight: isToday || isSelected ? FontWeight.w600 : null,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
