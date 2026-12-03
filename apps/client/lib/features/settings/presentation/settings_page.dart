import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/theme_mode_controller.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/components.dart';
import '../../../core/widgets/page_scaffold.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../ics/presentation/import_export_section.dart';
import '../../reminders/presentation/reminders_page.dart';
import '../../sync/presentation/account_section.dart';
import '../../updates/presentation/updates_section.dart';
import 'calendar_sections.dart';

/// Settings (docs/UX_SPEC.md S12).
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PageScaffold(
      title: l10n.navSettings,
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: WTokens.space2),
        children: [
          Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AccountSection(),
                  Divider(),
                  _AppearanceSection(),
                  Divider(),
                  CalendarPreferencesSection(),
                  Divider(),
                  CalendarsSection(),
                  Divider(),
                  CategoriesSection(),
                  Divider(),
                  ImportExportSection(),
                  Divider(),
                  NotificationStatusSection(),
                  Divider(),
                  UpdatesSection(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AppearanceSection extends ConsumerWidget {
  const _AppearanceSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final mode = ref.watch(themeModeProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(l10n.settingsAppearanceTitle),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            WTokens.space4,
            0,
            WTokens.space4,
            WTokens.space4,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.settingsThemeLabel),
              const SizedBox(height: WTokens.space2),
              SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: ThemeMode.light,
                    icon: const Icon(Icons.light_mode_outlined),
                    label: Text(l10n.themeLight),
                  ),
                  ButtonSegment(
                    value: ThemeMode.dark,
                    icon: const Icon(Icons.dark_mode_outlined),
                    label: Text(l10n.themeDark),
                  ),
                  ButtonSegment(
                    value: ThemeMode.system,
                    icon: const Icon(Icons.brightness_auto_outlined),
                    label: Text(l10n.themeSystem),
                  ),
                ],
                selected: {mode},
                onSelectionChanged: (s) =>
                    ref.read(themeModeProvider.notifier).set(s.single),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
