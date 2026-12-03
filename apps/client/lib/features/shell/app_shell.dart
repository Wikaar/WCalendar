import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/breakpoints.dart';
import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/components.dart';
import '../../core/widgets/w_logo.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../core/theme/category_colors.dart';
import '../../data/providers.dart';
import '../calendar/application/calendar_controller.dart';
import '../calendar/domain/calendar_navigation.dart';
import '../calendar/presentation/calendar_page.dart';
import '../reminders/application/notifications.dart';
import '../sync/presentation/account_section.dart';
import '../updates/application/update_controller.dart';

/// Top-level sections; order equals the router's shell branch order.
enum ShellSection { calendar, tasks, reminders, shared, settings }

extension ShellSectionUi on ShellSection {
  String label(AppLocalizations l10n) => switch (this) {
    ShellSection.calendar => l10n.navCalendar,
    ShellSection.tasks => l10n.navTasks,
    ShellSection.reminders => l10n.navReminders,
    ShellSection.shared => l10n.navShared,
    ShellSection.settings => l10n.navSettings,
  };

  IconData get icon => switch (this) {
    ShellSection.calendar => Icons.calendar_month_outlined,
    ShellSection.tasks => Icons.check_circle_outline,
    ShellSection.reminders => Icons.notifications_none,
    ShellSection.shared => Icons.groups_outlined,
    ShellSection.settings => Icons.settings_outlined,
  };

  IconData get selectedIcon => switch (this) {
    ShellSection.calendar => Icons.calendar_month,
    ShellSection.tasks => Icons.check_circle,
    ShellSection.reminders => Icons.notifications,
    ShellSection.shared => Icons.groups,
    ShellSection.settings => Icons.settings,
  };
}

/// Responsive application shell (docs/UX_SPEC.md §2, §5):
/// - wide: sidebar with create button, sections and categories;
/// - medium: navigation rail;
/// - compact: bottom navigation Day / Week / Month / Tasks / More + FAB.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({required this.navigationShell, super.key});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  StatefulNavigationShell get _shell => widget.navigationShell;

  ShellSection get _current => ShellSection.values[_shell.currentIndex];

  @override
  void initState() {
    super.initState();
    // One automatic update check per app start, if the user allows it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = ref.read(updateControllerProvider.notifier);
      if (controller.isSupported && ref.read(autoCheckUpdatesProvider)) {
        controller.check();
      }
    });
  }

  void _go(ShellSection section) => _shell.goBranch(
    section.index,
    initialLocation: section.index == _shell.currentIndex,
  );

  void _create() => createEventForFocusedDay(context, ref);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    _listenForUpdates(l10n);
    // Keeps OS notifications in sync with the database while the app runs.
    ref.watch(reminderControllerProvider);

    return switch (LayoutSize.of(MediaQuery.sizeOf(context).width)) {
      LayoutSize.wide => Scaffold(
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Sidebar(current: _current, onSelect: _go, onCreate: _create),
            const VerticalDivider(width: 1),
            Expanded(child: _shell),
          ],
        ),
      ),
      LayoutSize.medium => Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _shell.currentIndex,
              onDestinationSelected: (i) => _go(ShellSection.values[i]),
              labelType: NavigationRailLabelType.all,
              leading: Padding(
                padding: const EdgeInsets.only(bottom: WTokens.space4),
                child: Column(
                  children: [
                    const WLogo(size: 32),
                    const SizedBox(height: WTokens.space4),
                    FloatingActionButton.small(
                      heroTag: null,
                      tooltip: l10n.actionCreateEvent,
                      onPressed: _create,
                      child: const Icon(Icons.add),
                    ),
                  ],
                ),
              ),
              destinations: [
                for (final s in ShellSection.values)
                  NavigationRailDestination(
                    icon: Icon(s.icon),
                    selectedIcon: Icon(s.selectedIcon),
                    label: Text(s.label(l10n)),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: _shell),
          ],
        ),
      ),
      LayoutSize.compact => _CompactShell(
        shell: _shell,
        current: _current,
        onSelect: _go,
        onCreate: _create,
      ),
    };
  }

  void _listenForUpdates(AppLocalizations l10n) {
    ref.listen(updateControllerProvider, (previous, next) {
      if (next is UpdateAvailable &&
          previous is! UpdateAvailable &&
          _current != ShellSection.settings) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              l10n.updatesSnackbar(next.release.version.toString()),
            ),
            action: SnackBarAction(
              label: l10n.updatesSnackbarAction,
              onPressed: () => context.go(AppRoutes.settings),
            ),
            duration: const Duration(seconds: 10),
          ),
        );
      }
    });
  }
}

class _Sidebar extends ConsumerWidget {
  const _Sidebar({
    required this.current,
    required this.onSelect,
    required this.onCreate,
  });

  final ShellSection current;
  final ValueChanged<ShellSection> onSelect;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = WColors.of(context);
    final calendars = ref.watch(calendarsProvider).value ?? const [];
    final categories = ref.watch(categoriesProvider).value ?? const [];
    final repo = ref.read(calendarRepositoryProvider);

    Widget dotRow(Color color, String label, {Widget? leading}) => Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: WTokens.space3,
        vertical: WTokens.space1 + 2,
      ),
      child: Row(
        children: [
          ?leading,
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: colors.stripe(color),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: WTokens.space3),
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium!.copyWith(
                color: colors.palette.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );

    return SizedBox(
      width: WTokens.sidebarWidth,
      child: ColoredBox(
        color: colors.palette.surface,
        child: SafeArea(
          right: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  WTokens.space5,
                  WTokens.space5,
                  WTokens.space5,
                  WTokens.space4,
                ),
                child: Row(
                  children: [
                    const WLogo(size: 32),
                    const SizedBox(width: WTokens.space3),
                    Flexible(
                      child: Text(
                        l10n.appTitle,
                        style: theme.textTheme.titleLarge,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: WTokens.space4),
                child: FilledButton.icon(
                  onPressed: onCreate,
                  icon: const Icon(Icons.add),
                  label: Text(l10n.actionCreateEvent),
                ),
              ),
              const SizedBox(height: WTokens.space4),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: WTokens.space2,
                  ),
                  children: [
                    for (final s in ShellSection.values)
                      _SidebarItem(
                        icon: current == s ? s.selectedIcon : s.icon,
                        label: s.label(l10n),
                        selected: current == s,
                        onTap: () => onSelect(s),
                      ),
                    SectionHeader(l10n.sidebarCalendars),
                    for (final c in calendars.where((c) => !c.isArchived))
                      InkWell(
                        borderRadius: BorderRadius.circular(
                          WTokens.radiusEvent,
                        ),
                        onTap: () =>
                            repo.setCalendarVisible(c.id, !c.isVisible),
                        child: Semantics(
                          checked: c.isVisible,
                          label: l10n.calendarVisible(c.name),
                          excludeSemantics: true,
                          child: dotRow(
                            CategoryColors.fromHex(c.colorHex) ??
                                WCategory.work.color,
                            c.name,
                            leading: Padding(
                              padding: const EdgeInsets.only(
                                right: WTokens.space2,
                              ),
                              child: Icon(
                                c.isVisible
                                    ? Icons.check_box
                                    : Icons.check_box_outline_blank,
                                size: 18,
                                color: c.isVisible
                                    ? colors.palette.primary
                                    : colors.palette.textMuted,
                              ),
                            ),
                          ),
                        ),
                      ),
                    SectionHeader(l10n.sidebarCategories),
                    for (final category in categories)
                      dotRow(
                        CategoryColors.fromHex(category.colorHex) ??
                            WCategory.work.color,
                        category.name,
                      ),
                  ],
                ),
              ),
              const Divider(),
              const Padding(
                padding: EdgeInsets.all(WTokens.space4),
                child: AccountSyncBadge(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = WColors.of(context);
    final theme = Theme.of(context);
    final foreground = selected
        ? colors.palette.textPrimary
        : colors.palette.textSecondary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Semantics(
        selected: selected,
        button: true,
        excludeSemantics: true,
        label: label,
        child: Material(
          color: selected
              ? theme.colorScheme.primaryContainer
              : Colors.transparent,
          borderRadius: BorderRadius.circular(WTokens.radiusEvent),
          child: InkWell(
            borderRadius: BorderRadius.circular(WTokens.radiusEvent),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: WTokens.space3,
                vertical: WTokens.space2 + 2,
              ),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: foreground),
                  const SizedBox(width: WTokens.space3),
                  Expanded(
                    child: Text(
                      label,
                      style: theme.textTheme.bodyMedium!.copyWith(
                        color: foreground,
                        fontWeight: selected ? FontWeight.w600 : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom navigation destinations on compact screens.
enum _CompactDestination { day, week, month, tasks, more }

class _CompactShell extends ConsumerWidget {
  const _CompactShell({
    required this.shell,
    required this.current,
    required this.onSelect,
    required this.onCreate,
  });

  final StatefulNavigationShell shell;
  final ShellSection current;
  final ValueChanged<ShellSection> onSelect;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final view = ref.watch(calendarControllerProvider.select((s) => s.view));

    final selected = switch (current) {
      ShellSection.calendar => switch (view) {
        CalendarView.day => _CompactDestination.day,
        CalendarView.week => _CompactDestination.week,
        CalendarView.month || CalendarView.year => _CompactDestination.month,
      },
      ShellSection.tasks => _CompactDestination.tasks,
      _ => _CompactDestination.more,
    };

    void onDestination(int index) {
      final destination = _CompactDestination.values[index];
      final controller = ref.read(calendarControllerProvider.notifier);
      switch (destination) {
        case _CompactDestination.day:
          controller.setView(CalendarView.day);
          onSelect(ShellSection.calendar);
        case _CompactDestination.week:
          controller.setView(CalendarView.week);
          onSelect(ShellSection.calendar);
        case _CompactDestination.month:
          controller.setView(CalendarView.month);
          onSelect(ShellSection.calendar);
        case _CompactDestination.tasks:
          onSelect(ShellSection.tasks);
        case _CompactDestination.more:
          _showMore(context, l10n);
      }
    }

    return Scaffold(
      body: shell,
      floatingActionButton: current == ShellSection.calendar
          ? FloatingActionButton(
              tooltip: l10n.actionCreateEvent,
              onPressed: onCreate,
              child: const Icon(Icons.add),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: selected.index,
        onDestinationSelected: onDestination,
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.view_day_outlined),
            selectedIcon: const Icon(Icons.view_day),
            label: l10n.viewDay,
          ),
          NavigationDestination(
            icon: const Icon(Icons.view_week_outlined),
            selectedIcon: const Icon(Icons.view_week),
            label: l10n.viewWeek,
          ),
          NavigationDestination(
            icon: const Icon(Icons.calendar_view_month_outlined),
            selectedIcon: const Icon(Icons.calendar_view_month),
            label: l10n.viewMonth,
          ),
          NavigationDestination(
            icon: Icon(ShellSection.tasks.icon),
            selectedIcon: Icon(ShellSection.tasks.selectedIcon),
            label: l10n.navTasks,
          ),
          NavigationDestination(
            icon: const Icon(Icons.more_horiz),
            label: l10n.navMore,
          ),
        ],
      ),
    );
  }

  void _showMore(BuildContext context, AppLocalizations l10n) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final s in const [
              ShellSection.reminders,
              ShellSection.shared,
              ShellSection.settings,
            ])
              ListTile(
                leading: Icon(s.icon),
                title: Text(s.label(l10n)),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  onSelect(s);
                },
              ),
            const SizedBox(height: WTokens.space2),
          ],
        ),
      ),
    );
  }
}
