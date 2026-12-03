import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/routing/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/account_controller.dart';
import '../data/api_client.dart';

/// The server that sent an email link: the signed-in server, else the web
/// origin the link was opened on (`PublicBaseUrl`).
Uri? _linkServer(WidgetRef ref) =>
    ref.read(accountControllerProvider).session?.server ??
    (kIsWeb ? parseServerUrl(Uri.base.origin) : null);

class _LinkScaffold extends StatelessWidget {
  const _LinkScaffold({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title), automaticallyImplyLeading: false),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.all(WTokens.space4),
            child: child,
          ),
        ),
      ),
    ),
  );
}

Widget _result(BuildContext context, String text, {bool error = false}) {
  final l10n = AppLocalizations.of(context);
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        text,
        textAlign: TextAlign.center,
        style: error ? TextStyle(color: WColors.of(context).danger) : null,
      ),
      const SizedBox(height: WTokens.space4),
      FilledButton(
        onPressed: () => context.go(AppRoutes.calendar),
        child: Text(l10n.openCalendar),
      ),
    ],
  );
}

/// `/verify-email?token=…` from the verification email.
class VerifyEmailPage extends ConsumerStatefulWidget {
  const VerifyEmailPage({required this.token, super.key});

  final String? token;

  @override
  ConsumerState<VerifyEmailPage> createState() => _VerifyEmailPageState();
}

class _VerifyEmailPageState extends ConsumerState<VerifyEmailPage> {
  late final Future<bool> _done = _verify();

  Future<bool> _verify() async {
    final server = _linkServer(ref);
    final token = widget.token;
    if (server == null || token == null || token.isEmpty) return false;
    try {
      await postPublic(
        ref.read(syncHttpClientProvider),
        server,
        '/auth/verify-email',
        {'token': token},
      );
    } on Object {
      return false;
    }
    final controller = ref.read(accountControllerProvider.notifier);
    try {
      await controller.refreshProfile();
    } on Object {
      // The profile is refreshed again with the next sign-in.
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return _LinkScaffold(
      title: l10n.verifyEmailTitle,
      child: FutureBuilder(
        future: _done,
        builder: (context, snapshot) => switch (snapshot.data) {
          null => Text(l10n.verifyEmailWorking, textAlign: TextAlign.center),
          true => _result(context, l10n.verifyEmailDone),
          false => _result(context, l10n.verifyEmailFailed, error: true),
        },
      ),
    );
  }
}

/// `/reset-password?token=…` from the password reset email.
class ResetPasswordPage extends ConsumerStatefulWidget {
  const ResetPasswordPage({required this.token, super.key});

  final String? token;

  @override
  ConsumerState<ResetPasswordPage> createState() => _ResetPasswordPageState();
}

class _ResetPasswordPageState extends ConsumerState<ResetPasswordPage> {
  final _form = GlobalKey<FormState>();
  final _password = TextEditingController();
  bool _busy = false;
  bool _done = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = AppLocalizations.of(context);
    if (!_form.currentState!.validate()) return;
    final server = _linkServer(ref);
    final token = widget.token;
    if (server == null || token == null || token.isEmpty) {
      setState(() => _error = l10n.verifyEmailFailed);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await postPublic(
        ref.read(syncHttpClientProvider),
        server,
        '/auth/password/reset',
        {'token': token, 'newPassword': _password.text},
      );
      if (mounted) setState(() => _done = true);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = switch (e) {
          NetworkException() => l10n.authErrorNetwork,
          ApiException(:final errors?) when errors.containsKey('newPassword') =>
            l10n.authErrorPassword,
          ApiException(code: 'INVALID_TOKEN') => l10n.verifyEmailFailed,
          _ => l10n.authErrorGeneric,
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (_done) {
      return _LinkScaffold(
        title: l10n.resetPasswordTitle,
        child: _result(context, l10n.resetPasswordDone),
      );
    }
    return _LinkScaffold(
      title: l10n.resetPasswordTitle,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              controller: _password,
              decoration: InputDecoration(
                labelText: l10n.authPasswordLabel,
                helperText: l10n.authPasswordHint,
              ),
              obscureText: true,
              autofillHints: const [AutofillHints.newPassword],
              validator: (v) => (v ?? '').length < 8 || (v ?? '').length > 128
                  ? l10n.authErrorPassword
                  : null,
              onFieldSubmitted: (_) => _busy ? null : _submit(),
            ),
            if (_error case final error?) ...[
              const SizedBox(height: WTokens.space3),
              Text(error, style: TextStyle(color: WColors.of(context).danger)),
            ],
            const SizedBox(height: WTokens.space4),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: Text(l10n.resetPasswordSubmit),
            ),
          ],
        ),
      ),
    );
  }
}
