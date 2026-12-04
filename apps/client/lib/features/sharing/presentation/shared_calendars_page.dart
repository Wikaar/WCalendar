import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/tokens.dart';
import '../../../core/widgets/components.dart';
import '../../../core/widgets/page_scaffold.dart';
import '../../../data/db/database.dart';
import '../../../data/providers.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../sync/application/account_controller.dart';
import '../../sync/data/api_client.dart';
import '../../sync/presentation/auth_page.dart';

typedef _Json = Map<String, Object?>;

/// Shared calendars (docs/UX_SPEC.md S9): invitations to the user, members
/// of their calendars, inviting by email. Online-only (docs/DECISIONS.md D15).
class SharedCalendarsPage extends ConsumerStatefulWidget {
  const SharedCalendarsPage({super.key});

  @override
  ConsumerState<SharedCalendarsPage> createState() =>
      _SharedCalendarsPageState();
}

class _SharedCalendarsPageState extends ConsumerState<SharedCalendarsPage> {
  Future<List<_Json>>? _invitations;
  bool _needsVerification = false;

  ApiClient? get _api => ref.read(accountControllerProvider.notifier).api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final api = _api;
    if (api == null) return;
    setState(() {
      _needsVerification = false;
      _invitations = api
          .get('/invitations')
          .then((r) => (r! as List).cast<_Json>())
          .catchError((Object e) {
            if (e is ApiException && e.code == 'EMAIL_NOT_VERIFIED') {
              if (mounted) setState(() => _needsVerification = true);
              return <_Json>[];
            }
            throw e;
          });
    });
  }

  Future<void> _answer(_Json invitation, {required bool accept}) async {
    final api = _api;
    if (api == null) return;
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await api.post(
        '/invitations/${invitation['id']}/${accept ? 'accept' : 'decline'}',
      );
      if (accept) {
        unawaited(ref.read(accountControllerProvider.notifier).syncNow());
      }
      messenger.showSnackBar(
        SnackBar(
          content: Text(accept ? l10n.sharingAccepted : l10n.sharingDeclined),
        ),
      );
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(sharingError(l10n, e))));
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final account = ref.watch(accountControllerProvider);
    if (account.session?.isGoogle ?? false) {
      // Google mode: sharing is done in Google Calendar; a calendar shared
      // with the user appears in their calendar list and syncs here.
      return PageScaffold(
        title: l10n.navShared,
        body: EmptyState(
          icon: Icons.groups_outlined,
          title: l10n.sharedGoogleTitle,
          message: l10n.sharedGoogleText,
          action: FilledButton.icon(
            icon: const Icon(Icons.open_in_new),
            label: Text(l10n.sharedGoogleOpen),
            onPressed: () => ref.read(browserLauncherProvider)(
              AccountSession.googleCalendarUrl,
            ),
          ),
        ),
      );
    }
    if (account.session == null || _api == null) {
      return PageScaffold(
        title: l10n.navShared,
        body: EmptyState(
          icon: Icons.groups_outlined,
          title: l10n.sharedEmptyTitle,
          message: l10n.sharingSignInText,
          action: FilledButton.icon(
            icon: const Icon(Icons.login),
            label: Text(l10n.accountSignIn),
            onPressed: () async {
              await Navigator.of(
                context,
                rootNavigator: true,
              ).push(MaterialPageRoute<void>(builder: (_) => const AuthPage()));
              if (mounted) _load();
            },
          ),
        ),
      );
    }
    final calendars = (ref.watch(calendarsProvider).value ?? const [])
        .where((c) => c.role != null && !c.isArchived)
        .toList();
    return PageScaffold(
      title: l10n.navShared,
      body: RefreshIndicator(
        onRefresh: () async {
          _load();
          await _invitations;
        },
        child: ListView(
          padding: const EdgeInsets.only(bottom: WTokens.space6),
          children: [
            SectionHeader(l10n.sharingInvitationsTitle),
            FutureBuilder<List<_Json>>(
              future: _invitations,
              builder: (context, snapshot) {
                if (_needsVerification) {
                  return ListTile(
                    leading: const Icon(Icons.mark_email_unread_outlined),
                    title: Text(l10n.sharingVerifyEmail),
                  );
                }
                if (snapshot.hasError) {
                  return ListTile(
                    leading: const Icon(Icons.cloud_off_outlined),
                    title: Text(sharingError(l10n, snapshot.error!)),
                    trailing: TextButton(
                      onPressed: _load,
                      child: Text(l10n.sharingRetry),
                    ),
                  );
                }
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Padding(
                    padding: EdgeInsets.all(WTokens.space4),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                final list = snapshot.data ?? const [];
                if (list.isEmpty) {
                  return ListTile(title: Text(l10n.sharingNoInvitations));
                }
                return Column(
                  children: [
                    for (final i in list)
                      ListTile(
                        leading: _ColorDot(i['calendarColorHex'] as String?),
                        title: Text(i['calendarName']! as String),
                        subtitle: Text(
                          l10n.sharingInvitedBy(
                            _name(i['invitedByName'], i['invitedByEmail']),
                            roleLabel(l10n, i['role']! as String),
                          ),
                        ),
                        isThreeLine: true,
                        trailing: Wrap(
                          spacing: WTokens.space2,
                          children: [
                            IconButton(
                              tooltip: l10n.sharingDecline,
                              icon: const Icon(Icons.close),
                              onPressed: () => _answer(i, accept: false),
                            ),
                            IconButton(
                              tooltip: l10n.sharingAccept,
                              icon: const Icon(Icons.check),
                              onPressed: () => _answer(i, accept: true),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
            SectionHeader(l10n.sharingMyCalendars),
            if (calendars.isEmpty)
              ListTile(title: Text(l10n.sharingNoSyncedCalendars)),
            for (final c in calendars)
              ListTile(
                leading: _ColorDot(c.colorHex),
                title: Text(c.name),
                subtitle: Text(roleLabel(l10n, c.role!)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context, rootNavigator: true).push(
                  MaterialPageRoute<void>(
                    builder: (_) => CalendarMembersPage(calendar: c),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Members and pending invitations of one calendar. The owner invites,
/// changes roles and removes; others can leave.
class CalendarMembersPage extends ConsumerStatefulWidget {
  const CalendarMembersPage({required this.calendar, super.key});

  final CalendarRow calendar;

  @override
  ConsumerState<CalendarMembersPage> createState() =>
      _CalendarMembersPageState();
}

class _CalendarMembersPageState extends ConsumerState<CalendarMembersPage> {
  Future<(List<_Json>, List<_Json>)>? _data;

  ApiClient? get _api => ref.read(accountControllerProvider.notifier).api;
  bool get _isOwner => widget.calendar.role == 'OWNER';
  String get _base => '/calendars/${widget.calendar.id}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final api = _api;
    if (api == null) return;
    setState(() {
      _data = () async {
        final members = (await api.get('$_base/members'))! as List;
        final pending = _isOwner
            ? (await api.get('$_base/invitations'))! as List
            : const <Object?>[];
        return (members.cast<_Json>(), pending.cast<_Json>());
      }();
    });
  }

  Future<void> _run(Future<void> Function(ApiClient api) action) async {
    final api = _api;
    if (api == null) return;
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action(api);
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(sharingError(l10n, e))));
    }
    if (mounted) _load();
  }

  Future<void> _invite() async {
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => const _InviteDialog(),
    );
    if (result == null || !mounted) return;
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await _run((api) async {
      await api.post(
        '$_base/invitations',
        body: {'email': result.$1, 'role': result.$2},
      );
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.sharingInviteSent(result.$1))),
      );
    });
  }

  Future<void> _leave(String userId) async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.sharingLeaveTitle),
        content: Text(l10n.sharingLeaveBody(widget.calendar.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.actionCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.sharingLeave),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final navigator = Navigator.of(context);
    await _run((api) async {
      await api.delete('$_base/members/$userId');
      unawaited(ref.read(accountControllerProvider.notifier).syncNow());
      navigator.pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final me = ref.watch(accountControllerProvider).session?.userId;
    return Scaffold(
      appBar: AppBar(title: Text(widget.calendar.name)),
      floatingActionButton: _isOwner
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.person_add_alt),
              label: Text(l10n.sharingInvite),
              onPressed: _invite,
            )
          : null,
      body: FutureBuilder<(List<_Json>, List<_Json>)>(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return EmptyState(
              icon: Icons.cloud_off_outlined,
              title: sharingError(l10n, snapshot.error!),
              action: TextButton(
                onPressed: _load,
                child: Text(l10n.sharingRetry),
              ),
            );
          }
          final data = snapshot.data;
          if (data == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final (members, pending) = data;
          return ListView(
            padding: const EdgeInsets.only(bottom: 96),
            children: [
              SectionHeader(l10n.sharingMembers),
              for (final m in members)
                _memberTile(context, m, isMe: m['userId'] == me),
              if (pending.isNotEmpty) ...[
                SectionHeader(l10n.sharingPending),
                for (final i in pending)
                  ListTile(
                    leading: const Icon(Icons.schedule_send_outlined),
                    title: Text(i['invitedEmail']! as String),
                    subtitle: Text(roleLabel(l10n, i['role']! as String)),
                    trailing: IconButton(
                      tooltip: l10n.sharingRevoke,
                      icon: const Icon(Icons.close),
                      onPressed: () => _run(
                        (api) => api.delete('$_base/invitations/${i['id']}'),
                      ),
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _memberTile(BuildContext context, _Json m, {required bool isMe}) {
    final l10n = AppLocalizations.of(context);
    final role = m['role']! as String;
    final userId = m['userId']! as String;
    final name = _name(m['displayName'], m['email']);
    Widget? trailing;
    if (isMe && role != 'OWNER') {
      trailing = TextButton(
        onPressed: () => _leave(userId),
        child: Text(l10n.sharingLeave),
      );
    } else if (_isOwner && role != 'OWNER') {
      trailing = PopupMenuButton<String>(
        tooltip: l10n.sharingMemberActions,
        onSelected: (value) => _run((api) async {
          if (value == 'REMOVE') {
            await api.delete('$_base/members/$userId');
          } else {
            await api.patch('$_base/members/$userId', body: {'role': value});
          }
        }),
        itemBuilder: (_) => [
          if (role != 'EDITOR')
            PopupMenuItem(
              value: 'EDITOR',
              child: Text(l10n.sharingMakeRole(roleLabel(l10n, 'EDITOR'))),
            ),
          if (role != 'VIEWER')
            PopupMenuItem(
              value: 'VIEWER',
              child: Text(l10n.sharingMakeRole(roleLabel(l10n, 'VIEWER'))),
            ),
          PopupMenuItem(value: 'REMOVE', child: Text(l10n.sharingRemove)),
        ],
      );
    }
    return ListTile(
      leading: CircleAvatar(
        child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase()),
      ),
      title: Text(isMe ? l10n.sharingYou(name) : name),
      subtitle: Text('${m['email']} · ${roleLabel(l10n, role)}'),
      trailing: trailing,
    );
  }
}

class _InviteDialog extends StatefulWidget {
  const _InviteDialog();

  @override
  State<_InviteDialog> createState() => _InviteDialogState();
}

class _InviteDialogState extends State<_InviteDialog> {
  final _email = TextEditingController();
  String _role = 'EDITOR';

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  bool get _valid {
    final text = _email.text.trim();
    final at = text.indexOf('@');
    return at > 0 && at < text.length - 1 && !text.contains(' ');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.sharingInviteTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _email,
            autofocus: true,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(labelText: l10n.authEmailLabel),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: WTokens.space3),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(
                value: 'EDITOR',
                label: Text(roleLabel(l10n, 'EDITOR')),
              ),
              ButtonSegment(
                value: 'VIEWER',
                label: Text(roleLabel(l10n, 'VIEWER')),
              ),
            ],
            selected: {_role},
            onSelectionChanged: (s) => setState(() => _role = s.first),
          ),
          const SizedBox(height: WTokens.space2),
          Text(
            _role == 'EDITOR' ? l10n.sharingEditorHint : l10n.sharingViewerHint,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.actionCancel),
        ),
        FilledButton(
          onPressed: _valid
              ? () => Navigator.pop(context, (_email.text.trim(), _role))
              : null,
          child: Text(l10n.sharingInviteSend),
        ),
      ],
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot(this.hex);

  final String? hex;

  @override
  Widget build(BuildContext context) {
    final value = int.tryParse((hex ?? '').replaceFirst('#', ''), radix: 16);
    return CircleAvatar(
      radius: 10,
      backgroundColor: value == null
          ? Theme.of(context).colorScheme.primary
          : Color(0xFF000000 | value),
    );
  }
}

String _name(Object? displayName, Object? email) {
  final name = (displayName as String?)?.trim() ?? '';
  return name.isEmpty ? (email as String? ?? '') : name;
}

String roleLabel(AppLocalizations l10n, String role) => switch (role) {
  'OWNER' => l10n.roleOwner,
  'EDITOR' => l10n.roleEditor,
  _ => l10n.roleViewer,
};

/// A user-facing message for a failed sharing or import request.
String sharingError(AppLocalizations l10n, Object error) => switch (error) {
  NetworkException() => l10n.sharingOffline,
  ApiException(code: 'ALREADY_MEMBER') => l10n.sharingErrAlreadyMember,
  ApiException(code: 'TOO_MANY_MEMBERS') => l10n.sharingErrTooMany,
  ApiException(code: 'INVITATION_EXPIRED') => l10n.sharingErrExpired,
  ApiException(code: 'EMAIL_NOT_VERIFIED') => l10n.sharingVerifyEmail,
  ApiException(code: 'GOOGLE_NOT_CONFIGURED') => l10n.googleNotConfigured,
  ApiException(code: 'GOOGLE_NOT_CONNECTED') => l10n.googleNotConnected,
  ApiException(code: 'GOOGLE_UNAVAILABLE') => l10n.googleUnavailable,
  ApiException(code: 'IMPORT_TOO_LARGE') => l10n.importTooLarge,
  ApiException(:final message) => message,
  _ => l10n.sharingFailed,
};
