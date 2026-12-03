import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';

/// Breakpoint from docs/UX_SPEC.md §5: compact layouts use bottom navigation,
/// medium and wide layouts use a side navigation rail.
const double compactBreakpoint = 600;

enum ShellSection { calendar, tasks, settings }

extension on ShellSection {
  String label(AppLocalizations l10n) => switch (this) {
    ShellSection.calendar => l10n.navCalendar,
    ShellSection.tasks => l10n.navTasks,
    ShellSection.settings => l10n.navSettings,
  };

  IconData get icon => switch (this) {
    ShellSection.calendar => Icons.calendar_today_outlined,
    ShellSection.tasks => Icons.check_circle_outline,
    ShellSection.settings => Icons.settings_outlined,
  };
}

/// Responsive Phase 0 shell. The full sidebar/timeline layout is Phase 1.
class AppShell extends StatelessWidget {
  const AppShell({required this.navigationShell, super.key});

  final StatefulNavigationShell navigationShell;

  void _select(int index) => navigationShell.goBranch(
    index,
    initialLocation: index == navigationShell.currentIndex,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final compact = MediaQuery.sizeOf(context).width < compactBreakpoint;

    if (compact) {
      return Scaffold(
        body: navigationShell,
        bottomNavigationBar: NavigationBar(
          selectedIndex: navigationShell.currentIndex,
          onDestinationSelected: _select,
          destinations: [
            for (final s in ShellSection.values)
              NavigationDestination(icon: Icon(s.icon), label: s.label(l10n)),
          ],
        ),
      );
    }

    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: navigationShell.currentIndex,
            onDestinationSelected: _select,
            labelType: NavigationRailLabelType.all,
            destinations: [
              for (final s in ShellSection.values)
                NavigationRailDestination(
                  icon: Icon(s.icon),
                  label: Text(s.label(l10n)),
                ),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: navigationShell),
        ],
      ),
    );
  }
}

class SectionPlaceholder extends StatelessWidget {
  const SectionPlaceholder({required this.section, super.key});

  final ShellSection section;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Center(child: Text(l10n.shellPlaceholder(section.label(l10n))));
  }
}
