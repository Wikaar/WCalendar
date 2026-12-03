import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/calendar/presentation/calendar_page.dart';
import '../../features/sharing/presentation/shared_calendars_page.dart';
import '../../features/reminders/presentation/reminders_page.dart';
import '../../features/settings/presentation/settings_page.dart';
import '../../features/shell/app_shell.dart';
import '../../features/sync/presentation/email_link_pages.dart';
import '../../features/tasks/presentation/tasks_page.dart';

abstract final class AppRoutes {
  static const calendar = '/calendar';
  static const tasks = '/tasks';
  static const reminders = '/reminders';
  static const shared = '/shared';
  static const settings = '/settings';

  /// Email links (`{PublicBaseUrl}/verify-email?token=…`).
  static const verifyEmail = '/verify-email';
  static const resetPassword = '/reset-password';
}

final appRouterProvider = Provider<GoRouter>((ref) {
  GoRoute route(String path, GoRouterWidgetBuilder builder) =>
      GoRoute(path: path, builder: builder);

  final router = GoRouter(
    initialLocation: AppRoutes.calendar,
    routes: [
      route(
        AppRoutes.verifyEmail,
        (_, state) =>
            VerifyEmailPage(token: state.uri.queryParameters['token']),
      ),
      route(
        AppRoutes.resetPassword,
        (_, state) =>
            ResetPasswordPage(token: state.uri.queryParameters['token']),
      ),
      // Branch order must match ShellSection.
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [route(AppRoutes.calendar, (_, _) => const CalendarPage())],
          ),
          StatefulShellBranch(
            routes: [route(AppRoutes.tasks, (_, _) => const TasksPage())],
          ),
          StatefulShellBranch(
            routes: [
              route(AppRoutes.reminders, (_, _) => const RemindersPage()),
            ],
          ),
          StatefulShellBranch(
            routes: [
              route(AppRoutes.shared, (_, _) => const SharedCalendarsPage()),
            ],
          ),
          StatefulShellBranch(
            routes: [route(AppRoutes.settings, (_, _) => const SettingsPage())],
          ),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
