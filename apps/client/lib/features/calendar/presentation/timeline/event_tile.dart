import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/tokens.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../events/domain/event_draft.dart';
import '../../../events/domain/occurrence.dart';
import '../calendar_format.dart';

/// Event block content (docs/UX_SPEC.md §4): category stripe + soft tint,
/// title first, then time when there is room. Color is never the only cue:
/// the title and time are always text, status is spelled out for screen
/// readers and shown as strike-through (cancelled) or italic (tentative).
class EventTile extends StatelessWidget {
  const EventTile({
    required this.occurrence,
    required this.height,
    required this.use24h,
    super.key,
  });

  final EventOccurrence occurrence;
  final double height;
  final bool use24h;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = WColors.of(context);
    final theme = Theme.of(context);
    final o = occurrence;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final format = CalendarFormat(locale);
    final status = EventStatus.of(o.event.status);
    final time = o.isAllDay
        ? l10n.allDay
        : format.timeRange(o.start, o.end, use24h: use24h);

    final titleStyle = theme.textTheme.labelMedium!.copyWith(
      color: status == EventStatus.cancelled
          ? colors.palette.textMuted
          : colors.palette.textPrimary,
      fontWeight: FontWeight.w600,
      decoration: status == EventStatus.cancelled
          ? TextDecoration.lineThrough
          : null,
      fontStyle: status == EventStatus.tentative ? FontStyle.italic : null,
    );
    final timeStyle = theme.textTheme.labelSmall!.copyWith(
      color: colors.palette.textSecondary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    final roomy = !o.isAllDay && height >= 40;
    final lines = ((height - 22) / 16).floor().clamp(1, 6);
    final title = o.event.title;

    final semantic = [
      title,
      time,
      if (o.look.categoryName != null) o.look.categoryName!,
      if (status == EventStatus.cancelled) l10n.statusCancelled,
      if (status == EventStatus.tentative) l10n.statusTentative,
      if (o.isRecurring) l10n.recurringEvent,
    ].join(', ');

    return Semantics(
      label: semantic,
      button: true,
      excludeSemantics: true,
      child: Container(
        decoration: BoxDecoration(
          color: colors.tint(o.look.color),
          borderRadius: BorderRadius.circular(WTokens.radiusEvent),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: WTokens.categoryStripePx,
              color: colors.stripe(o.look.color),
            ),
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: WTokens.space2 - 2,
                  vertical: height >= 28 ? 3 : 1,
                ),
                child: roomy
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: titleStyle,
                            maxLines: lines,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            time,
                            style: timeStyle,
                            maxLines: 1,
                            overflow: TextOverflow.clip,
                          ),
                        ],
                      )
                    : Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: title, style: titleStyle),
                            if (!o.isAllDay)
                              TextSpan(
                                text:
                                    '  ${format.time(o.start, use24h: use24h)}',
                                style: timeStyle,
                              ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
              ),
            ),
            if (o.isRecurring && height >= 40)
              Padding(
                padding: const EdgeInsets.only(top: 4, right: 4),
                child: Icon(
                  Icons.repeat,
                  size: 12,
                  color: colors.palette.textSecondary,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
