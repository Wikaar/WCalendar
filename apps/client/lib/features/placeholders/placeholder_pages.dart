import 'package:material_ui/material_ui.dart';

import '../../core/widgets/components.dart';
import '../../core/widgets/page_scaffold.dart';
import '../../l10n/generated/app_localizations.dart';

/// Sections whose content arrives in later phases (docs/ROADMAP.md).
class TasksPage extends StatelessWidget {
  const TasksPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PageScaffold(
      title: l10n.navTasks,
      body: EmptyState(
        icon: Icons.check_circle_outline,
        title: l10n.tasksEmptyTitle,
        message: l10n.tasksEmptyBody,
      ),
    );
  }
}

class RemindersPage extends StatelessWidget {
  const RemindersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PageScaffold(
      title: l10n.navReminders,
      body: EmptyState(
        icon: Icons.notifications_none,
        title: l10n.remindersEmptyTitle,
        message: l10n.remindersEmptyBody,
      ),
    );
  }
}

class SharedCalendarsPage extends StatelessWidget {
  const SharedCalendarsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PageScaffold(
      title: l10n.navShared,
      body: EmptyState(
        icon: Icons.groups_outlined,
        title: l10n.sharedEmptyTitle,
        message: l10n.sharedEmptyBody,
      ),
    );
  }
}
