import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/layout/breakpoints.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/zone.dart';
import '../../../core/widgets/components.dart';
import '../../../core/widgets/page_scaffold.dart';
import '../../../core/widgets/undo_snackbar.dart';
import '../../../data/db/database.dart';
import '../../../data/providers.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../calendar/application/calendar_settings.dart';
import '../../calendar/domain/calendar_navigation.dart';
import '../../calendar/presentation/calendar_format.dart';
import '../../events/domain/event_draft.dart';
import '../../events/presentation/event_actions.dart';
import '../data/task_repository.dart';

enum TaskFilter { all, today, upcoming, completed }

/// Tasks (docs/UX_SPEC.md S07): All / Today / Upcoming / Completed, quick
/// add, priority, due date, completion and "convert to event".
class TasksPage extends ConsumerStatefulWidget {
  const TasksPage({super.key});

  @override
  ConsumerState<TasksPage> createState() => _TasksPageState();
}

class _TasksPageState extends ConsumerState<TasksPage> {
  final _quickAdd = TextEditingController();
  final _quickAddFocus = FocusNode();
  TaskFilter _filter = TaskFilter.all;

  @override
  void dispose() {
    _quickAdd.dispose();
    _quickAddFocus.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final title = _quickAdd.text.trim();
    if (title.isEmpty) return;
    final today = CalendarNavigation.dateOnly(ref.read(wallNowProvider)());
    await ref
        .read(taskRepositoryProvider)
        .create(
          TaskDraft(
            title: title,
            due: _filter == TaskFilter.today ? today : null,
          ),
        );
    _quickAdd.clear();
    _quickAddFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tasks = ref.watch(tasksProvider).value ?? const <TaskRow>[];
    final repo = ref.watch(taskRepositoryProvider);
    final today = CalendarNavigation.dateOnly(ref.watch(wallNowProvider)());
    final compact =
        LayoutSize.of(MediaQuery.sizeOf(context).width) == LayoutSize.compact;
    final padding = compact ? WTokens.mobilePadding : WTokens.contentPadding;

    bool matches(TaskRow t) {
      final due = repo.dueWall(t);
      final dueDay = due == null ? null : CalendarNavigation.dateOnly(due);
      return switch (_filter) {
        TaskFilter.all => t.completedAt == null,
        TaskFilter.today =>
          t.completedAt == null && dueDay != null && !dueDay.isAfter(today),
        TaskFilter.upcoming =>
          t.completedAt == null && dueDay != null && dueDay.isAfter(today),
        TaskFilter.completed => t.completedAt != null,
      };
    }

    final visible = tasks.where(matches).toList();
    if (_filter == TaskFilter.completed) {
      visible.sort((a, b) => b.completedAt!.compareTo(a.completedAt!));
    }

    return PageScaffold(
      title: l10n.navTasks,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(padding, WTokens.space3, padding, 0),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<TaskFilter>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: TaskFilter.all,
                    label: Text(l10n.tasksAll),
                  ),
                  ButtonSegment(
                    value: TaskFilter.today,
                    label: Text(l10n.tasksToday),
                  ),
                  ButtonSegment(
                    value: TaskFilter.upcoming,
                    label: Text(l10n.tasksUpcoming),
                  ),
                  ButtonSegment(
                    value: TaskFilter.completed,
                    label: Text(l10n.tasksCompleted),
                  ),
                ],
                selected: {_filter},
                onSelectionChanged: (s) => setState(() => _filter = s.single),
              ),
            ),
          ),
          if (_filter != TaskFilter.completed)
            Padding(
              padding: EdgeInsets.fromLTRB(
                padding,
                WTokens.space3,
                padding,
                WTokens.space2,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _quickAdd,
                      focusNode: _quickAddFocus,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _add(),
                      decoration: InputDecoration(
                        hintText: l10n.tasksQuickAddHint,
                        prefixIcon: const Icon(Icons.add_task),
                      ),
                    ),
                  ),
                  const SizedBox(width: WTokens.space2),
                  FilledButton(onPressed: _add, child: Text(l10n.actionAdd)),
                ],
              ),
            ),
          Expanded(
            child: visible.isEmpty
                ? EmptyState(
                    icon: Icons.check_circle_outline,
                    title: _filter == TaskFilter.completed
                        ? l10n.tasksCompletedEmpty
                        : l10n.tasksEmptyTitle,
                    message: _filter == TaskFilter.completed
                        ? null
                        : l10n.tasksEmptyBody,
                  )
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 96),
                    itemCount: visible.length,
                    itemBuilder: (context, i) =>
                        _TaskTile(task: visible[i], today: today),
                  ),
          ),
        ],
      ),
    );
  }
}

class _TaskTile extends ConsumerWidget {
  const _TaskTile({required this.task, required this.today});

  final TaskRow task;
  final DateTime today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = WColors.of(context);
    final theme = Theme.of(context);
    final repo = ref.watch(taskRepositoryProvider);
    final settings = ref.watch(calendarSettingsProvider);
    final format = CalendarFormat(
      Localizations.localeOf(context).toLanguageTag(),
    );
    final done = task.completedAt != null;
    final due = repo.dueWall(task);
    final priority = TaskPriority.of(task.priority);
    final overdue =
        !done &&
        due != null &&
        CalendarNavigation.dateOnly(due).isBefore(today);

    final subtitle = <Widget>[
      if (due != null)
        Text(
          [
            CalendarFormat.capitalize(format.shortDate(due)),
            if (task.dueHasTime) format.time(due, use24h: settings.use24h),
            if (overdue) l10n.taskOverdue,
          ].join(' · '),
          style: theme.textTheme.bodySmall!.copyWith(
            color: overdue ? colors.danger : colors.palette.textSecondary,
          ),
        ),
      if (priority != TaskPriority.normal)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              priority == TaskPriority.high
                  ? Icons.priority_high
                  : Icons.low_priority,
              size: 14,
              color: priority == TaskPriority.high
                  ? colors.danger
                  : colors.palette.textSecondary,
            ),
            const SizedBox(width: 2),
            Text(
              priority.label(l10n),
              style: theme.textTheme.bodySmall!.copyWith(
                color: colors.palette.textSecondary,
              ),
            ),
          ],
        ),
    ];

    Future<void> toggle(bool? value) async {
      final undo = await repo.setCompleted(task, value ?? false);
      if (!context.mounted) return;
      if (value ?? false) showUndoSnackBar(context, l10n.taskCompleted, undo);
    }

    return ListTile(
      leading: Checkbox(
        value: done,
        onChanged: toggle,
        semanticLabel: done ? l10n.taskMarkOpen : l10n.taskMarkDone,
      ),
      title: Text(
        task.title,
        style: done
            ? TextStyle(
                decoration: TextDecoration.lineThrough,
                color: colors.palette.textMuted,
              )
            : null,
      ),
      subtitle: subtitle.isEmpty
          ? null
          : Wrap(spacing: WTokens.space3, children: subtitle),
      onTap: () => editTask(context, ref, task),
      trailing: PopupMenuButton<String>(
        tooltip: l10n.moreActions,
        onSelected: (action) async {
          switch (action) {
            case 'edit':
              await editTask(context, ref, task);
            case 'convert':
              await convertTaskToEvent(context, ref, task);
            case 'delete':
              final undo = await repo.delete(task);
              if (context.mounted) {
                showUndoSnackBar(context, l10n.taskDeleted, undo);
              }
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem(value: 'edit', child: Text(l10n.actionEdit)),
          if (!done)
            PopupMenuItem(value: 'convert', child: Text(l10n.taskToEvent)),
          PopupMenuItem(value: 'delete', child: Text(l10n.actionDelete)),
        ],
      ),
    );
  }
}

extension TaskPriorityText on TaskPriority {
  String label(AppLocalizations l10n) => switch (this) {
    TaskPriority.low => l10n.priorityLow,
    TaskPriority.normal => l10n.priorityNormal,
    TaskPriority.high => l10n.priorityHigh,
  };
}

/// Opens the event editor prefilled from [task]; the task is removed once the
/// event is saved.
Future<void> convertTaskToEvent(
  BuildContext context,
  WidgetRef ref,
  TaskRow task,
) async {
  final repo = ref.read(taskRepositoryProvider);
  final calendars = await ref.read(calendarRepositoryProvider).calendars();
  if (!context.mounted || calendars.isEmpty) return;
  final now = ref.read(wallNowProvider)();
  final due = repo.dueWall(task);
  final start = due == null
      ? defaultEventStart(now, now)
      : task.dueHasTime
      ? due
      : due.add(const Duration(hours: 9));
  final calendarId =
      calendars
          .where((c) => c.id == task.calendarId && !c.isArchived)
          .firstOrNull
          ?.id ??
      calendars
          .firstWhere((c) => c.isDefault, orElse: () => calendars.first)
          .id;
  await openNewEvent(
    context,
    ref,
    prefill: EventDraft(
      title: task.title,
      isAllDay: false,
      start: start,
      end: start.add(const Duration(hours: 1)),
      calendarId: calendarId,
      description: task.notes,
    ),
    onSaved: () async {
      await repo.delete(task);
    },
  );
}

/// Task editor dialog / full-screen page.
Future<void> editTask(BuildContext context, WidgetRef ref, TaskRow task) async {
  final repo = ref.read(taskRepositoryProvider);
  final draft = repo.draftFor(task);
  final saved = await showDialog<TaskDraft>(
    context: context,
    builder: (_) => _TaskDialog(draft: draft),
  );
  if (saved == null || !context.mounted) return;
  final l10n = AppLocalizations.of(context);
  final undo = await repo.update(task, saved);
  if (context.mounted) showUndoSnackBar(context, l10n.taskSaved, undo);
}

class _TaskDialog extends ConsumerStatefulWidget {
  const _TaskDialog({required this.draft});

  final TaskDraft draft;

  @override
  ConsumerState<_TaskDialog> createState() => _TaskDialogState();
}

class _TaskDialogState extends ConsumerState<_TaskDialog> {
  late final TaskDraft d = widget.draft;
  late final _title = TextEditingController(text: d.title);
  late final _notes = TextEditingController(text: d.notes ?? '');
  bool _titleError = false;

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _save() {
    if (_title.text.trim().isEmpty) {
      setState(() => _titleError = true);
      return;
    }
    d
      ..title = _title.text
      ..notes = _notes.text;
    Navigator.of(context).pop(d);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final settings = ref.watch(calendarSettingsProvider);
    final calendars = ref.watch(calendarsProvider).value ?? const [];
    final format = CalendarFormat(
      Localizations.localeOf(context).toLanguageTag(),
    );
    final due = d.due;

    return AlertDialog(
      title: Text(l10n.taskEditTitle),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _title,
              autofocus: true,
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                labelText: l10n.fieldTitle,
                errorText: _titleError ? l10n.errorTitleRequired : null,
              ),
            ),
            const SizedBox(height: WTokens.space4),
            TextField(
              controller: _notes,
              minLines: 2,
              maxLines: 5,
              decoration: InputDecoration(labelText: l10n.fieldNotes),
            ),
            const SizedBox(height: WTokens.space4),
            Text(l10n.fieldDue, style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: WTokens.space2),
            Wrap(
              spacing: WTokens.space2,
              runSpacing: WTokens.space2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.event_outlined),
                  onPressed: () async {
                    final now = ref.read(wallNowProvider)();
                    final initial = due ?? now;
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: DateTime(
                        initial.year,
                        initial.month,
                        initial.day,
                      ),
                      firstDate: DateTime(1900),
                      lastDate: DateTime(2200),
                    );
                    if (picked == null) return;
                    setState(() {
                      d.due = DateTime.utc(
                        picked.year,
                        picked.month,
                        picked.day,
                        d.dueHasTime ? due!.hour : 0,
                        d.dueHasTime ? due!.minute : 0,
                      );
                    });
                  },
                  label: Text(
                    due == null
                        ? l10n.taskNoDue
                        : CalendarFormat.capitalize(format.shortDate(due)),
                  ),
                ),
                if (due != null)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.schedule),
                    onPressed: () async {
                      final picked = await showTimePicker(
                        context: context,
                        initialTime: TimeOfDay(
                          hour: d.dueHasTime ? due.hour : 9,
                          minute: d.dueHasTime ? due.minute : 0,
                        ),
                      );
                      if (picked == null) return;
                      setState(() {
                        d
                          ..due = DateTime.utc(
                            due.year,
                            due.month,
                            due.day,
                            picked.hour,
                            picked.minute,
                          )
                          ..dueHasTime = true;
                      });
                    },
                    label: Text(
                      d.dueHasTime
                          ? format.time(due, use24h: settings.use24h)
                          : l10n.taskAddTime,
                    ),
                  ),
                if (due != null)
                  IconButton(
                    tooltip: l10n.taskClearDue,
                    onPressed: () => setState(() {
                      d
                        ..due = null
                        ..dueHasTime = false;
                    }),
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
            const SizedBox(height: WTokens.space4),
            Text(
              l10n.fieldPriority,
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: WTokens.space2),
            SegmentedButton<TaskPriority>(
              showSelectedIcon: false,
              segments: [
                for (final p in TaskPriority.values)
                  ButtonSegment(value: p, label: Text(p.label(l10n))),
              ],
              selected: {d.priority},
              onSelectionChanged: (s) => setState(() => d.priority = s.single),
            ),
            const SizedBox(height: WTokens.space4),
            DropdownButtonFormField<String?>(
              initialValue: calendars.any((c) => c.id == d.calendarId)
                  ? d.calendarId
                  : null,
              decoration: InputDecoration(labelText: l10n.fieldCalendar),
              items: [
                DropdownMenuItem(value: null, child: Text(l10n.noCalendar)),
                for (final c in calendars)
                  if (!c.isArchived)
                    DropdownMenuItem(value: c.id, child: Text(c.name)),
              ],
              onChanged: (id) => setState(() => d.calendarId = id),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.actionCancel),
        ),
        FilledButton(onPressed: _save, child: Text(l10n.actionSave)),
      ],
    );
  }
}
