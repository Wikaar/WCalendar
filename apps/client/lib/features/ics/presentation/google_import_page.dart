import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/tokens.dart';
import '../../../core/widgets/components.dart';
import '../../../data/db/database.dart';
import '../../../data/providers.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../sharing/presentation/shared_calendars_page.dart';
import '../../sync/application/account_controller.dart';
import '../../sync/data/api_client.dart';

typedef _Json = Map<String, Object?>;

/// Launches [url] in the browser; replaceable in tests.
final urlLauncherProvider = Provider<Future<bool> Function(Uri url)>(
  (ref) =>
      (url) => launchUrl(url, mode: LaunchMode.externalApplication),
);

enum _Step { loading, notConfigured, connect, waiting, pick, importing, done }

/// One-time import from Google Calendar (docs/DECISIONS.md D15): the server
/// asks Google for read-only access, the user picks calendars, and their
/// events are copied into a WCalendar calendar, then synced to devices.
class GoogleImportPage extends ConsumerStatefulWidget {
  const GoogleImportPage({super.key});

  @override
  ConsumerState<GoogleImportPage> createState() => _GoogleImportPageState();
}

class _GoogleImportPageState extends ConsumerState<GoogleImportPage> {
  _Step _step = _Step.loading;
  String? _error;
  List<_Json> _sources = const [];
  final Set<String> _selected = {};
  String? _target;
  _Json? _summary;

  ApiClient? get _api => ref.read(accountControllerProvider.notifier).api;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refresh());
    });
  }

  Future<void> _guard(Future<void> Function(ApiClient api) body) async {
    final l10n = AppLocalizations.of(context);
    final api = _api;
    if (api == null) {
      setState(() {
        _error = l10n.googleImportSignIn;
        if (_step == _Step.loading || _step == _Step.importing) {
          _step = _Step.connect;
        }
      });
      return;
    }
    try {
      setState(() => _error = null);
      await body(api);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = sharingError(l10n, e);
        if (e.code == 'GOOGLE_NOT_CONNECTED') _step = _Step.connect;
        if (e.code == 'GOOGLE_NOT_CONFIGURED') _step = _Step.notConfigured;
        if (_step == _Step.loading || _step == _Step.importing) {
          _step = _sources.isEmpty ? _Step.connect : _Step.pick;
        }
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _error = sharingError(l10n, e);
        if (_step == _Step.loading) _step = _Step.connect;
        if (_step == _Step.importing) _step = _Step.pick;
      });
    }
  }

  Future<void> _refresh() => _guard((api) async {
    setState(() => _step = _Step.loading);
    final status = (await api.get('/imports/google/status'))! as _Json;
    if (!mounted) return;
    if (status['configured'] != true) {
      setState(() => _step = _Step.notConfigured);
      return;
    }
    if (status['connected'] != true) {
      setState(() => _step = _Step.connect);
      return;
    }
    final list = ((await api.get('/imports/google/calendars'))! as List)
        .cast<_Json>();
    if (!mounted) return;
    setState(() {
      _sources = list;
      _selected
        ..clear()
        ..addAll([
          for (final c in list)
            if (c['primary'] == true) c['id']! as String,
        ]);
      _step = _Step.pick;
    });
  });

  Future<void> _connect() => _guard((api) async {
    final r = (await api.post('/imports/google/connect'))! as _Json;
    final opened = await ref.read(urlLauncherProvider)(
      Uri.parse(r['authUrl']! as String),
    );
    if (!mounted) return;
    setState(() {
      _step = _Step.waiting;
      if (!opened) _error = AppLocalizations.of(context).googleBrowserFailed;
    });
  });

  Future<void> _import() => _guard((api) async {
    setState(() => _step = _Step.importing);
    final job =
        (await api.post(
              '/imports/google/jobs',
              body: {
                'sourceCalendarIds': _selected.toList(),
                'targetCalendarId': _target,
              },
            ))!
            as _Json;
    if (!mounted) return;
    unawaited(ref.read(accountControllerProvider.notifier).syncNow());
    setState(() {
      _summary = job['summary'] as _Json?;
      _step = _Step.done;
    });
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final targets = [
      for (final c
          in ref.watch(calendarsProvider).value ?? const <CalendarRow>[])
        if (!c.isArchived && (c.role == 'OWNER' || c.role == 'EDITOR')) c,
    ];
    if (_target == null || !targets.any((c) => c.id == _target)) {
      _target = targets
          .where((c) => c.isDefault)
          .followedBy(targets)
          .firstOrNull
          ?.id;
    }

    final Widget body = switch (_step) {
      _Step.loading || _Step.importing => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            if (_step == _Step.importing) ...[
              const SizedBox(height: WTokens.space4),
              Text(l10n.googleImporting),
            ],
          ],
        ),
      ),
      _Step.notConfigured => EmptyState(
        icon: Icons.cloud_off_outlined,
        title: l10n.googleNotConfigured,
        message: l10n.googleNotConfiguredBody,
      ),
      _Step.connect => EmptyState(
        icon: Icons.link,
        title: l10n.googleConnectTitle,
        message: l10n.googleConnectBody,
        action: FilledButton.icon(
          icon: const Icon(Icons.open_in_new),
          label: Text(l10n.googleConnect),
          onPressed: _connect,
        ),
      ),
      _Step.waiting => EmptyState(
        icon: Icons.open_in_browser,
        title: l10n.googleWaitingTitle,
        message: l10n.googleWaitingBody,
        action: Wrap(
          spacing: WTokens.space2,
          children: [
            TextButton(onPressed: _connect, child: Text(l10n.googleReopen)),
            FilledButton(onPressed: _refresh, child: Text(l10n.googleContinue)),
          ],
        ),
      ),
      _Step.pick => ListView(
        padding: const EdgeInsets.only(bottom: WTokens.space6),
        children: [
          SectionHeader(l10n.googleSourceCalendars),
          for (final c in _sources)
            CheckboxListTile(
              value: _selected.contains(c['id']),
              title: Text(c['summary']! as String),
              subtitle: c['primary'] == true ? Text(l10n.googlePrimary) : null,
              onChanged: (v) => setState(() {
                final id = c['id']! as String;
                v == true ? _selected.add(id) : _selected.remove(id);
              }),
            ),
          Padding(
            padding: const EdgeInsets.all(WTokens.space4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (targets.isEmpty)
                  Text(l10n.googleNoTargets)
                else
                  DropdownButtonFormField<String>(
                    initialValue: _target,
                    decoration: InputDecoration(
                      labelText: l10n.icsTargetCalendar,
                    ),
                    items: [
                      for (final c in targets)
                        DropdownMenuItem(value: c.id, child: Text(c.name)),
                    ],
                    onChanged: (v) => setState(() => _target = v),
                  ),
                const SizedBox(height: WTokens.space4),
                FilledButton(
                  onPressed: _selected.isEmpty || _target == null
                      ? null
                      : _import,
                  child: Text(l10n.googleImportAction),
                ),
              ],
            ),
          ),
        ],
      ),
      _Step.done => _SummaryView(
        summary: _summary,
        onClose: () => Navigator.of(context).pop(),
      ),
    };

    return Scaffold(
      appBar: AppBar(title: Text(l10n.googleImportTitle)),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null)
            Material(
              color: theme.colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(WTokens.space3),
                child: Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.onErrorContainer),
                ),
              ),
            ),
          Expanded(child: body),
        ],
      ),
    );
  }
}

class _SummaryView extends StatelessWidget {
  const _SummaryView({required this.summary, required this.onClose});

  final _Json? summary;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    int n(String key) => (summary?[key] as num?)?.toInt() ?? 0;
    final warnings = (summary?['warnings'] as List?)?.cast<String>() ?? [];
    return ListView(
      padding: const EdgeInsets.all(WTokens.space4),
      children: [
        const Icon(Icons.check_circle_outline, size: 48),
        const SizedBox(height: WTokens.space3),
        Text(
          l10n.googleDone(
            n('created'),
            n('updated'),
            n('deleted'),
            n('skipped'),
          ),
          textAlign: TextAlign.center,
        ),
        if (warnings.isNotEmpty) ...[
          const SizedBox(height: WTokens.space4),
          Text(l10n.icsPreviewWarnings(warnings.length)),
          for (final w in warnings.take(50))
            Text('! $w', style: Theme.of(context).textTheme.bodySmall),
        ],
        const SizedBox(height: WTokens.space4),
        FilledButton(onPressed: onClose, child: Text(l10n.googleClose)),
      ],
    );
  }
}
