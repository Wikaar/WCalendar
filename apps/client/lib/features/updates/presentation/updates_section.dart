import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../application/update_controller.dart';

/// "Обновления" block of the settings screen.
class UpdatesSection extends ConsumerWidget {
  const UpdatesSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final controller = ref.read(updateControllerProvider.notifier);
    final version = ref.watch(currentVersionProvider).value;
    final hasRepository = ref.watch(updateRepositoryProvider).isNotEmpty;
    final platform = ref.watch(updateInstallerProvider).platform;

    final children = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Text(
          l10n.settingsUpdatesTitle,
          style: theme.textTheme.titleMedium,
        ),
      ),
      if (version != null)
        ListTile(title: Text(l10n.updatesCurrentVersion(version.toString()))),
    ];

    if (platform == null) {
      children.add(ListTile(subtitle: Text(l10n.updatesWeb)));
    } else if (!hasRepository) {
      children.add(ListTile(subtitle: Text(l10n.updatesDisabledBuild)));
    } else {
      final autoCheck = ref.watch(autoCheckUpdatesProvider);
      children
        ..add(
          SwitchListTile(
            title: Text(l10n.updatesAutoCheck),
            subtitle: Text(l10n.updatesAutoCheckHint),
            value: autoCheck,
            onChanged: (value) =>
                ref.read(autoCheckUpdatesProvider.notifier).set(enabled: value),
          ),
        )
        ..add(
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: _UpdateStatus(
              state: ref.watch(updateControllerProvider),
              controller: controller,
            ),
          ),
        );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}

class _UpdateStatus extends StatelessWidget {
  const _UpdateStatus({required this.state, required this.controller});

  final UpdateState state;
  final UpdateController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final checkButton = OutlinedButton(
      onPressed: controller.check,
      child: Text(l10n.updatesCheckButton),
    );

    Widget column(List<Widget> items) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: items,
    );

    return switch (state) {
      UpdateIdle() => column([checkButton]),
      UpdateChecking() => column([
        Text(l10n.updatesChecking),
        const LinearProgressIndicator(),
      ]),
      UpdateUpToDate() => column([Text(l10n.updatesUpToDate), checkButton]),
      UpdateAvailable(:final release, :final asset) => column([
        Text(
          l10n.updatesAvailable(release.version.toString()),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        if (release.notes.trim().isNotEmpty) ...[
          Text(l10n.updatesWhatsNew),
          SelectableText(release.notes.trim()),
        ],
        if (asset == null)
          Text(l10n.updatesNoAsset)
        else
          FilledButton(
            onPressed: controller.downloadAndInstall,
            child: Text(l10n.updatesInstallButton),
          ),
      ]),
      UpdateDownloading(:final progress) => column([
        Text(l10n.updatesDownloading((progress * 100).round())),
        LinearProgressIndicator(value: progress),
      ]),
      UpdateInstalling() => column([Text(l10n.updatesInstalling)]),
      UpdateNeedsPermission() => column([
        Text(l10n.updatesNeedsPermission),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: controller.openInstallPermissionSettings,
              child: Text(l10n.updatesOpenPermissionSettings),
            ),
            FilledButton(
              onPressed: controller.retryInstall,
              child: Text(l10n.updatesContinue),
            ),
          ],
        ),
      ]),
      UpdateFailed(:final failure, :final asset) => column([
        Text(switch (failure) {
          UpdateFailure.network => l10n.updatesErrorNetwork,
          UpdateFailure.download => l10n.updatesErrorDownload,
          UpdateFailure.install => l10n.updatesErrorInstall,
        }, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        if (asset != null)
          FilledButton(
            onPressed: controller.downloadAndInstall,
            child: Text(l10n.updatesRetry),
          )
        else
          checkButton,
      ]),
    };
  }
}
