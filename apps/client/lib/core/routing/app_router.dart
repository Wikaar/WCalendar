import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/shell/app_shell.dart';

abstract final class AppRoutes {
  static const calendar = '/calendar';
  static const tasks = '/tasks';
  static const settings = '/settings';
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    initialLocation: AppRoutes.calendar,
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          for (final (path, section) in const [
            (AppRoutes.calendar, ShellSection.calendar),
            (AppRoutes.tasks, ShellSection.tasks),
            (AppRoutes.settings, ShellSection.settings),
          ])
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: path,
                  builder: (context, state) =>
                      SectionPlaceholder(section: section),
                ),
              ],
            ),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
