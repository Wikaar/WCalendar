import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/zone.dart';
import '../../../core/widgets/components.dart';
import '../../../core/widgets/page_scaffold.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../calendar/application/calendar_settings.dart';
import '../../calendar/presentation/calendar_format.dart';
import '../../events/presentation/event_actions.dart';
import '../../events/presentation/event_texts.dart';
import '../application/notifications.dart';
import '../platform/notification_service.dart';

/// Upcoming reminders and this device's notification status
/// (docs/UX_SPEC.md S08).
class RemindersPage extends ConsumerWidget {
  const RemindersPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final upcoming = ref.watch(upcomingRemindersProvider).value ?? const [];
    final display = ref.watch(displayZoneProvider);
    final settings = ref.watch(calendarSettingsProvider);
    final format = CalendarFormat(
      Localizations.localeOf(context).toLanguageTag(),
    );
    final colors = WColors.of(context);
    final theme = Theme.of(context);

    return PageScaffold(
      title: l10n.navReminders,
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: WTokens.space2),
        children: [
          const NotificationStatusSection(),
          const Divider(),
          SectionHeader(l10n.remindersUpcoming),
          if (upcoming.isEmpty)
            SizedBox(
              height: 280,
              child: EmptyState(
                icon: Icons.notifications_none,
                title: l10n.remindersEmptyTitle,
                message: l10n.remindersEmptyBody,
              ),
            ),
          for (final r in upcoming.take(100))
            Builder(
              builder: (context) {
                final fire = display.toWall(r.fireAtUtc);
                final o = r.occurrence;
                final when = o.isAllDay
                    ? '${format.dayMonth(o.start)} · ${l10n.allDay}'
                    : '${format.dayMonth(o.start)} · '
                          '${format.time(o.start, use24h: settings.use24h)}';
                return ListTile(
                  leading: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: colors.stripe(o.look.color),
                      shape: BoxShape.circle,
                    ),
                  ),
                  title: Text(o.event.title),
                  subtitle: Text(
                    '$when\n${reminderLabel(l10n, r.minutesBefore)} · '
                    '${format.shortDate(fire)} '
                    '${format.time(fire, use24h: settings.use24h)}',
                    style: theme.textTheme.bodySmall!.copyWith(
                      color: colors.palette.textSecondary,
                    ),
                  ),
                  isThreeLine: true,
                  onTap: () => openEventDetails(context, ref, o),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// Device switch and permission state; shared with Settings.
class NotificationStatusSection extends ConsumerWidget {
  const NotificationStatusSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(reminderControllerProvider);
    final service = ref.watch(notificationServiceProvider);
    final controller = ref.read(reminderControllerProvider.notifier);
    final colors = WColors.of(context);
    final theme = Theme.of(context);

    final (icon, text, color) = switch (state.permission) {
      _ when !service.isSupported => (
        Icons.notifications_off_outlined,
        l10n.notificationsUnsupported,
        colors.palette.textSecondary,
      ),
      NotificationPermission.granted => (
        Icons.notifications_active_outlined,
        service.canSchedule
            ? l10n.notificationsGranted
            : l10n.notificationsWebOpenTab,
        colors.success,
      ),
      NotificationPermission.denied => (
        Icons.notifications_off_outlined,
        l10n.notificationsDenied,
        colors.warning,
      ),
      _ => (
        Icons.notifications_none,
        l10n.notificationsNotDetermined,
        colors.palette.textSecondary,
      ),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(l10n.notificationsTitle),
        SwitchListTile(
          title: Text(l10n.notificationsOnDevice),
          value: state.enabled,
          onChanged: service.isSupported ? controller.setEnabled : null,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            WTokens.space4,
            0,
            WTokens.space4,
            WTokens.space3,
          ),
          child: Row(
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(width: WTokens.space3),
              Expanded(
                child: Text(
                  text,
                  style: theme.textTheme.bodyMedium!.copyWith(
                    color: colors.palette.textSecondary,
                  ),
                ),
              ),
              if (service.isSupported &&
                  state.enabled &&
                  state.permission != NotificationPermission.granted)
                TextButton(
                  onPressed: controller.requestPermission,
                  child: Text(l10n.notificationsAllow),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
