import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/time/clock.dart';
import '../../../core/time/zone.dart';
import '../../../core/widgets/components.dart';
import '../../../data/db/database.dart';
import '../../../data/providers.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../sync/application/account_controller.dart';
import '../data/ics_repository.dart';
import '../domain/ics.dart';
import 'google_import_page.dart';

final icsRepositoryProvider = Provider<IcsRepository>(
  (ref) => IcsRepository(
    ref.watch(databaseProvider),
    clock: ref.watch(clockProvider),
  ),
);

/// Calendars the user may add events to (local or OWNER/EDITOR).
List<CalendarRow> writableCalendars(List<CalendarRow> all) => [
  for (final c in all)
    if (!c.isArchived && c.role != 'VIEWER') c,
];

/// Settings → "Импорт и экспорт" (docs/PRODUCT_SPEC.md §5.9).
class ImportExportSection extends ConsumerWidget {
  const ImportExportSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final session = ref.watch(accountControllerProvider).session;
    final signedIn = session?.tokens != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(l10n.importExportTitle),
        ListTile(
          leading: const Icon(Icons.file_open_outlined),
          title: Text(l10n.icsImportTitle),
          subtitle: Text(l10n.icsImportSubtitle),
          onTap: () => _importIcs(context, ref),
        ),
        ListTile(
          leading: const Icon(Icons.ios_share_outlined),
          title: Text(l10n.icsExportTitle),
          subtitle: Text(l10n.icsExportSubtitle),
          onTap: () => _exportIcs(context, ref),
        ),
        // In Google mode the events are in Google Calendar already.
        if (session == null || !session.isGoogle)
          ListTile(
            leading: const Icon(Icons.cloud_download_outlined),
            title: Text(l10n.googleImportTitle),
            subtitle: Text(
              signedIn ? l10n.googleImportSubtitle : l10n.googleImportSignIn,
            ),
            enabled: signedIn,
            onTap: () => Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute<void>(builder: (_) => const GoogleImportPage()),
            ),
          ),
      ],
    );
  }

  Future<void> _importIcs(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['ics', 'ical', 'ifb', 'icalendar'],
    );
    if (files.isEmpty || !context.mounted) return;
    final Uint8List bytes;
    try {
      bytes = await files.first.readAsBytes();
    } on Object {
      messenger.showSnackBar(SnackBar(content: Text(l10n.icsReadFailed)));
      return;
    }
    if (!context.mounted) return;
    await importIcsText(context, ref, utf8.decode(bytes, allowMalformed: true));
  }

  Future<void> _exportIcs(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final calendars = (ref.read(calendarsProvider).value ?? const [])
        .where((c) => !c.isArchived)
        .toList();
    if (calendars.isEmpty) return;
    final repository = ref.read(icsRepositoryProvider);
    final calendar = await showDialog<CalendarRow>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.icsExportChoose),
        children: [
          for (final c in calendars)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, c),
              child: Text(c.name),
            ),
        ],
      ),
    );
    if (calendar == null) return;
    var name = calendar.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    if (name.isEmpty || name.startsWith('.')) name = 'calendar';
    try {
      final text = await repository.export(calendar.id);
      final saved = await FilePicker.saveFile(
        fileName: '$name.ics',
        bytes: Uint8List.fromList(utf8.encode(text)),
        mimeType: 'text/calendar',
      );
      if (saved != null) {
        messenger.showSnackBar(SnackBar(content: Text(l10n.icsExported)));
      }
    } on Object {
      messenger.showSnackBar(SnackBar(content: Text(l10n.icsExportFailed)));
    }
  }
}

/// Parses [text], shows the preview and imports into the chosen calendar.
Future<void> importIcsText(
  BuildContext context,
  WidgetRef ref,
  String text,
) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final IcsParseResult parsed;
  try {
    parsed = parseIcs(text, defaultZone: ref.read(displayTimeZoneIdProvider));
  } on IcsFormatException {
    messenger.showSnackBar(SnackBar(content: Text(l10n.icsNotCalendar)));
    return;
  }
  final calendars = writableCalendars(
    ref.read(calendarsProvider).value ?? const [],
  );
  if (calendars.isEmpty) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.icsNoWritable)));
    return;
  }
  // Read before the dialog: the caller may be gone when it closes.
  final repository = ref.read(icsRepositoryProvider);
  final target = await showDialog<String>(
    context: context,
    builder: (_) => IcsPreviewDialog(parsed: parsed, calendars: calendars),
  );
  if (target == null) return;
  final IcsImportSummary summary;
  try {
    summary = await repository.import(parsed, target);
  } on Object {
    messenger.showSnackBar(SnackBar(content: Text(l10n.icsImportFailed)));
    return;
  }
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        l10n.icsImported(summary.created, summary.updated, summary.skipped),
      ),
    ),
  );
}

/// What a file contains (events, series, problems) and where to put it.
class IcsPreviewDialog extends StatefulWidget {
  const IcsPreviewDialog({
    required this.parsed,
    required this.calendars,
    super.key,
  });

  final IcsParseResult parsed;
  final List<CalendarRow> calendars;

  @override
  State<IcsPreviewDialog> createState() => _IcsPreviewDialogState();
}

class _IcsPreviewDialogState extends State<IcsPreviewDialog> {
  late String _target = (widget.calendars.firstWhere(
    (c) => c.isDefault,
    orElse: () => widget.calendars.first,
  )).id;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final p = widget.parsed;
    final singles = p.events.where((e) => e.recurrenceKey == null).length;
    final series = p.events
        .where((e) => e.recurrenceKey == null && e.rule != null)
        .length;
    final issues = [
      for (final e in p.errors) (true, e),
      for (final w in p.warnings) (false, w),
    ];
    return AlertDialog(
      title: Text(p.calendarName ?? l10n.icsPreviewTitle),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.icsPreviewCounts(singles, series)),
            if (p.errors.isNotEmpty)
              Text(
                l10n.icsPreviewErrors(p.errors.length),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            if (p.warnings.isNotEmpty)
              Text(l10n.icsPreviewWarnings(p.warnings.length)),
            if (issues.isNotEmpty)
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 160),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final (isError, issue) in issues.take(50))
                        Text(
                          '${isError ? '✕' : '!'} ${issue.title}: '
                          '${issue.message}',
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _target,
              decoration: InputDecoration(labelText: l10n.icsTargetCalendar),
              items: [
                for (final c in widget.calendars)
                  DropdownMenuItem(value: c.id, child: Text(c.name)),
              ],
              onChanged: (v) => setState(() => _target = v ?? _target),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.actionCancel),
        ),
        FilledButton(
          onPressed: singles == 0
              ? null
              : () => Navigator.pop(context, _target),
          child: Text(l10n.icsImportAction),
        ),
      ],
    );
  }
}
