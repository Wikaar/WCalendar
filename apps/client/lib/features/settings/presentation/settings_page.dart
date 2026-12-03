import 'package:material_ui/material_ui.dart';

import '../../updates/presentation/updates_section.dart';

/// Settings screen. Phase 0 contains only the update block; the remaining
/// sections from docs/UX_SPEC.md (S12) follow in later phases.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        children: [
          Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: const UpdatesSection(),
            ),
          ),
        ],
      ),
    );
  }
}
