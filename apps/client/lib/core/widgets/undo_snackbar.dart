import 'package:material_ui/material_ui.dart';

import '../../data/db/journal.dart';
import '../../l10n/generated/app_localizations.dart';

/// Confirms a change with an "Отменить" action (docs/UX_SPEC.md §6).
void showUndoSnackBar(BuildContext context, String message, UndoAction undo) {
  final l10n = AppLocalizations.of(context);
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        action: SnackBarAction(label: l10n.actionUndo, onPressed: undo),
      ),
    );
}
