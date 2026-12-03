import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:wcalendar/core/theme/category_colors.dart';
import 'package:wcalendar/core/theme/tokens.dart';

Color _hex(String value) =>
    Color(int.parse('FF${value.substring(1)}', radix: 16));

void main() {
  // Single palette rule: Dart constants must equal design/tokens.json.
  final json = jsonDecode(
    File('../../design/tokens.json').readAsStringSync(),
  ) as Map<String, Object?>;

  test('theme colors match tokens.json', () {
    final themes = json['themes']! as Map<String, Object?>;
    for (final (name, palette) in [
      ('dark', WPalette.dark),
      ('light', WPalette.light),
    ]) {
      final t = themes[name]! as Map<String, Object?>;
      final actual = {
        'bg': palette.bg,
        'surface': palette.surface,
        'surfaceElevated': palette.surfaceElevated,
        'surfaceMuted': palette.surfaceMuted,
        'textPrimary': palette.textPrimary,
        'textSecondary': palette.textSecondary,
        'textMuted': palette.textMuted,
        'border': palette.border,
        'primary': palette.primary,
        'primaryHover': palette.primaryHover,
        'focus': palette.focus,
      };
      expect(actual.keys.toSet(), t.keys.toSet(), reason: name);
      for (final entry in actual.entries) {
        expect(
          entry.value,
          _hex(t[entry.key]! as String),
          reason: '$name.${entry.key}',
        );
      }
    }
  });

  test('category colors match tokens.json', () {
    final categories = json['categories']! as Map<String, Object?>;
    expect(
      WCategory.values.map((c) => c.name).toSet(),
      categories.keys.toSet(),
    );
    for (final c in WCategory.values) {
      expect(c.color, _hex(categories[c.name]! as String), reason: c.name);
    }
  });

  test('spacing, radius and calendar values match tokens.json', () {
    expect(
      WTokens.spacing,
      (json['spacing']! as List).cast<num>().map((n) => n.toDouble()),
    );
    final radius = json['radius']! as Map<String, Object?>;
    expect(WTokens.radiusEvent, radius['event']);
    expect(WTokens.radiusCard, radius['card']);
    expect(WTokens.radiusDialog, radius['dialog']);
    final cal = json['calendar']! as Map<String, Object?>;
    expect(WTokens.snapMinutes, cal['snapMinutes']);
    expect(WTokens.minorGridMinutes, cal['minorGridMinutes']);
    expect(WTokens.majorGridMinutes, cal['majorGridMinutes']);
    expect(WTokens.defaultStartHour, cal['defaultStartHour']);
    expect(WTokens.defaultEndHour, cal['defaultEndHour']);
    expect(WTokens.desktopTimeGutterPx, cal['desktopTimeGutterPx']);
    expect(WTokens.mobileTimeGutterPx, cal['mobileTimeGutterPx']);
    expect(WTokens.eventMinHeightDesktopPx, cal['eventMinHeightDesktopPx']);
    expect(WTokens.eventMinHeightMobilePx, cal['eventMinHeightMobilePx']);
    expect(WTokens.categoryStripePx, cal['categoryStripePx']);
    expect(WTokens.fontFamily, json['fontFamily']);
  });

  group('accessibility of the palette', () {
    test('text tokens reach WCAG AA on their surfaces', () {
      for (final p in [WPalette.dark, WPalette.light]) {
        expect(
          CategoryColors.contrast(p.textPrimary, p.surface),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          CategoryColors.contrast(p.textSecondary, p.surface),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          CategoryColors.contrast(const Color(0xFFFFFFFF), p.primary),
          greaterThanOrEqualTo(4.5),
        );
      }
    });

    test('every category stripe reaches 3:1 in both themes', () {
      for (final p in [WPalette.dark, WPalette.light]) {
        for (final c in WCategory.values) {
          final stripe = CategoryColors.stripe(c.color, p.surface);
          expect(
            CategoryColors.contrast(stripe, p.surface),
            greaterThanOrEqualTo(3.0),
            reason: '${c.name} on ${p.surface}',
          );
        }
      }
    });

    test('stripe keeps colors that already pass and adjusts the rest', () {
      // Work passes on white; Leisure (2.65:1) needs darkening.
      expect(
        CategoryColors.stripe(WCategory.work.color, WPalette.light.surface),
        WCategory.work.color,
      );
      expect(
        CategoryColors.stripe(WCategory.leisure.color, WPalette.light.surface),
        isNot(WCategory.leisure.color),
      );
    });
  });
}
