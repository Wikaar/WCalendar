import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/layout/breakpoints.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/category_colors.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/zone.dart';
import '../../../data/providers.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../calendar/application/calendar_settings.dart';
import '../../calendar/domain/calendar_navigation.dart';
import '../../calendar/presentation/calendar_format.dart';
import '../../calendar/presentation/calendar_labels.dart';
import '../domain/event_draft.dart';
import '../domain/recurrence.dart';
import 'event_texts.dart';

sealed class EditorResult {
  const EditorResult();
}

final class EditorSaved extends EditorResult {
  const EditorSaved(this.draft);
  final EventDraft draft;
}

final class EditorDelete extends EditorResult {
  const EditorDelete();
}

final class EditorDuplicate extends EditorResult {
  const EditorDuplicate();
}

/// Event editor (docs/UX_SPEC.md S05): full-screen on phones, a dialog on
/// larger screens. Returns null when closed without saving.
Future<EditorResult?> showEventEditor(
  BuildContext context, {
  required EventDraft draft,
  required bool isNew,
  bool isSeriesInstance = false,
}) {
  final compact =
      LayoutSize.of(MediaQuery.sizeOf(context).width) == LayoutSize.compact;
  final editor = EventEditor(
    draft: draft,
    isNew: isNew,
    isSeriesInstance: isSeriesInstance,
    fullScreen: compact,
  );
  if (compact) {
    return Navigator.of(context).push<EditorResult>(
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => editor),
    );
  }
  return showDialog<EditorResult>(
    context: context,
    builder: (context) => Dialog(
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 600,
          maxHeight: MediaQuery.sizeOf(context).height * 0.9,
        ),
        child: editor,
      ),
    ),
  );
}

class EventEditor extends ConsumerStatefulWidget {
  const EventEditor({
    required this.draft,
    required this.isNew,
    required this.fullScreen,
    this.isSeriesInstance = false,
    super.key,
  });

  final EventDraft draft;
  final bool isNew;
  final bool fullScreen;

  /// An edited instance of a series: the repeat rule belongs to the series.
  final bool isSeriesInstance;

  @override
  ConsumerState<EventEditor> createState() => _EventEditorState();
}

class _EventEditorState extends ConsumerState<EventEditor> {
  late final EventDraft d = widget.draft.copy();
  late final _title = TextEditingController(text: d.title);
  late final _location = TextEditingController(text: d.location ?? '');
  late final _description = TextEditingController(text: d.description ?? '');
  late final _url = TextEditingController(text: d.url ?? '');
  DraftError? _error;

  @override
  void dispose() {
    _title.dispose();
    _location.dispose();
    _description.dispose();
    _url.dispose();
    super.dispose();
  }

  void _save() {
    d
      ..title = _title.text
      ..location = _location.text
      ..description = _description.text
      ..url = _url.text;
    final error = d.validate();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(EditorSaved(d));
  }

  // ---------------------------------------------------------------- dates

  Future<DateTime?> _pickDate(DateTime initial) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(initial.year, initial.month, initial.day),
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
    );
    return picked == null
        ? null
        : DateTime.utc(picked.year, picked.month, picked.day);
  }

  Future<TimeOfDay?> _pickTime(DateTime initial, bool use24h) => showTimePicker(
    context: context,
    initialTime: TimeOfDay(hour: initial.hour, minute: initial.minute),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: use24h),
      child: child!,
    ),
  );

  DateTime _withDate(DateTime wall, DateTime date) =>
      DateTime.utc(date.year, date.month, date.day, wall.hour, wall.minute);

  DateTime _withTime(DateTime wall, TimeOfDay time) =>
      DateTime.utc(wall.year, wall.month, wall.day, time.hour, time.minute);

  /// Moving the start keeps the duration.
  void _setStart(DateTime start) {
    final length = d.end.difference(d.start);
    setState(() {
      d
        ..start = start
        ..end = start.add(length);
      _error = null;
    });
  }

  void _setEnd(DateTime end) => setState(() {
    d.end = end;
    _error = null;
  });

  void _setAllDay(bool allDay) {
    setState(() {
      if (allDay && !d.isAllDay) {
        final first = CalendarNavigation.dateOnly(d.start);
        var last = CalendarNavigation.dateOnly(d.end);
        if (d.end.isAfter(last) || !last.isAfter(first)) {
          last = CalendarNavigation.addDays(last, 1);
        }
        d
          ..start = first
          ..end = last.isAfter(first)
              ? last
              : CalendarNavigation.addDays(first, 1);
      } else if (!allDay && d.isAllDay) {
        final start = d.start.add(const Duration(hours: 9));
        d
          ..start = start
          ..end = start.add(const Duration(hours: 1));
      }
      d.isAllDay = allDay;
      _error = null;
    });
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final title = widget.isNew ? l10n.newEventTitle : l10n.editEventTitle;

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(
        WTokens.space2,
        WTokens.space2,
        WTokens.space4,
        WTokens.space2,
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: l10n.actionClose,
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.close),
          ),
          const SizedBox(width: WTokens.space2),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, style: theme.textTheme.titleLarge),
            ),
          ),
          FilledButton(onPressed: _save, child: Text(l10n.actionSave)),
        ],
      ),
    );

    final body = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const Divider(),
          Flexible(child: _form(context, l10n)),
          if (!widget.isNew) ...[
            const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: WTokens.space4,
                vertical: WTokens.space2,
              ),
              child: Wrap(
                spacing: WTokens.space2,
                alignment: WrapAlignment.end,
                children: [
                  TextButton.icon(
                    onPressed: () =>
                        Navigator.of(context).pop(const EditorDuplicate()),
                    icon: const Icon(Icons.copy_outlined),
                    label: Text(l10n.actionDuplicate),
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: WColors.of(context).danger,
                    ),
                    onPressed: () =>
                        Navigator.of(context).pop(const EditorDelete()),
                    icon: const Icon(Icons.delete_outline),
                    label: Text(l10n.actionDelete),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );

    if (!widget.fullScreen) return body;
    return Scaffold(body: SafeArea(child: body));
  }

  Widget _form(BuildContext context, AppLocalizations l10n) {
    final settings = ref.watch(calendarSettingsProvider);
    final calendars = ref.watch(calendarsProvider).value ?? const [];
    final categories = ref.watch(categoriesProvider).value ?? const [];
    final zone = ref.watch(displayZoneProvider);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final format = CalendarFormat(locale);
    final colors = WColors.of(context);
    final theme = Theme.of(context);
    const gap = SizedBox(height: WTokens.space4);

    String? fieldError(DraftError e) => _error == e ? e.message(l10n) : null;

    Widget dateTimeRow(String label, DateTime value, {required bool isEnd}) {
      final shown = d.isAllDay && isEnd
          ? CalendarNavigation.addDays(value, -1)
          : value;
      return Row(
        children: [
          SizedBox(
            width: 72,
            child: Text(label, style: theme.textTheme.bodyMedium),
          ),
          Expanded(
            child: OutlinedButton(
              onPressed: () async {
                final date = await _pickDate(shown);
                if (date == null) return;
                if (d.isAllDay) {
                  isEnd
                      ? _setEnd(CalendarNavigation.addDays(date, 1))
                      : _setStart(date);
                } else {
                  isEnd
                      ? _setEnd(_withDate(value, date))
                      : _setStart(_withDate(value, date));
                }
              },
              child: Text(
                CalendarFormat.capitalize(format.shortDate(shown)),
                semanticsLabel: '$label: ${format.dayLabel(shown)}',
              ),
            ),
          ),
          if (!d.isAllDay) ...[
            const SizedBox(width: WTokens.space2),
            OutlinedButton(
              onPressed: () async {
                final time = await _pickTime(value, settings.use24h);
                if (time == null) return;
                isEnd
                    ? _setEnd(_withTime(value, time))
                    : _setStart(_withTime(value, time));
              },
              child: Text(format.time(value, use24h: settings.use24h)),
            ),
          ],
        ],
      );
    }

    final calendarIds = calendars.map((c) => c.id).toSet();
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.all(WTokens.space4),
      children: [
        TextField(
          controller: _title,
          autofocus: widget.isNew,
          textInputAction: TextInputAction.done,
          textCapitalization: TextCapitalization.sentences,
          onSubmitted: (_) => _save(),
          onChanged: (_) {
            if (_error == DraftError.titleRequired) {
              setState(() => _error = null);
            }
          },
          decoration: InputDecoration(
            labelText: l10n.fieldTitle,
            errorText: fieldError(DraftError.titleRequired),
          ),
        ),
        gap,
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.allDay),
          value: d.isAllDay,
          onChanged: _setAllDay,
        ),
        dateTimeRow(l10n.fieldStart, d.start, isEnd: false),
        const SizedBox(height: WTokens.space2),
        dateTimeRow(l10n.fieldEnd, d.end, isEnd: true),
        if (fieldError(DraftError.endBeforeStart) case final message?)
          Padding(
            padding: const EdgeInsets.only(top: WTokens.space2),
            child: Text(
              message,
              style: theme.textTheme.bodySmall!.copyWith(color: colors.danger),
            ),
          ),
        if (!d.isAllDay)
          Padding(
            padding: const EdgeInsets.only(top: WTokens.space2),
            child: Text(
              l10n.timeZoneInfo(zone.id),
              style: theme.textTheme.bodySmall!.copyWith(
                color: colors.palette.textMuted,
              ),
            ),
          ),
        gap,
        if (!widget.isSeriesInstance) ...[
          _RepeatEditor(
            rule: d.rule,
            start: d.start,
            error: fieldError(DraftError.untilBeforeStart),
            onChanged: (rule) => setState(() {
              d.rule = rule;
              _error = null;
            }),
          ),
          gap,
        ],
        _RemindersEditor(
          minutes: d.reminderMinutes,
          allDay: d.isAllDay,
          onChanged: (list) => setState(() => d.reminderMinutes = list),
        ),
        gap,
        if (calendars.isNotEmpty)
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: calendarIds.contains(d.calendarId)
                ? d.calendarId
                : null,
            decoration: InputDecoration(labelText: l10n.fieldCalendar),
            items: [
              for (final c in calendars)
                if (!c.isArchived || c.id == d.calendarId)
                  DropdownMenuItem(
                    value: c.id,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _Dot(CategoryColors.fromHex(c.colorHex)),
                        const SizedBox(width: WTokens.space2),
                        Flexible(
                          child: Text(c.name, overflow: TextOverflow.ellipsis),
                        ),
                      ],
                    ),
                  ),
            ],
            onChanged: (id) =>
                setState(() => d.calendarId = id ?? d.calendarId),
          ),
        gap,
        Text(l10n.fieldCategory, style: theme.textTheme.labelLarge),
        const SizedBox(height: WTokens.space2),
        Wrap(
          spacing: WTokens.space2,
          runSpacing: WTokens.space2,
          children: [
            ChoiceChip(
              label: Text(l10n.categoryNone),
              selected: d.categoryId == null,
              onSelected: (_) => setState(() => d.categoryId = null),
            ),
            for (final c in categories)
              ChoiceChip(
                avatar: _Dot(CategoryColors.fromHex(c.colorHex)),
                label: Text(c.name),
                selected: d.categoryId == c.id,
                onSelected: (_) => setState(() => d.categoryId = c.id),
              ),
          ],
        ),
        gap,
        Text(l10n.fieldColor, style: theme.textTheme.labelLarge),
        const SizedBox(height: WTokens.space2),
        ColorChoice(
          selectedHex: d.colorOverrideHex,
          allowNone: true,
          noneLabel: l10n.colorFromCategory,
          onChanged: (hex) => setState(() => d.colorOverrideHex = hex),
        ),
        gap,
        DropdownButtonFormField<EventStatus>(
          initialValue: d.status,
          decoration: InputDecoration(labelText: l10n.fieldStatus),
          items: [
            for (final s in EventStatus.values)
              DropdownMenuItem(value: s, child: Text(s.label(l10n))),
          ],
          onChanged: (s) => setState(() => d.status = s ?? d.status),
        ),
        gap,
        TextField(
          controller: _location,
          decoration: InputDecoration(
            labelText: l10n.fieldLocation,
            prefixIcon: const Icon(Icons.place_outlined),
          ),
        ),
        gap,
        TextField(
          controller: _description,
          minLines: 2,
          maxLines: 6,
          keyboardType: TextInputType.multiline,
          decoration: InputDecoration(labelText: l10n.fieldDescription),
        ),
        gap,
        TextField(
          controller: _url,
          keyboardType: TextInputType.url,
          onChanged: (_) {
            if (_error == DraftError.invalidUrl) setState(() => _error = null);
          },
          decoration: InputDecoration(
            labelText: l10n.fieldUrl,
            prefixIcon: const Icon(Icons.link),
            errorText: fieldError(DraftError.invalidUrl),
          ),
        ),
      ],
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot(this.color);

  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
    width: 10,
    height: 10,
    decoration: BoxDecoration(
      color: WColors.of(context).stripe(color ?? WCategory.work.color),
      shape: BoxShape.circle,
    ),
  );
}

/// Picks one of the eight palette colors (single palette rule,
/// design/DESIGN_SYSTEM.md). Each swatch is labelled with its category name
/// for screen readers.
class ColorChoice extends StatelessWidget {
  const ColorChoice({
    required this.selectedHex,
    required this.onChanged,
    this.allowNone = false,
    this.noneLabel,
    super.key,
  });

  final String? selectedHex;
  final ValueChanged<String?> onChanged;
  final bool allowNone;
  final String? noneLabel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = WColors.of(context);
    return Wrap(
      spacing: WTokens.space2,
      runSpacing: WTokens.space2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (allowNone)
          ChoiceChip(
            label: Text(noneLabel ?? ''),
            selected: selectedHex == null,
            onSelected: (_) => onChanged(null),
          ),
        for (final category in WCategory.values)
          Builder(
            builder: (context) {
              final hex = CategoryColors.toHex(category.color);
              final selected = selectedHex?.toUpperCase() == hex;
              return Semantics(
                button: true,
                selected: selected,
                label: l10n.colorNamed(category.label(l10n)),
                excludeSemantics: true,
                child: Tooltip(
                  message: category.label(l10n),
                  child: InkResponse(
                    onTap: () => onChanged(hex),
                    radius: 20,
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: colors.stripe(category.color),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected
                              ? colors.palette.textPrimary
                              : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      child: selected
                          ? const Icon(
                              Icons.check,
                              size: 18,
                              color: Color(0xFFFFFFFF),
                            )
                          : null,
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

/// Repeat: frequency, interval, weekdays and the end of the series.
class _RepeatEditor extends ConsumerWidget {
  const _RepeatEditor({
    required this.rule,
    required this.start,
    required this.onChanged,
    this.error,
  });

  final RecurrenceRule? rule;
  final DateTime start;
  final ValueChanged<RecurrenceRule?> onChanged;
  final String? error;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final settings = ref.watch(calendarSettingsProvider);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final format = CalendarFormat(locale);
    final rule = this.rule;

    final frequency = DropdownButtonFormField<Frequency?>(
      initialValue: rule?.frequency,
      decoration: InputDecoration(labelText: l10n.fieldRepeat),
      items: [
        DropdownMenuItem(value: null, child: Text(l10n.repeatNone)),
        for (final f in Frequency.values)
          DropdownMenuItem(value: f, child: Text(f.everyLabel(l10n))),
      ],
      onChanged: (f) => onChanged(
        f == null
            ? null
            : RecurrenceRule(
                frequency: f,
                interval: rule?.interval ?? 1,
                weekdays: f == Frequency.weekly ? {start.weekday} : const {},
                count: rule?.count,
                until: rule?.until,
                untilIsDate: rule?.untilIsDate ?? false,
              ),
      ),
    );
    if (rule == null) return frequency;

    final weekdayNames = format.weekdayShort(weekStart: settings.weekStart);
    int weekdayAt(int i) => (settings.weekStart - 1 + i) % 7 + 1;
    final days = rule.weekdays.isEmpty ? {start.weekday} : rule.weekdays;
    final endKind = rule.count != null
        ? 2
        : rule.until != null
        ? 1
        : 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        frequency,
        const SizedBox(height: WTokens.space3),
        Row(
          children: [
            Expanded(
              child: Text(
                recurrenceSummary(l10n, format, rule),
                style: theme.textTheme.bodyMedium,
              ),
            ),
            IconButton(
              tooltip: l10n.intervalDecrease,
              onPressed: rule.interval > 1
                  ? () => onChanged(rule.copyWith(interval: rule.interval - 1))
                  : null,
              icon: const Icon(Icons.remove),
            ),
            Text('${rule.interval}', style: theme.textTheme.titleMedium),
            IconButton(
              tooltip: l10n.intervalIncrease,
              onPressed: rule.interval < 99
                  ? () => onChanged(rule.copyWith(interval: rule.interval + 1))
                  : null,
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        if (rule.frequency == Frequency.weekly) ...[
          const SizedBox(height: WTokens.space2),
          Wrap(
            spacing: WTokens.space1,
            runSpacing: WTokens.space1,
            children: [
              for (var i = 0; i < 7; i++)
                FilterChip(
                  showCheckmark: false,
                  label: Text(weekdayNames[i]),
                  selected: days.contains(weekdayAt(i)),
                  onSelected: (on) {
                    final next = {...days};
                    on ? next.add(weekdayAt(i)) : next.remove(weekdayAt(i));
                    if (next.isEmpty) return;
                    onChanged(rule.copyWith(weekdays: next));
                  },
                ),
            ],
          ),
        ],
        const SizedBox(height: WTokens.space3),
        Text(l10n.repeatEnds, style: theme.textTheme.labelLarge),
        const SizedBox(height: WTokens.space2),
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: 0, label: Text(l10n.repeatEndsNever)),
            ButtonSegment(value: 1, label: Text(l10n.repeatEndsOn)),
            ButtonSegment(value: 2, label: Text(l10n.repeatEndsAfter)),
          ],
          selected: {endKind},
          onSelectionChanged: (s) => onChanged(switch (s.single) {
            0 => rule.copyWith(count: () => null, until: () => null),
            1 => rule.copyWith(
              count: () => null,
              until: () => CalendarNavigation.addMonths(
                CalendarNavigation.dateOnly(start),
                1,
              ),
              untilIsDate: true,
            ),
            _ => rule.copyWith(count: () => 10, until: () => null),
          }),
        ),
        if (endKind == 1) ...[
          const SizedBox(height: WTokens.space2),
          OutlinedButton.icon(
            icon: const Icon(Icons.event_outlined),
            onPressed: () async {
              final until = rule.until!;
              final picked = await showDatePicker(
                context: context,
                initialDate: DateTime(until.year, until.month, until.day),
                firstDate: DateTime(1900),
                lastDate: DateTime(2200),
              );
              if (picked == null) return;
              onChanged(
                rule.copyWith(
                  until: () =>
                      DateTime.utc(picked.year, picked.month, picked.day),
                  untilIsDate: true,
                ),
              );
            },
            label: Text(format.longDate(rule.until!)),
          ),
        ],
        if (endKind == 2)
          Row(
            children: [
              Expanded(child: Text(l10n.repeatCountLabel)),
              IconButton(
                tooltip: l10n.intervalDecrease,
                onPressed: rule.count! > 1
                    ? () =>
                          onChanged(rule.copyWith(count: () => rule.count! - 1))
                    : null,
                icon: const Icon(Icons.remove),
              ),
              Text('${rule.count}', style: theme.textTheme.titleMedium),
              IconButton(
                tooltip: l10n.intervalIncrease,
                onPressed: rule.count! < 999
                    ? () =>
                          onChanged(rule.copyWith(count: () => rule.count! + 1))
                    : null,
                icon: const Icon(Icons.add),
              ),
            ],
          ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: WTokens.space2),
            child: Text(
              error!,
              style: theme.textTheme.bodySmall!.copyWith(
                color: WColors.of(context).danger,
              ),
            ),
          ),
      ],
    );
  }
}

class _RemindersEditor extends StatelessWidget {
  const _RemindersEditor({
    required this.minutes,
    required this.allDay,
    required this.onChanged,
  });

  final List<int> minutes;
  final bool allDay;
  final ValueChanged<List<int>> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final sorted = {...minutes}.toList()..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.fieldReminders, style: theme.textTheme.labelLarge),
        if (allDay)
          Text(
            l10n.allDayReminderHint,
            style: theme.textTheme.bodySmall!.copyWith(
              color: WColors.of(context).palette.textMuted,
            ),
          ),
        const SizedBox(height: WTokens.space2),
        Wrap(
          spacing: WTokens.space2,
          runSpacing: WTokens.space2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final m in sorted)
              InputChip(
                avatar: const Icon(Icons.notifications_none, size: 16),
                label: Text(reminderLabel(l10n, m)),
                deleteButtonTooltipMessage: l10n.actionRemove,
                onDeleted: () => onChanged([...sorted]..remove(m)),
              ),
            PopupMenuButton<int>(
              tooltip: l10n.addReminder,
              itemBuilder: (context) => [
                for (final m in reminderOptions)
                  if (!sorted.contains(m))
                    PopupMenuItem(
                      value: m,
                      child: Text(reminderLabel(l10n, m)),
                    ),
              ],
              onSelected: (m) => onChanged([...sorted, m]),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: WTokens.space2,
                  vertical: WTokens.space2,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.add, size: 18, color: theme.colorScheme.primary),
                    const SizedBox(width: WTokens.space1),
                    Text(
                      l10n.addReminder,
                      style: theme.textTheme.labelLarge!.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
