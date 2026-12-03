import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/category_colors.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/components.dart';
import '../../../core/widgets/undo_snackbar.dart';
import '../../../data/db/database.dart';
import '../../../data/providers.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../calendar/application/calendar_settings.dart';
import '../../calendar/presentation/calendar_format.dart';
import '../../events/presentation/event_editor.dart';
import '../../events/presentation/event_texts.dart';

/// Week start, time format, grid, snap, visible hours, default reminder.
class CalendarPreferencesSection extends ConsumerWidget {
  const CalendarPreferencesSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final s = ref.watch(calendarSettingsProvider);
    final controller = ref.read(calendarSettingsProvider.notifier);
    final format = CalendarFormat(
      Localizations.localeOf(context).toLanguageTag(),
    );
    final theme = Theme.of(context);

    Widget labeled(String label, Widget child) => Padding(
      padding: const EdgeInsets.fromLTRB(
        WTokens.space4,
        WTokens.space2,
        WTokens.space4,
        WTokens.space2,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.bodyMedium),
          const SizedBox(height: WTokens.space2),
          child,
        ],
      ),
    );

    String minutes(int m) => l10n.minutesShort(m);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(l10n.settingsCalendarTitle),
        labeled(
          l10n.settingsWeekStart,
          SegmentedButton<int>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: DateTime.monday, label: Text(l10n.monday)),
              ButtonSegment(value: DateTime.sunday, label: Text(l10n.sunday)),
            ],
            selected: {s.weekStart},
            onSelectionChanged: (v) =>
                controller.update(s.copyWith(weekStart: v.single)),
          ),
        ),
        SwitchListTile(
          title: Text(l10n.settingsUse24h),
          value: s.use24h,
          onChanged: (v) => controller.update(s.copyWith(use24h: v)),
        ),
        labeled(
          l10n.settingsGrid,
          SegmentedButton<int>(
            showSelectedIcon: false,
            segments: [
              for (final m in CalendarSettings.gridOptions)
                ButtonSegment(value: m, label: Text(minutes(m))),
            ],
            selected: {s.gridMinutes},
            onSelectionChanged: (v) =>
                controller.update(s.copyWith(gridMinutes: v.single)),
          ),
        ),
        labeled(
          l10n.settingsSnap,
          SegmentedButton<int>(
            showSelectedIcon: false,
            segments: [
              for (final m in CalendarSettings.snapOptions)
                ButtonSegment(value: m, label: Text(minutes(m))),
            ],
            selected: {s.snapMinutes},
            onSelectionChanged: (v) =>
                controller.update(s.copyWith(snapMinutes: v.single)),
          ),
        ),
        labeled(
          l10n.settingsVisibleHours,
          Row(
            children: [
              DropdownButton<int>(
                value: s.dayStartHour,
                items: [
                  for (var h = 0; h < s.dayEndHour; h++)
                    DropdownMenuItem(
                      value: h,
                      child: Text(format.hour(h, use24h: s.use24h)),
                    ),
                ],
                onChanged: (h) =>
                    controller.update(s.copyWith(dayStartHour: h)),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: WTokens.space3),
                child: Text('–'),
              ),
              DropdownButton<int>(
                value: s.dayEndHour,
                items: [
                  for (var h = s.dayStartHour + 1; h <= 24; h++)
                    DropdownMenuItem(
                      value: h,
                      child: Text(
                        h == 24 ? '24:00' : format.hour(h, use24h: s.use24h),
                      ),
                    ),
                ],
                onChanged: (h) => controller.update(s.copyWith(dayEndHour: h)),
              ),
            ],
          ),
        ),
        labeled(
          l10n.settingsDefaultReminder,
          DropdownButton<int?>(
            value: s.defaultReminderMinutes,
            items: [
              DropdownMenuItem(value: null, child: Text(l10n.reminderNone)),
              for (final m in reminderOptions)
                DropdownMenuItem(value: m, child: Text(reminderLabel(l10n, m))),
            ],
            onChanged: (m) =>
                controller.update(s.copyWith(defaultReminderMinutes: () => m)),
          ),
        ),
      ],
    );
  }
}

/// Calendar manager (docs/UX_SPEC.md S09, local part): visibility, color,
/// rename, archive, delete.
class CalendarsSection extends ConsumerWidget {
  const CalendarsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final calendars = ref.watch(calendarsProvider).value ?? const [];
    final repo = ref.read(calendarRepositoryProvider);
    final colors = WColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(l10n.settingsCalendarsTitle),
        for (final c in calendars)
          ListTile(
            leading: Checkbox(
              value: c.isVisible,
              semanticLabel: l10n.calendarVisible(c.name),
              onChanged: (v) => repo.setCalendarVisible(c.id, v ?? true),
            ),
            title: Row(
              children: [
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: colors.stripe(
                      CategoryColors.fromHex(c.colorHex) ??
                          WCategory.work.color,
                    ),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: WTokens.space3),
                Flexible(child: Text(c.name, overflow: TextOverflow.ellipsis)),
              ],
            ),
            subtitle: c.isArchived
                ? Text(l10n.calendarArchived)
                : c.isDefault
                ? Text(l10n.calendarDefault)
                : null,
            trailing: IconButton(
              tooltip: l10n.actionEdit,
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => _editCalendar(context, ref, c),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: WTokens.space2),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => _editCalendar(context, ref, null),
              icon: const Icon(Icons.add),
              label: Text(l10n.calendarAdd),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _editCalendar(
    BuildContext context,
    WidgetRef ref,
    CalendarRow? calendar,
  ) async {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(calendarRepositoryProvider);
    final result = await showDialog<_NamedColorResult>(
      context: context,
      builder: (_) => _NamedColorDialog(
        title: calendar == null ? l10n.calendarAdd : l10n.calendarEdit,
        name: calendar?.name ?? '',
        colorHex:
            calendar?.colorHex ?? CategoryColors.toHex(WCategory.work.color),
        archived: calendar?.isArchived,
        canDelete: calendar != null && !calendar.isDefault,
      ),
    );
    if (result == null || !context.mounted) return;
    if (calendar == null) {
      await repo.createCalendar(result.name, result.colorHex);
      return;
    }
    if (result.delete) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.calendarDeleteTitle),
          content: Text(l10n.calendarDeleteBody(calendar.name)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(l10n.actionCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(l10n.actionDelete),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      final undo = await repo.deleteCalendar(calendar);
      if (context.mounted) {
        showUndoSnackBar(context, l10n.calendarDeleted, undo);
      }
      return;
    }
    await repo.updateCalendar(
      calendar.copyWith(
        name: result.name,
        colorHex: result.colorHex,
        isArchived: result.archived ?? calendar.isArchived,
      ),
    );
  }
}

/// Category editor (docs/PRODUCT_SPEC.md §5.5): create, edit, reorder,
/// delete.
class CategoriesSection extends ConsumerWidget {
  const CategoriesSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final categories = ref.watch(categoriesProvider).value ?? const [];
    final repo = ref.read(calendarRepositoryProvider);
    final colors = WColors.of(context);

    Future<void> edit(CategoryRow? category) async {
      final result = await showDialog<_NamedColorResult>(
        context: context,
        builder: (_) => _NamedColorDialog(
          title: category == null ? l10n.categoryAdd : l10n.categoryEdit,
          name: category?.name ?? '',
          colorHex:
              category?.colorHex ??
              CategoryColors.toHex(WCategory.leisure.color),
          canDelete: category != null,
        ),
      );
      if (result == null || !context.mounted) return;
      if (category == null) {
        await repo.createCategory(result.name, result.colorHex);
      } else if (result.delete) {
        final undo = await repo.deleteCategory(category);
        if (context.mounted) {
          showUndoSnackBar(context, l10n.categoryDeleted, undo);
        }
      } else {
        final undo = await repo.updateCategory(
          category.copyWith(name: result.name, colorHex: result.colorHex),
        );
        if (context.mounted) {
          showUndoSnackBar(context, l10n.categorySaved, undo);
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(l10n.sidebarCategories),
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorderItem: (oldIndex, newIndex) {
            final list = [...categories];
            final item = list.removeAt(oldIndex);
            list.insert(newIndex, item);
            repo.reorderCategories(list);
          },
          children: [
            for (var i = 0; i < categories.length; i++)
              ListTile(
                key: ValueKey(categories[i].id),
                leading: ReorderableDragStartListener(
                  index: i,
                  child: Icon(
                    Icons.drag_indicator,
                    semanticLabel: l10n.reorder,
                  ),
                ),
                title: Row(
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: colors.stripe(
                          CategoryColors.fromHex(categories[i].colorHex) ??
                              WCategory.work.color,
                        ),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: WTokens.space3),
                    Flexible(
                      child: Text(
                        categories[i].name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                trailing: IconButton(
                  tooltip: l10n.actionEdit,
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => edit(categories[i]),
                ),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: WTokens.space2),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => edit(null),
              icon: const Icon(Icons.add),
              label: Text(l10n.categoryAdd),
            ),
          ),
        ),
      ],
    );
  }
}

final class _NamedColorResult {
  const _NamedColorResult({
    required this.name,
    required this.colorHex,
    this.archived,
    this.delete = false,
  });

  final String name;
  final String colorHex;
  final bool? archived;
  final bool delete;
}

class _NamedColorDialog extends StatefulWidget {
  const _NamedColorDialog({
    required this.title,
    required this.name,
    required this.colorHex,
    required this.canDelete,
    this.archived,
  });

  final String title;
  final String name;
  final String colorHex;
  final bool canDelete;

  /// Null hides the archive switch (categories).
  final bool? archived;

  @override
  State<_NamedColorDialog> createState() => _NamedColorDialogState();
}

class _NamedColorDialogState extends State<_NamedColorDialog> {
  late final _name = TextEditingController(text: widget.name);
  late String _color = widget.colorHex;
  late bool? _archived = widget.archived;
  bool _error = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    if (_name.text.trim().isEmpty) {
      setState(() => _error = true);
      return;
    }
    Navigator.of(context).pop(
      _NamedColorResult(
        name: _name.text.trim(),
        colorHex: _color,
        archived: _archived,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                labelText: l10n.fieldName,
                errorText: _error ? l10n.errorNameRequired : null,
              ),
            ),
            const SizedBox(height: WTokens.space4),
            Text(
              l10n.fieldColor,
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: WTokens.space2),
            ColorChoice(
              selectedHex: _color,
              onChanged: (hex) => setState(() => _color = hex ?? _color),
            ),
            if (_archived != null) ...[
              const SizedBox(height: WTokens.space2),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.calendarArchive),
                value: _archived!,
                onChanged: (v) => setState(() => _archived = v),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (widget.canDelete)
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: WColors.of(context).danger,
            ),
            onPressed: () => Navigator.of(context).pop(
              _NamedColorResult(
                name: widget.name,
                colorHex: widget.colorHex,
                delete: true,
              ),
            ),
            child: Text(l10n.actionDelete),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.actionCancel),
        ),
        FilledButton(onPressed: _save, child: Text(l10n.actionSave)),
      ],
    );
  }
}
