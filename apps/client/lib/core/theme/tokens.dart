import 'dart:ui';

/// Design tokens from `design/tokens.json` (v1.1). This is the only palette in
/// the app. `test/core/theme/tokens_test.dart` fails if the values here drift
/// from the JSON file.
abstract final class WTokens {
  static const fontFamily = 'Inter';

  static const radiusEvent = 8.0;
  static const radiusCard = 12.0;
  static const radiusDialog = 16.0;

  /// 4 px base scale.
  static const spacing = <double>[4, 8, 12, 16, 20, 24, 32, 40, 48];
  static const space1 = 4.0;
  static const space2 = 8.0;
  static const space3 = 12.0;
  static const space4 = 16.0;
  static const space5 = 20.0;
  static const space6 = 24.0;
  static const space8 = 32.0;
  static const space10 = 40.0;
  static const space12 = 48.0;

  static const snapMinutes = 15;
  static const minorGridMinutes = 30;
  static const majorGridMinutes = 60;
  static const defaultStartHour = 6;
  static const defaultEndHour = 23;
  static const desktopTimeGutterPx = 64.0;
  static const mobileTimeGutterPx = 48.0;
  static const eventMinHeightDesktopPx = 28.0;
  static const eventMinHeightMobilePx = 40.0;
  static const categoryStripePx = 6.0;

  // From design/DESIGN_SYSTEM.md (not in tokens.json).
  static const sidebarWidth = 256.0;
  static const contentPadding = 24.0;
  static const mobilePadding = 16.0;
  static const buttonHeightDesktop = 40.0;
  static const buttonHeightTouch = 48.0;
}

/// One theme's color tokens.
final class WPalette {
  const WPalette({
    required this.bg,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceMuted,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.border,
    required this.primary,
    required this.primaryHover,
    required this.focus,
  });

  final Color bg;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceMuted;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color border;
  final Color primary;
  final Color primaryHover;
  final Color focus;

  static const dark = WPalette(
    bg: Color(0xFF0E1424),
    surface: Color(0xFF151F33),
    surfaceElevated: Color(0xFF1C2942),
    surfaceMuted: Color(0xFF202D47),
    textPrimary: Color(0xFFF4F7FF),
    textSecondary: Color(0xFFAAB6CC),
    textMuted: Color(0xFF8A98B1),
    border: Color(0xFF2B3A58),
    primary: Color(0xFF7047E8),
    primaryHover: Color(0xFF805CF0),
    focus: Color(0xFF4BA3FF),
  );

  static const light = WPalette(
    bg: Color(0xFFF4F6FB),
    surface: Color(0xFFFFFFFF),
    surfaceElevated: Color(0xFFFFFFFF),
    surfaceMuted: Color(0xFFEAF0FA),
    textPrimary: Color(0xFF172033),
    textSecondary: Color(0xFF526078),
    textMuted: Color(0xFF5F6B84),
    border: Color(0xFFDCE3EF),
    primary: Color(0xFF6540D8),
    primaryHover: Color(0xFF5633C6),
    focus: Color(0xFF176ED1),
  );
}

/// Seeded event categories (token key → color).
enum WCategory {
  work(Color(0xFF2878F0)),
  personal(Color(0xFF20A66A)),
  family(Color(0xFFB14FD8)),
  health(Color(0xFFE65A91)),
  sport(Color(0xFF8FA61C)),
  leisure(Color(0xFF10AFC0)),
  meeting(Color(0xFFE58A19)),
  important(Color(0xFFE4475D));

  const WCategory(this.color);
  final Color color;
}
