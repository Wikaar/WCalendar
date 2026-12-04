import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../application/account_controller.dart';
import '../data/api_client.dart';
import 'auth_page.dart';

/// What went wrong with a Google sign-in, for the user.
String googleSignInError(AppLocalizations l10n, Object error) =>
    switch (error) {
      NetworkException() => l10n.authErrorNetwork,
      TimeoutException() => l10n.googleSignInTimeout,
      ApiException(code: 'ACCESS_DENIED') => l10n.googleSignInDenied,
      ApiException(code: 'CALENDAR_SCOPE_MISSING') =>
        l10n.googleSignInNoCalendar,
      ApiException(code: 'BROWSER_FAILED') => l10n.googleBrowserFailed,
      _ => l10n.authErrorGeneric,
    };

/// "Войти через Google" (docs/DECISIONS.md D19): signs in in the system
/// browser, asks what happens to this device's own data the first time,
/// then calls [onSignedIn]. Hidden when the build cannot sign in with
/// Google (web, no client id).
class GoogleSignInButton extends ConsumerStatefulWidget {
  const GoogleSignInButton({this.onSignedIn, this.filled = false, super.key});

  final VoidCallback? onSignedIn;

  /// Primary (filled) style, e.g. for "sign in again".
  final bool filled;

  @override
  ConsumerState<GoogleSignInButton> createState() => _GoogleSignInButtonState();
}

class _GoogleSignInButtonState extends ConsumerState<GoogleSignInButton> {
  bool _busy = false;

  Future<void> _run() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final controller = ref.read(accountControllerProvider.notifier);
    setState(() => _busy = true);
    messenger.showSnackBar(
      SnackBar(
        content: Text(l10n.googleSignInBrowser),
        duration: const Duration(minutes: 5),
      ),
    );
    try {
      final pending = await controller.signInWithGoogle(
        successPage: l10n.googleAuthDone,
        failurePage: l10n.googleAuthFailed,
      );
      messenger.hideCurrentSnackBar();
      if (pending != null) {
        if (!mounted) return;
        final keep = await askLinkChoice(context);
        if (keep == null) return;
        await controller.completeLink(pending, keepLocal: keep);
      }
      widget.onSignedIn?.call();
    } on Object catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(googleSignInError(l10n, e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(googleOAuthProvider) == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final icon = _busy
        ? const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.event_available_outlined);
    final label = Text(l10n.googleSignIn);
    final onPressed = _busy ? null : _run;
    return widget.filled
        ? FilledButton.icon(icon: icon, label: label, onPressed: onPressed)
        : OutlinedButton.icon(icon: icon, label: label, onPressed: onPressed);
  }
}
