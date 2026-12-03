import 'package:material_ui/material_ui.dart';

import 'category_colors.dart';
import 'tokens.dart';

/// Token colors that have no exact Material [ColorScheme] slot, plus derived
/// semantic colors. Read with `WColors.of(context)`.
@immutable
final class WColors extends ThemeExtension<WColors> {
  const WColors({
    required this.palette,
    required this.isDark,
    required this.danger,
    required this.success,
    required this.warning,
  });

  final WPalette palette;
  final bool isDark;

  /// Error/destructive text and icons (Important category, contrast-adjusted).
  final Color danger;

  /// "Synced" state (Personal category, contrast-adjusted).
  final Color success;

  /// "Offline"/attention state (Meeting category, contrast-adjusted).
  final Color warning;

  static WColors of(BuildContext context) =>
      Theme.of(context).extension<WColors>()!;

  factory WColors.forPalette(WPalette p, {required bool isDark}) {
    Color text(Color c) => CategoryColors.ensureContrast(c, p.surface, 4.5);
    return WColors(
      palette: p,
      isDark: isDark,
      danger: text(WCategory.important.color),
      success: text(WCategory.personal.color),
      warning: text(WCategory.meeting.color),
    );
  }

  Color stripe(Color category) =>
      CategoryColors.stripe(category, palette.surface);

  Color tint(Color category) =>
      CategoryColors.tint(category, palette.surface, dark: isDark);

  @override
  WColors copyWith() => this;

  @override
  WColors lerp(WColors? other, double t) =>
      other == null || t < 0.5 ? this : other;
}

/// Builds the light and dark themes from design tokens.
abstract final class AppTheme {
  static ThemeData light({bool touch = false}) =>
      _build(WPalette.light, Brightness.light, touch: touch);

  static ThemeData dark({bool touch = false}) =>
      _build(WPalette.dark, Brightness.dark, touch: touch);

  /// Typography from design/DESIGN_SYSTEM.md. Inter, sizes/line heights:
  /// Display 28/34, H1 24/30, H2 20/26, Body 14/20, Caption 12/16.
  static TextTheme textTheme(WPalette p) {
    TextStyle style(
      double size,
      double height,
      FontWeight weight,
      Color color,
    ) => TextStyle(
      fontFamily: WTokens.fontFamily,
      fontSize: size,
      height: height / size,
      fontWeight: weight,
      color: color,
      letterSpacing: 0,
    );
    const regular = FontWeight.w400;
    const medium = FontWeight.w500;
    const semibold = FontWeight.w600;
    return TextTheme(
      displayLarge: style(28, 34, semibold, p.textPrimary),
      displayMedium: style(28, 34, semibold, p.textPrimary),
      displaySmall: style(28, 34, semibold, p.textPrimary),
      headlineLarge: style(24, 30, semibold, p.textPrimary),
      headlineMedium: style(24, 30, semibold, p.textPrimary),
      headlineSmall: style(24, 30, semibold, p.textPrimary),
      titleLarge: style(20, 26, semibold, p.textPrimary),
      titleMedium: style(16, 22, semibold, p.textPrimary),
      titleSmall: style(14, 20, semibold, p.textPrimary),
      bodyLarge: style(14, 20, regular, p.textPrimary),
      bodyMedium: style(14, 20, regular, p.textPrimary),
      bodySmall: style(12, 16, regular, p.textSecondary),
      labelLarge: style(14, 20, medium, p.textPrimary),
      labelMedium: style(12, 16, medium, p.textSecondary),
      labelSmall: style(11, 14, medium, p.textSecondary),
    );
  }

  /// Time labels: 12/16 medium, tabular figures.
  static TextStyle timeLabel(BuildContext context) =>
      Theme.of(context).textTheme.labelMedium!
          .copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

  static ThemeData _build(
    WPalette p,
    Brightness brightness, {
    required bool touch,
  }) {
    final isDark = brightness == Brightness.dark;
    final colors = WColors.forPalette(p, isDark: isDark);
    final text = textTheme(p);
    const onPrimary = Color(0xFFFFFFFF);
    final buttonHeight = touch
        ? WTokens.buttonHeightTouch
        : WTokens.buttonHeightDesktop;

    final scheme = ColorScheme(
      brightness: brightness,
      primary: p.primary,
      onPrimary: onPrimary,
      primaryContainer: Color.alphaBlend(
        p.primary.withValues(alpha: 0.18),
        p.surface,
      ),
      onPrimaryContainer: p.textPrimary,
      secondary: p.focus,
      onSecondary: onPrimary,
      error: colors.danger,
      onError: onPrimary,
      surface: p.surface,
      onSurface: p.textPrimary,
      onSurfaceVariant: p.textSecondary,
      surfaceDim: p.bg,
      surfaceBright: p.surfaceElevated,
      surfaceContainerLowest: p.bg,
      surfaceContainerLow: p.surface,
      surfaceContainer: p.surface,
      surfaceContainerHigh: p.surfaceElevated,
      surfaceContainerHighest: p.surfaceMuted,
      outline: p.border,
      outlineVariant: p.border,
      shadow: const Color(0xFF000000),
      scrim: const Color(0xFF000000),
      inverseSurface: p.textPrimary,
      onInverseSurface: p.bg,
      inversePrimary: p.primaryHover,
    );

    // Visible focus ring on every button (design system: focus rings must be
    // visible; glow is reserved for focus).
    final focusSide = WidgetStateProperty.resolveWith<BorderSide?>(
      (states) => states.contains(WidgetState.focused)
          ? BorderSide(color: p.focus, width: 2)
          : null,
    );
    final buttonShape = WidgetStatePropertyAll<OutlinedBorder>(
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(WTokens.radiusEvent),
      ),
    );
    final buttonPadding = const WidgetStatePropertyAll<EdgeInsetsGeometry>(
      EdgeInsets.symmetric(horizontal: WTokens.space4),
    );
    final buttonMinSize = WidgetStatePropertyAll<Size>(Size(64, buttonHeight));
    final buttonText = WidgetStatePropertyAll<TextStyle?>(text.labelLarge);

    OutlineInputBorder inputBorder(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(WTokens.radiusEvent),
          borderSide: BorderSide(color: color, width: width),
        );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: WTokens.fontFamily,
      textTheme: text,
      scaffoldBackgroundColor: p.bg,
      canvasColor: p.bg,
      dividerColor: p.border,
      focusColor: p.focus.withValues(alpha: 0.16),
      hoverColor: p.textPrimary.withValues(alpha: 0.05),
      visualDensity: touch ? VisualDensity.standard : VisualDensity.compact,
      materialTapTargetSize: touch
          ? MaterialTapTargetSize.padded
          : MaterialTapTargetSize.shrinkWrap,
      extensions: [colors],
      dividerTheme: DividerThemeData(color: p.border, thickness: 1, space: 1),
      appBarTheme: AppBarTheme(
        backgroundColor: p.bg,
        foregroundColor: p.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: text.titleLarge,
      ),
      cardTheme: CardThemeData(
        color: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(WTokens.radiusCard),
          side: BorderSide(color: p.border),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(WTokens.radiusDialog),
        ),
        titleTextStyle: text.titleLarge,
        contentTextStyle: text.bodyMedium,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(WTokens.radiusDialog),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.disabled)
                ? p.surfaceMuted
                : s.contains(WidgetState.hovered)
                ? p.primaryHover
                : p.primary,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.disabled) ? p.textMuted : onPrimary,
          ),
          side: focusSide,
          shape: buttonShape,
          padding: buttonPadding,
          minimumSize: buttonMinSize,
          textStyle: buttonText,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(p.textPrimary),
          side: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.focused)
                ? BorderSide(color: p.focus, width: 2)
                : BorderSide(color: p.border),
          ),
          shape: buttonShape,
          padding: buttonPadding,
          minimumSize: buttonMinSize,
          textStyle: buttonText,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(
            CategoryColors.ensureContrast(p.primary, p.surface, 4.5),
          ),
          side: focusSide,
          shape: buttonShape,
          padding: buttonPadding,
          minimumSize: buttonMinSize,
          textStyle: buttonText,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(p.textSecondary),
          side: focusSide,
          shape: buttonShape,
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: p.surfaceMuted,
        hintStyle: text.bodyMedium!.copyWith(color: p.textMuted),
        labelStyle: text.bodyMedium!.copyWith(color: p.textSecondary),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: WTokens.space3,
          vertical: WTokens.space3,
        ),
        border: inputBorder(p.border),
        enabledBorder: inputBorder(p.border),
        focusedBorder: inputBorder(p.focus, 2),
        errorBorder: inputBorder(colors.danger),
        focusedErrorBorder: inputBorder(colors.danger, 2),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: p.surfaceMuted,
        selectedColor: scheme.primaryContainer,
        side: BorderSide(color: p.border),
        labelStyle: text.labelMedium!.copyWith(color: p.textPrimary),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(WTokens.radiusEvent),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.primaryContainer,
        labelTextStyle: WidgetStatePropertyAll(text.labelMedium),
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(
            color: s.contains(WidgetState.selected)
                ? p.textPrimary
                : p.textSecondary,
          ),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: p.surface,
        indicatorColor: scheme.primaryContainer,
        selectedIconTheme: IconThemeData(color: p.textPrimary),
        unselectedIconTheme: IconThemeData(color: p.textSecondary),
        selectedLabelTextStyle: text.labelMedium!.copyWith(
          color: p.textPrimary,
        ),
        unselectedLabelTextStyle: text.labelMedium,
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: p.primary,
        foregroundColor: onPrimary,
        hoverColor: p.primaryHover,
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(WTokens.radiusCard),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? p.primary : null,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? onPrimary : p.textPrimary,
          ),
          side: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.focused)
                ? BorderSide(color: p.focus, width: 2)
                : BorderSide(color: p.border),
          ),
          shape: buttonShape,
          textStyle: WidgetStatePropertyAll(text.labelLarge),
        ),
      ),
      switchTheme: SwitchThemeData(
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? p.primary : p.surfaceMuted,
        ),
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? onPrimary : p.textSecondary,
        ),
        trackOutlineColor: WidgetStatePropertyAll(p.border),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: p.textSecondary,
        textColor: p.textPrimary,
        titleTextStyle: text.bodyMedium,
        subtitleTextStyle: text.bodySmall,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(WTokens.radiusEvent),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: p.textPrimary,
          borderRadius: BorderRadius.circular(6),
        ),
        textStyle: text.labelMedium!.copyWith(color: p.bg),
        waitDuration: const Duration(milliseconds: 400),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: p.surfaceElevated,
        contentTextStyle: text.bodyMedium,
        actionTextColor: CategoryColors.ensureContrast(
          p.primaryHover,
          p.surfaceElevated,
          4.5,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(WTokens.radiusCard),
          side: BorderSide(color: p.border),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: p.primary,
        linearTrackColor: p.surfaceMuted,
      ),
    );
  }
}
