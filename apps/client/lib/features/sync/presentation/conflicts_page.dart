import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/tokens.dart';
import '../../../core/widgets/components.dart';
import '../../../data/db/database.dart';
import '../../../data/providers.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/account_controller.dart';
import '../application/sync_engine.dart';
import '../data/entity_codec.dart';

/// Changes the server did not accept as they are (docs/UX_SPEC.md S12):
/// keep this device's version or take the server's.
class ConflictsPage extends ConsumerWidget {
  const ConflictsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final conflicts = ref.watch(syncConflictsProvider).value ?? const [];
    return Scaffold(
      appBar: AppBar(title: Text(l10n.conflictsTitle)),
      body: conflicts.isEmpty
          ? EmptyState(
              icon: Icons.check_circle_outline,
              title: l10n.conflictsEmpty,
            )
          : ListView.separated(
              padding: const EdgeInsets.all(WTokens.space4),
              itemCount: conflicts.length,
              separatorBuilder: (_, _) =>
                  const SizedBox(height: WTokens.space3),
              itemBuilder: (context, i) => _ConflictCard(conflicts[i]),
            ),
    );
  }
}

class _ConflictCard extends ConsumerWidget {
  const _ConflictCard(this.conflict);

  final SyncConflictRow conflict;

  static String? _title(Object? row) => switch (row) {
    final CalendarRow c => c.name,
    final CategoryRow c => c.name,
    final EventRow e => e.title,
    final TaskRow t => t.title,
    final Json json => (json['title'] ?? json['name']) as String?,
    _ => null,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final db = ref.watch(databaseProvider);
    final server = conflict.serverJson == null
        ? null
        : decodeJson(conflict.serverJson!);
    final versionConflict = conflict.code == ConflictCodes.versionConflict;
    final reason = switch (conflict.code) {
      ConflictCodes.versionConflict => l10n.conflictVersion,
      ConflictCodes.deletedOnServer => l10n.conflictDeleted,
      final code => l10n.conflictRejected(code),
    };
    final rejected =
        !versionConflict && conflict.code != ConflictCodes.deletedOnServer;
    final controller = ref.read(accountControllerProvider.notifier);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(WTokens.space4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FutureBuilder(
              future: EntityCodec(db)
                  .row(conflict.entityType, conflict.entityId),
              builder: (context, snapshot) {
                final title = _title(snapshot.data?.data);
                return Text(
                  title == null || title.isEmpty
                      ? l10n.conflictUntitled
                      : title,
                  style: theme.textTheme.titleMedium,
                );
              },
            ),
            const SizedBox(height: WTokens.space1),
            Text(reason),
            if (versionConflict ? _title(server) : null case final title?)
              Text(
                l10n.conflictServerVersion(title),
                style: theme.textTheme.bodySmall,
              ),
            const SizedBox(height: WTokens.space3),
            Wrap(
              spacing: WTokens.space2,
              runSpacing: WTokens.space2,
              children: [
                if (!rejected)
                  FilledButton.tonal(
                    onPressed: () =>
                        controller.resolve(conflict, keepMine: true),
                    child: Text(l10n.conflictKeepMine),
                  ),
                OutlinedButton(
                  onPressed: () =>
                      controller.resolve(conflict, keepMine: false),
                  child: Text(
                    rejected ? l10n.conflictDiscard : l10n.conflictTakeServer,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
