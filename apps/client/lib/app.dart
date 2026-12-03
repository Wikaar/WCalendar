import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/routing/app_router.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_mode_controller.dart';
import 'features/home_widgets/home_widgets.dart';
import 'features/sync/application/account_controller.dart';
import 'l10n/generated/app_localizations.dart';

/// Root widget.
class WCalendarApp extends ConsumerWidget {
  const WCalendarApp({super.key});

  /// Touch-first platforms get 48 px controls, desktop/web 40 px.
  static bool get _touch =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);
    // Starts syncing at launch when an account is signed in.
    ref.watch(accountControllerProvider.select((s) => s.session != null));
    // Android home screen widgets (agenda, month).
    ref.watch(homeWidgetSyncProvider);
    return MaterialApp.router(
      onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
      routerConfig: router,
      debugShowCheckedModeBanner: false,
      locale: const Locale('ru'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      themeMode: ref.watch(themeModeProvider),
      theme: AppTheme.light(touch: _touch),
      darkTheme: AppTheme.dark(touch: _touch),
    );
  }
}
