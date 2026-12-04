import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/zone.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/account_controller.dart';
import '../data/api_client.dart';
import 'google_sign_in.dart';

/// Merge (true) or replace (false) this device's data when it is linked to
/// an account for the first time; null cancels.
Future<bool?> askLinkChoice(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.linkTitle),
      content: Text(l10n.linkText),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.actionCancel),
        ),
        OutlinedButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.linkReplace),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(l10n.linkKeep),
        ),
      ],
    ),
  );
}

/// Sign in with Google, or sign in / create an account on a WCalendar
/// server (docs/UX_SPEC.md S12).
class AuthPage extends ConsumerStatefulWidget {
  const AuthPage({this.server, this.email, super.key});

  /// Prefilled values (signing in again).
  final String? server;
  final String? email;

  @override
  ConsumerState<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends ConsumerState<AuthPage> {
  final _form = GlobalKey<FormState>();
  late final _server = TextEditingController(
    text: widget.server ?? (kIsWeb ? Uri.base.origin : ''),
  );
  late final _email = TextEditingController(text: widget.email);
  final _name = TextEditingController();
  final _password = TextEditingController();
  bool _register = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _server.dispose();
    _email.dispose();
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  String _message(AppLocalizations l10n, Object error) => switch (error) {
    NetworkException() => l10n.authErrorNetwork,
    ApiException(code: 'INVALID_CREDENTIALS') => l10n.authErrorCredentials,
    ApiException(code: 'EMAIL_TAKEN') => l10n.authErrorEmailTaken,
    ApiException(code: 'RATE_LIMITED') => l10n.authErrorRateLimited,
    ApiException(:final errors?) when errors.containsKey('password') =>
      l10n.authErrorPassword,
    ApiException(:final errors?) when errors.containsKey('email') =>
      l10n.authErrorEmail,
    _ => l10n.authErrorGeneric,
  };

  Future<void> _submit() async {
    final l10n = AppLocalizations.of(context);
    if (!_form.currentState!.validate()) return;
    final server = parseServerUrl(_server.text)!;
    final controller = ref.read(accountControllerProvider.notifier);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final pending = await controller.signIn(
        server: server,
        email: _email.text,
        password: _password.text,
        register: _register,
        displayName: _name.text,
        timezone: ref.read(displayTimeZoneIdProvider),
      );
      if (pending != null) {
        if (!mounted) return;
        final keep = await askLinkChoice(context);
        if (keep == null) {
          setState(() => _busy = false);
          return;
        }
        await controller.completeLink(pending, keepLocal: keep);
      }
      if (mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _message(l10n, e);
      });
    }
  }

  Future<void> _forgot() async {
    final l10n = AppLocalizations.of(context);
    final server = parseServerUrl(_server.text);
    if (server == null || _email.text.trim().isEmpty) {
      _form.currentState!.validate();
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await postPublic(
        ref.read(syncHttpClientProvider),
        server,
        '/auth/password/forgot',
        {'email': _email.text.trim()},
      );
      messenger.showSnackBar(SnackBar(content: Text(l10n.authForgotSent)));
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(_message(l10n, e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = WColors.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.authTitle)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Form(
              key: _form,
              child: ListView(
                padding: const EdgeInsets.all(WTokens.space4),
                children: [
                  if (ref.watch(googleOAuthProvider) != null) ...[
                    GoogleSignInButton(
                      onSignedIn: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(height: WTokens.space3),
                    Text(
                      l10n.authOrServer,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: WTokens.space3),
                  ],
                  SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(
                        value: false,
                        label: Text(l10n.authModeSignIn),
                      ),
                      ButtonSegment(
                        value: true,
                        label: Text(l10n.authModeRegister),
                      ),
                    ],
                    selected: {_register},
                    onSelectionChanged: _busy
                        ? null
                        : (v) => setState(() {
                            _register = v.single;
                            _error = null;
                          }),
                  ),
                  const SizedBox(height: WTokens.space4),
                  TextFormField(
                    controller: _server,
                    decoration: InputDecoration(
                      labelText: l10n.authServerLabel,
                      hintText: l10n.authServerHint,
                    ),
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    validator: (v) => parseServerUrl(v ?? '') == null
                        ? l10n.authServerInvalid
                        : null,
                  ),
                  if (_register) ...[
                    const SizedBox(height: WTokens.space3),
                    TextFormField(
                      controller: _name,
                      decoration: InputDecoration(
                        labelText: l10n.authNameLabel,
                      ),
                      textCapitalization: TextCapitalization.words,
                    ),
                  ],
                  const SizedBox(height: WTokens.space3),
                  TextFormField(
                    controller: _email,
                    decoration: InputDecoration(labelText: l10n.authEmailLabel),
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    autofillHints: const [AutofillHints.email],
                    validator: (v) =>
                        (v ?? '').contains('@') ? null : l10n.authErrorEmail,
                  ),
                  const SizedBox(height: WTokens.space3),
                  TextFormField(
                    controller: _password,
                    decoration: InputDecoration(
                      labelText: l10n.authPasswordLabel,
                      helperText: _register ? l10n.authPasswordHint : null,
                    ),
                    obscureText: true,
                    autofillHints: [
                      if (_register)
                        AutofillHints.newPassword
                      else
                        AutofillHints.password,
                    ],
                    validator: (v) {
                      final n = (v ?? '').length;
                      if (n == 0) return l10n.authErrorPassword;
                      if (_register && (n < 8 || n > 128)) {
                        return l10n.authErrorPassword;
                      }
                      return null;
                    },
                    onFieldSubmitted: (_) => _busy ? null : _submit(),
                  ),
                  if (_error case final error?) ...[
                    const SizedBox(height: WTokens.space3),
                    Text(error, style: TextStyle(color: colors.danger)),
                  ],
                  const SizedBox(height: WTokens.space4),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(
                            _register
                                ? l10n.authSubmitRegister
                                : l10n.authSubmitSignIn,
                          ),
                  ),
                  if (!_register)
                    TextButton(
                      onPressed: _busy ? null : _forgot,
                      child: Text(l10n.authForgotPassword),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
