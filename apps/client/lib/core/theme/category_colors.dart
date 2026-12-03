import 'dart:math' as math;
import 'dart:ui';

/// WCAG 2.x contrast helpers and the category stripe/tint rules from
/// design/DESIGN_SYSTEM.md ("Palette rules").
abstract final class CategoryColors {
  /// WCAG relative luminance.
  static double luminance(Color c) {
    double channel(double v) => v <= 0.04045
        ? v / 12.92
        : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    return 0.2126 * channel(c.r) +
        0.7152 * channel(c.g) +
        0.0722 * channel(c.b);
  }

  static double contrast(Color a, Color b) {
    final la = luminance(a);
    final lb = luminance(b);
    final hi = math.max(la, lb);
    final lo = math.min(la, lb);
    return (hi + 0.05) / (lo + 0.05);
  }

  /// Non-text indicator minimum (WCAG 1.4.11).
  static const stripeMinContrast = 3.0;

  /// Stripe color for [category] on [surface]: reaches 3:1 (non-text).
  /// Also used for user-defined custom colors.
  static Color stripe(Color category, Color surface) =>
      ensureContrast(category, surface, stripeMinContrast);

  /// Darkens [color] on light backgrounds (lightens on dark ones) in HSL
  /// lightness until it has at least [minContrast] against [background].
  static Color ensureContrast(
    Color color,
    Color background,
    double minContrast,
  ) {
    if (contrast(color, background) >= minContrast) return color;
    final hsl = HslColor.fromColor(color);
    final darken = luminance(background) > 0.18;
    var lightness = hsl.lightness;
    for (var i = 0; i < 100; i++) {
      lightness = (lightness + (darken ? -0.01 : 0.01)).clamp(0.0, 1.0);
      final candidate = hsl.withLightness(lightness).toColor();
      if (contrast(candidate, background) >= minContrast) return candidate;
    }
    return darken ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
  }

  /// `#RRGGBB` (alpha dropped), the storage format of all colors.
  static String toHex(Color c) {
    String two(double v) =>
        (v * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
    return '#${two(c.r)}${two(c.g)}${two(c.b)}'.toUpperCase();
  }

  /// Parses `#RRGGBB`; returns null for anything else.
  static Color? fromHex(String? hex) {
    if (hex == null) return null;
    final match = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(hex.trim());
    if (match == null) return null;
    return Color(0xFF000000 | int.parse(match.group(1)!, radix: 16));
  }

  /// Soft background tint for event blocks and chips. Text on it always uses
  /// the theme's text colors, never the category color.
  static Color tint(Color category, Color surface, {required bool dark}) =>
      Color.lerp(surface, category, dark ? 0.22 : 0.14)!;
}

/// Minimal HSL conversion (dart:ui has none; material's HSLColor is avoided so
/// this file has no widget-library dependency).
final class HslColor {
  const HslColor(this.alpha, this.hue, this.saturation, this.lightness);

  factory HslColor.fromColor(Color color) {
    final r = color.r;
    final g = color.g;
    final b = color.b;
    final maxC = math.max(r, math.max(g, b));
    final minC = math.min(r, math.min(g, b));
    final delta = maxC - minC;
    final lightness = (maxC + minC) / 2;
    var hue = 0.0;
    if (delta != 0) {
      if (maxC == r) {
        hue = 60 * (((g - b) / delta) % 6);
      } else if (maxC == g) {
        hue = 60 * ((b - r) / delta + 2);
      } else {
        hue = 60 * ((r - g) / delta + 4);
      }
    }
    final saturation = delta == 0
        ? 0.0
        : delta / (1 - (2 * lightness - 1).abs());
    return HslColor(color.a, hue, saturation.clamp(0, 1), lightness);
  }

  final double alpha;
  final double hue;
  final double saturation;
  final double lightness;

  HslColor withLightness(double value) =>
      HslColor(alpha, hue, saturation, value);

  Color toColor() {
    final c = (1 - (2 * lightness - 1).abs()) * saturation;
    final x = c * (1 - ((hue / 60) % 2 - 1).abs());
    final m = lightness - c / 2;
    final (r, g, b) = switch (hue) {
      < 60 => (c, x, 0.0),
      < 120 => (x, c, 0.0),
      < 180 => (0.0, c, x),
      < 240 => (0.0, x, c),
      < 300 => (x, 0.0, c),
      _ => (c, 0.0, x),
    };
    return Color.from(alpha: alpha, red: r + m, green: g + m, blue: b + m);
  }
}
