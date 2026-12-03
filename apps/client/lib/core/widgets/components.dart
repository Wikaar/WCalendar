import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';

/// Centered icon + title + message for screens without content.
class EmptyState extends StatelessWidget {
  const EmptyState({
    required this.icon,
    required this.title,
    this.message,
    this.action,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = WColors.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(WTokens.space6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: colors.palette.surfaceMuted,
                  borderRadius: BorderRadius.circular(WTokens.radiusCard),
                ),
                child: Icon(icon, color: colors.palette.textSecondary),
              ),
              const SizedBox(height: WTokens.space4),
              Text(
                title,
                style: theme.textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              if (message != null) ...[
                const SizedBox(height: WTokens.space2),
                Text(
                  message!,
                  style: theme.textTheme.bodyMedium!.copyWith(
                    color: colors.palette.textSecondary,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
              if (action != null) ...[
                const SizedBox(height: WTokens.space4),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Small uppercase-free section label used in the sidebar and settings.
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(
        WTokens.space3,
        WTokens.space4,
        WTokens.space3,
        WTokens.space2,
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium!.copyWith(
          color: WColors.of(context).palette.textMuted,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

/// Category label: colored dot (contrast-adjusted stripe color) + name.
/// The name is always shown, so color is never the only cue.
class CategoryChip extends StatelessWidget {
  const CategoryChip({
    required this.name,
    required this.color,
    this.icon,
    super.key,
  });

  final String name;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final colors = WColors.of(context);
    final stripe = colors.stripe(color);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: WTokens.space2,
        vertical: WTokens.space1,
      ),
      decoration: BoxDecoration(
        color: colors.tint(color),
        borderRadius: BorderRadius.circular(WTokens.radiusEvent),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null)
            Icon(icon, size: 14, color: stripe)
          else
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: stripe, shape: BoxShape.circle),
            ),
          const SizedBox(width: WTokens.space2),
          Text(
            name,
            style: Theme.of(context).textTheme.labelMedium!
                .copyWith(color: colors.palette.textPrimary),
          ),
        ],
      ),
    );
  }
}

/// Sync state from docs/PRODUCT_SPEC.md §5.11 plus `localOnly` (no server yet).
enum SyncStatus { localOnly, synced, syncing, offline, attention }

/// Icon + label badge; the label carries the meaning, color supports it.
class SyncStatusBadge extends StatelessWidget {
  const SyncStatusBadge({required this.status, super.key});

  final SyncStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = WColors.of(context);
    final (icon, label, color) = switch (status) {
      SyncStatus.localOnly => (
        Icons.phone_android_outlined,
        l10n.syncLocalOnly,
        colors.palette.textSecondary,
      ),
      SyncStatus.synced => (
        Icons.cloud_done_outlined,
        l10n.syncSynced,
        colors.success,
      ),
      SyncStatus.syncing => (
        Icons.sync,
        l10n.syncSyncing,
        colors.palette.textSecondary,
      ),
      SyncStatus.offline => (
        Icons.cloud_off_outlined,
        l10n.syncOffline,
        colors.warning,
      ),
      SyncStatus.attention => (
        Icons.error_outline,
        l10n.syncAttention,
        colors.danger,
      ),
    };
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: WTokens.space2),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium!
                  .copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}
