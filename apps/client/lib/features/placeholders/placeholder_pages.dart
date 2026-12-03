import 'package:material_ui/material_ui.dart';

import '../../core/widgets/components.dart';
import '../../core/widgets/page_scaffold.dart';
import '../../l10n/generated/app_localizations.dart';

/// Shared calendars need the server (Phase 3/5, docs/ROADMAP.md).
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
