import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/layout/breakpoints.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/tokens.dart';
import '../../../../core/time/zone.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../events/domain/occurrence.dart';
import '../../../events/presentation/event_actions.dart';
import '../../application/calendar_controller.dart';
import '../../application/calendar_settings.dart';
import '../../domain/calendar_navigation.dart';
import '../../domain/timeline_layout.dart';
import '../calendar_format.dart';
import 'event_tile.dart';

/// Day/week timeline (docs/UX_SPEC.md S01/S02, §4): 24 h ruler, one column
/// per day, all-day lane, overlap columns, current-time line, slot creation
/// and drag/resize with snapping (mouse: drag; touch: long-press then drag).
class TimelineView extends ConsumerStatefulWidget {
  const TimelineView({
    required this.days,
    required this.occurrences,
    super.key,
  });

  /// Naive dates, consecutive.
  final List<DateTime> days;
  final List<EventOccurrence> occurrences;

  @override
  ConsumerState<TimelineView> createState() => _TimelineViewState();
}

enum _DragMode { move, resize }

final class _Drag {
  _Drag(this.occurrence, this.mode, this.originMinutes);

  final EventOccurrence occurrence;
  final _DragMode mode;

  /// Pointer position at drag start, minutes from the first visible day.
  final int originMinutes;
  late DateTime start = occurrence.start;
  late DateTime end = occurrence.end;

  bool get changed => start != occurrence.start || end != occurrence.end;
}

class _TimelineViewState extends ConsumerState<TimelineView> {
  final _scroll = ScrollController();
  final _areaKey = GlobalKey();
  Timer? _ticker;
  bool _scrolledInitially = false;
  double _hourHeight = 60;
  _Drag? _drag;

  @override
  void initState() {
    super.initState();
    // The current-time line moves once a minute.
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToStart(CalendarSettings settings) {
    if (_scrolledInitially) return;
    _scrolledInitially = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      // A little headroom so the first hour label is not cut off.
      final target = settings.dayStartHour * _hourHeight - WTokens.space4;
      _scroll.jumpTo(target.clamp(0, _scroll.position.maxScrollExtent));
    });
  }

  // ------------------------------------------------------------- geometry

  /// Pointer position as (day index, minute of day) in the columns area.
  (int, int)? _hit(Offset global) {
    final box = _areaKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final local = box.globalToLocal(global);
    final columnWidth = box.size.width / widget.days.length;
    final day = (local.dx / columnWidth).floor().clamp(
      0,
      widget.days.length - 1,
    );
    final minute = (local.dy / _hourHeight * 60).round().clamp(0, 24 * 60);
    return (day, minute);
  }

  int _total((int, int) hit) => hit.$1 * 24 * 60 + hit.$2;

  DateTime _wallAt((int, int) hit) =>
      widget.days[hit.$1].add(Duration(minutes: hit.$2));

  // ------------------------------------------------------------- gestures

  void _createAt(Offset global, CalendarSettings settings) {
    final hit = _hit(global);
    if (hit == null) return;
    final minute = (hit.$2 ~/ settings.snapMinutes) * settings.snapMinutes;
    final start = widget.days[hit.$1].add(Duration(minutes: minute));
    unawaited(
      openNewEvent(
        context,
        ref,
        start: start,
        end: start.add(const Duration(hours: 1)),
      ),
    );
  }

  void _dragStart(EventOccurrence o, _DragMode mode, Offset global) {
    final hit = _hit(global);
    if (hit == null) return;
    setState(() => _drag = _Drag(o, mode, _total(hit)));
  }

  void _dragUpdate(Offset global, int snap) {
    final drag = _drag;
    final hit = _hit(global);
    if (drag == null || hit == null) return;
    final o = drag.occurrence;
    setState(() {
      if (drag.mode == _DragMode.move) {
        final delta = Duration(minutes: _total(hit) - drag.originMinutes);
        drag.start = snapWall(o.start.add(delta), snap);
        drag.end = drag.start.add(o.duration);
      } else {
        final end = snapWall(_wallAt(hit), snap);
        final minimum = o.start.add(Duration(minutes: snap));
        drag.end = end.isBefore(minimum) ? minimum : end;
      }
    });
  }

  Future<void> _dragEnd() async {
    final drag = _drag;
    setState(() => _drag = null);
    if (drag == null || !drag.changed) return;
    await moveOccurrence(context, ref, drag.occurrence, drag.start, drag.end);
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(calendarSettingsProvider);
    final now = ref.watch(wallNowProvider)();
    final compact =
        LayoutSize.of(MediaQuery.sizeOf(context).width) == LayoutSize.compact;
    final gutter = compact
        ? WTokens.mobileTimeGutterPx
        : WTokens.desktopTimeGutterPx;
    final minBlock = compact
        ? WTokens.eventMinHeightMobilePx
        : WTokens.eventMinHeightDesktopPx;

    final allDay = widget.occurrences.where((o) => o.isAllDay).toList();
    final timed = widget.occurrences.where((o) => !o.isAllDay).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.days.length > 1)
          _DayHeader(days: widget.days, gutter: gutter, today: now),
        _AllDayLane(
          days: widget.days,
          occurrences: allDay,
          gutter: gutter,
          maxRows: compact ? 2 : 3,
        ),
        const Divider(),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final visibleHours = settings.dayEndHour - settings.dayStartHour;
              _hourHeight = (constraints.maxHeight / visibleHours).clamp(
                40.0,
                120.0,
              );
              _scrollToStart(settings);
              return SingleChildScrollView(
                controller: _scroll,
                child: SizedBox(
                  height: 24 * _hourHeight,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _TimeRuler(
                        width: gutter,
                        hourHeight: _hourHeight,
                        use24h: settings.use24h,
                        now:
                            widget.days.any(
                              (d) => CalendarNavigation.isSameDay(d, now),
                            )
                            ? now
                            : null,
                      ),
                      Expanded(
                        child: _buildColumns(
                          context,
                          settings,
                          timed,
                          now,
                          minBlock,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildColumns(
    BuildContext context,
    CalendarSettings settings,
    List<EventOccurrence> timed,
    DateTime now,
    double minBlock,
  ) {
    final colors = WColors.of(context);
    final days = widget.days;
    final todayIndex = days.indexWhere(
      (d) => CalendarNavigation.isSameDay(d, now),
    );
    final drag = _drag;

    return LayoutBuilder(
      key: _areaKey,
      builder: (context, constraints) {
        final columnWidth = constraints.maxWidth / days.length;
        final minMinutes = (minBlock / _hourHeight * 60).ceil();
        final children = <Widget>[];

        for (var i = 0; i < days.length; i++) {
          final dayStart = days[i];
          final dayEnd = CalendarNavigation.addDays(dayStart, 1);
          final spans = <TimelineSpan<(EventOccurrence, int, int)>>[];
          for (final o in timed) {
            final zeroLength = o.end == o.start;
            if (!o.start.isBefore(dayEnd)) continue;
            if (!(o.end.isAfter(dayStart) ||
                (zeroLength && !o.start.isBefore(dayStart)))) {
              continue;
            }
            final s = o.start.isBefore(dayStart) ? dayStart : o.start;
            final e = o.end.isAfter(dayEnd) ? dayEnd : o.end;
            final sm = s.difference(dayStart).inMinutes;
            final em = e.difference(dayStart).inMinutes;
            spans.add(
              TimelineSpan(
                value: (o, sm, em),
                id: o.id,
                start: sm,
                end: math.max(em, sm + minMinutes),
              ),
            );
          }
          for (final placed in layoutOverlaps(spans)) {
            final (o, sm, em) = placed.span.value;
            const gap = 2.0;
            final usable = columnWidth - 6; // free strip for slot taps
            final width = usable / placed.columns;
            final top = sm / 60 * _hourHeight;
            final height = math.max((em - sm) / 60 * _hourHeight, minBlock);
            children.add(
              Positioned(
                left: i * columnWidth + placed.column * width + gap / 2,
                top: top + 1,
                width: width - gap,
                height: height - 2,
                child: Opacity(
                  opacity: drag?.occurrence.id == o.id ? 0.35 : 1,
                  child: _DraggableBlock(
                    occurrence: o,
                    onTap: () => openEventDetails(context, ref, o),
                    onDragStart: (mode, global) => _dragStart(o, mode, global),
                    onDragUpdate: (global) =>
                        _dragUpdate(global, settings.snapMinutes),
                    onDragEnd: _dragEnd,
                    child: EventTile(
                      occurrence: o,
                      height: height - 2,
                      use24h: settings.use24h,
                    ),
                  ),
                ),
              ),
            );
          }
        }

        if (drag != null) {
          children.addAll(
            _ghost(drag, columnWidth, settings.use24h, colors, minBlock),
          );
        }

        if (todayIndex >= 0) {
          final top =
              now.difference(days[todayIndex]).inMinutes / 60 * _hourHeight;
          children.add(
            Positioned(
              left: todayIndex * columnWidth - 4,
              top: top - 4,
              width: columnWidth + 4,
              height: 8,
              child: IgnorePointer(
                child: CustomPaint(painter: _NowLinePainter(colors.danger)),
              ),
            ),
          );
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          // Tapping a free slot is a pointer shortcut; screen readers create
          // events with the "Создать событие" button instead.
          excludeFromSemantics: true,
          onTapUp: (d) => _createAt(d.globalPosition, settings),
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _GridPainter(
                    days: days.length,
                    hourHeight: _hourHeight,
                    gridMinutes: settings.gridMinutes,
                    line: colors.palette.border,
                    todayColumn: todayIndex,
                    todayTint: colors.palette.primary.withValues(alpha: 0.04),
                  ),
                ),
              ),
              ...children,
            ],
          ),
        );
      },
    );
  }

  List<Widget> _ghost(
    _Drag drag,
    double columnWidth,
    bool use24h,
    WColors colors,
    double minBlock,
  ) {
    final result = <Widget>[];
    final locale = Localizations.localeOf(context).toLanguageTag();
    final label = CalendarFormat(locale)
        .timeRange(drag.start, drag.end, use24h: use24h);
    for (var i = 0; i < widget.days.length; i++) {
      final dayStart = widget.days[i];
      final dayEnd = CalendarNavigation.addDays(dayStart, 1);
      if (!drag.start.isBefore(dayEnd) || !drag.end.isAfter(dayStart)) {
        continue;
      }
      final s = drag.start.isBefore(dayStart) ? dayStart : drag.start;
      final e = drag.end.isAfter(dayEnd) ? dayEnd : drag.end;
      final top = s.difference(dayStart).inMinutes / 60 * _hourHeight;
      final height = math.max(
        e.difference(s).inMinutes / 60 * _hourHeight,
        minBlock,
      );
      result.add(
        Positioned(
          left: i * columnWidth + 1,
          top: top,
          width: columnWidth - 6,
          height: height,
          child: IgnorePointer(
            child: Container(
              decoration: BoxDecoration(
                color: colors.tint(drag.occurrence.look.color),
                border: Border.all(color: colors.palette.focus, width: 2),
                borderRadius: BorderRadius.circular(WTokens.radiusEvent),
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: WTokens.space2,
                vertical: 2,
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: Theme.of(context).textTheme.labelMedium!.copyWith(
                  color: colors.palette.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      );
    }
    return result;
  }
}

/// Event block gestures: tap opens; mouse drags move (bottom edge resizes);
/// on touch a long press starts the drag so scrolling stays reliable.
class _DraggableBlock extends StatelessWidget {
  const _DraggableBlock({
    required this.occurrence,
    required this.onTap,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.child,
  });

  final EventOccurrence occurrence;
  final VoidCallback onTap;
  final void Function(_DragMode mode, Offset global) onDragStart;
  final ValueChanged<Offset> onDragUpdate;
  final VoidCallback onDragEnd;
  final Widget child;

  static const _mouseResizeZone = 8.0;
  static const _touchResizeZone = 16.0;

  @override
  Widget build(BuildContext context) {
    _DragMode modeFor(Offset local, double zone) {
      final box = context.findRenderObject() as RenderBox?;
      final height = box?.size.height ?? 0;
      return local.dy >= height - zone ? _DragMode.resize : _DragMode.move;
    }

    return RawGestureDetector(
      gestures: {
        PanGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<PanGestureRecognizer>(
              () => PanGestureRecognizer(
                supportedDevices: const {PointerDeviceKind.mouse},
              ),
              (r) {
                r
                  ..onStart = ((d) => onDragStart(
                    modeFor(d.localPosition, _mouseResizeZone),
                    d.globalPosition,
                  ))
                  ..onUpdate = ((d) => onDragUpdate(d.globalPosition))
                  ..onEnd = ((_) => onDragEnd())
                  ..onCancel = onDragEnd;
              },
            ),
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
              () => LongPressGestureRecognizer(
                supportedDevices: const {
                  PointerDeviceKind.touch,
                  PointerDeviceKind.stylus,
                },
              ),
              (r) {
                r
                  ..onLongPressStart = ((d) => onDragStart(
                    modeFor(d.localPosition, _touchResizeZone),
                    d.globalPosition,
                  ))
                  ..onLongPressMoveUpdate = ((d) =>
                      onDragUpdate(d.globalPosition))
                  ..onLongPressEnd = ((_) => onDragEnd())
                  ..onLongPressCancel = onDragEnd;
              },
            ),
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(WTokens.radiusEvent),
              child: child,
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: _mouseResizeZone,
            child: const MouseRegion(cursor: SystemMouseCursors.resizeRow),
          ),
        ],
      ),
    );
  }
}

class _DayHeader extends ConsumerWidget {
  const _DayHeader({
    required this.days,
    required this.gutter,
    required this.today,
  });

  final List<DateTime> days;
  final double gutter;
  final DateTime today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = WColors.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final format = CalendarFormat(locale);
    final names = {
      for (final d in days) d: format.weekdayShort(weekStart: d.weekday).first,
    };
    return Padding(
      padding: EdgeInsets.only(left: gutter),
      child: Row(
        children: [
          for (final day in days)
            Expanded(
              child: Semantics(
                button: true,
                label: format.dayLabel(day),
                excludeSemantics: true,
                child: InkWell(
                  onTap: () => ref
                      .read(calendarControllerProvider.notifier)
                      .open(day, CalendarView.day),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: WTokens.space2,
                    ),
                    child: Column(
                      children: [
                        Text(
                          names[day]!,
                          style: theme.textTheme.labelSmall!.copyWith(
                            color: colors.palette.textMuted,
                          ),
                        ),
                        const SizedBox(height: 2),
                        _DayNumber(
                          day: day,
                          isToday: CalendarNavigation.isSameDay(day, today),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DayNumber extends StatelessWidget {
  const _DayNumber({required this.day, required this.isToday});

  final DateTime day;
  final bool isToday;

  @override
  Widget build(BuildContext context) {
    final colors = WColors.of(context);
    return Container(
      width: 32,
      height: 32,
      alignment: Alignment.center,
      decoration: isToday
          ? BoxDecoration(color: colors.palette.primary, shape: BoxShape.circle)
          : null,
      child: Text(
        '${day.day}',
        style: Theme.of(context).textTheme.titleSmall!.copyWith(
          color: isToday ? const Color(0xFFFFFFFF) : colors.palette.textPrimary,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// All-day events at the top of each day (docs/ACCEPTANCE_CRITERIA.md).
class _AllDayLane extends ConsumerWidget {
  const _AllDayLane({
    required this.days,
    required this.occurrences,
    required this.gutter,
    required this.maxRows,
  });

  final List<DateTime> days;
  final List<EventOccurrence> occurrences;
  final double gutter;
  final int maxRows;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (occurrences.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final colors = WColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: WTokens.space1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: gutter,
            child: Padding(
              padding: const EdgeInsets.only(top: 4, right: 4),
              child: Text(
                l10n.allDayShort,
                textAlign: TextAlign.right,
                style: theme.textTheme.labelSmall!.copyWith(
                  color: colors.palette.textMuted,
                ),
              ),
            ),
          ),
          for (final day in days)
            Expanded(child: _allDayColumn(context, ref, day, l10n)),
        ],
      ),
    );
  }

  Widget _allDayColumn(
    BuildContext context,
    WidgetRef ref,
    DateTime day,
    AppLocalizations l10n,
  ) {
    final next = CalendarNavigation.addDays(day, 1);
    final items = occurrences
        .where((o) => o.start.isBefore(next) && o.end.isAfter(day))
        .toList();
    final shown = items.length > maxRows ? maxRows - 1 : items.length;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final o in items.take(shown))
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: SizedBox(
                height: 24,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(WTokens.radiusEvent),
                    onTap: () => openEventDetails(context, ref, o),
                    child: EventTile(occurrence: o, height: 24, use24h: true),
                  ),
                ),
              ),
            ),
          if (items.length > shown)
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 24),
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => ref
                  .read(calendarControllerProvider.notifier)
                  .open(day, CalendarView.day),
              child: Text(l10n.moreCount(items.length - shown)),
            ),
        ],
      ),
    );
  }
}

class _TimeRuler extends StatelessWidget {
  const _TimeRuler({
    required this.width,
    required this.hourHeight,
    required this.use24h,
    required this.now,
  });

  final double width;
  final double hourHeight;
  final bool use24h;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final colors = WColors.of(context);
    final style = AppTheme.timeLabel(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final format = CalendarFormat(locale);
    final now = this.now;
    return ExcludeSemantics(
      child: SizedBox(
        width: width,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            for (var h = 1; h < 24; h++)
              Positioned(
                top: h * hourHeight - 8,
                right: WTokens.space2,
                child: Text(format.hour(h, use24h: use24h), style: style),
              ),
            if (now != null)
              Positioned(
                top: (now.hour * 60 + now.minute) / 60 * hourHeight - 9,
                right: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(
                    color: colors.danger,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    format.time(now, use24h: use24h),
                    style: style.copyWith(color: const Color(0xFFFFFFFF)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  _GridPainter({
    required this.days,
    required this.hourHeight,
    required this.gridMinutes,
    required this.line,
    required this.todayColumn,
    required this.todayTint,
  });

  final int days;
  final double hourHeight;
  final int gridMinutes;
  final Color line;
  final int todayColumn;
  final Color todayTint;

  @override
  void paint(Canvas canvas, Size size) {
    final columnWidth = size.width / days;
    if (todayColumn >= 0 && days > 1) {
      canvas.drawRect(
        Rect.fromLTWH(todayColumn * columnWidth, 0, columnWidth, size.height),
        Paint()..color = todayTint,
      );
    }
    final major = Paint()
      ..color = line
      ..strokeWidth = 1;
    final minor = Paint()
      ..color = line.withValues(alpha: line.a * 0.5)
      ..strokeWidth = 1;
    for (var m = gridMinutes; m < 24 * 60; m += gridMinutes) {
      final y = (m / 60 * hourHeight).roundToDouble() + 0.5;
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        m % 60 == 0 ? major : minor,
      );
    }
    for (var i = 0; i <= days; i++) {
      final x = (i * columnWidth).roundToDouble() + 0.5;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), major);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) =>
      old.days != days ||
      old.hourHeight != hourHeight ||
      old.gridMinutes != gridMinutes ||
      old.line != line ||
      old.todayColumn != todayColumn ||
      old.todayTint != todayTint;
}

class _NowLinePainter extends CustomPainter {
  _NowLinePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2;
    final y = size.height / 2;
    canvas
      ..drawCircle(Offset(4, y), 4, paint)
      ..drawLine(Offset(4, y), Offset(size.width, y), paint);
  }

  @override
  bool shouldRepaint(_NowLinePainter old) => old.color != color;
}
