import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/components.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/account_controller.dart';
import 'auth_page.dart';
import 'conflicts_page.dart';
import 'google_sign_in.dart';

/// Settings → "Аккаунт и синхронизация" (docs/UX_SPEC.md S12).
class AccountSection extends ConsumerWidget {
  const AccountSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = WColors.of(context);
    final account = ref.watch(accountControllerProvider);
    final controller = ref.read(accountControllerProvider.notifier);
    final session = account.session;
    const padding = EdgeInsets.fromLTRB(
      WTokens.space4,
      0,
      WTokens.space4,
      WTokens.space4,
    );

    if (session == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeader(l10n.accountTitle),
          Padding(
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.accountSignedOutText),
                const SizedBox(height: WTokens.space3),
                Wrap(
                  spacing: WTokens.space2,
                  runSpacing: WTokens.space2,
                  children: [
                    FilledButton.icon(
                      icon: const Icon(Icons.login),
                      label: Text(l10n.accountSignIn),
                      onPressed: () =>
                          Navigator.of(context, rootNavigator: true).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const AuthPage(),
                            ),
                          ),
                    ),
                    const GoogleSignInButton(),
                  ],
                ),
              ],
            ),
          ),
        ],
      );
    }

    final pending = ref.watch(pendingChangesProvider).value ?? 0;
    final conflicts = ref.watch(syncConflictsProvider).value ?? const [];
    final time = account.lastSyncAt == null
        ? null
        : DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag())
              .add_Hm()
              .format(account.lastSyncAt!.toLocal());
    final status = switch (account.status) {
      SyncPhase.syncing => l10n.syncStatusSyncing,
      SyncPhase.offline => l10n.syncStatusOffline,
      SyncPhase.error => l10n.syncStatusError,
      SyncPhase.signInAgain => l10n.syncStatusSignInAgain,
      _ => time == null ? l10n.syncStatusNever : l10n.syncStatusSynced(time),
    };
    final attention =
        account.status == SyncPhase.error ||
        account.status == SyncPhase.signInAgain;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(l10n.accountTitle),
        ListTile(
          leading: const Icon(Icons.account_circle_outlined),
          title: Text(
            session.displayName.isEmpty ? session.email : session.displayName,
          ),
          subtitle: Text(
            '${session.email}\n'
            '${session.isGoogle ? l10n.accountGoogleCalendar : l10n.accountServer(session.server.host)}',
          ),
          isThreeLine: true,
        ),
        if (!session.isGoogle && !session.emailVerified)
          ListTile(
            leading: Icon(
              Icons.mark_email_unread_outlined,
              color: colors.warning,
            ),
            title: Text(l10n.accountEmailNotVerified),
            trailing: TextButton(
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                try {
                  await controller.resendVerification();
                  messenger.showSnackBar(
                    SnackBar(content: Text(l10n.accountVerificationSent)),
                  );
                } on Object {
                  messenger.showSnackBar(
                    SnackBar(content: Text(l10n.authErrorGeneric)),
                  );
                }
              },
              child: Text(l10n.accountResendVerification),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: WTokens.space4),
          child: Text(
            status,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: attention ? colors.danger : null,
            ),
          ),
        ),
        if (pending > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              WTokens.space4,
              WTokens.space1,
              WTokens.space4,
              0,
            ),
            child: Text(
              l10n.syncPending(pending),
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (conflicts.isNotEmpty)
          ListTile(
            leading: Icon(Icons.call_split, color: colors.danger),
            title: Text(l10n.syncConflictsTile(conflicts.length)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute<void>(builder: (_) => const ConflictsPage()),
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(WTokens.space4),
          child: Wrap(
            spacing: WTokens.space2,
            runSpacing: WTokens.space2,
            children: [
              if (account.status == SyncPhase.signInAgain && session.isGoogle)
                const GoogleSignInButton(filled: true)
              else if (account.status == SyncPhase.signInAgain)
                FilledButton.icon(
                  icon: const Icon(Icons.login),
                  label: Text(l10n.accountSignIn),
                  onPressed: () =>
                      Navigator.of(context, rootNavigator: true).push(
                        MaterialPageRoute<void>(
                          builder: (_) => AuthPage(
                            server: session.server.toString(),
                            email: session.email,
                          ),
                        ),
                      ),
                )
              else
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.sync),
                  label: Text(l10n.accountSyncNow),
                  onPressed: account.status == SyncPhase.syncing
                      ? null
                      : controller.syncNow,
                ),
              OutlinedButton.icon(
                icon: const Icon(Icons.logout),
                label: Text(l10n.accountSignOut),
                onPressed: () => _confirmSignOut(context, ref, pending),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _confirmSignOut(
    BuildContext context,
    WidgetRef ref,
    int pending,
  ) async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.signOutConfirmTitle),
        content: Text(
          [
            l10n.signOutConfirmText,
            if (pending > 0) l10n.signOutPendingWarning(pending),
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.actionCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.accountSignOut),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(accountControllerProvider.notifier).signOut();
    }
  }
}

/// Sidebar badge: the sync state at a glance (docs/PRODUCT_SPEC.md §5.11).
class AccountSyncBadge extends ConsumerWidget {
  const AccountSyncBadge({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountControllerProvider);
    final conflicts = ref.watch(syncConflictsProvider).value ?? const [];
    final status = switch (account.status) {
      SyncPhase.signedOut => SyncStatus.localOnly,
      SyncPhase.syncing => SyncStatus.syncing,
      SyncPhase.offline => SyncStatus.offline,
      SyncPhase.error || SyncPhase.signInAgain => SyncStatus.attention,
      SyncPhase.idle =>
        conflicts.isEmpty ? SyncStatus.synced : SyncStatus.attention,
    };
    return SyncStatusBadge(status: status);
  }
}
