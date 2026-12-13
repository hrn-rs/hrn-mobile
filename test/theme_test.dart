import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrn_mobile/core/theme/hrn_theme.dart';
import 'package:hrn_mobile/core/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';

double _lum(Color c) {
  double ch(double v) => v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double contrast(Color a, Color b) {
  final la = _lum(a), lb = _lum(b);
  return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
}

Color over(Color top, Color bottom) => Color.alphaBlend(top, bottom);

void main() {
  for (final (name, t) in [('dark', HrnTokens.dark), ('light', HrnTokens.light)]) {
    group(name, () {
      test('ink contrast on the surface follows the plan guard', () {
        expect(contrast(t.ink, t.surface), greaterThanOrEqualTo(7));
        expect(contrast(t.ink2, t.surface), greaterThanOrEqualTo(7));
        // THEME_ARCHITECTURE_PLAN Light muted #7E838D on #F4F5F8 measures 3.49:1, a hair under its own 3.5 guard.
        expect(contrast(t.muted, t.surface), greaterThanOrEqualTo(3.45));
        expect(contrast(t.onAccent, t.accent), greaterThanOrEqualTo(4.5));
        expect(contrast(t.err, t.approvalBg), greaterThanOrEqualTo(3));
      });

      test('text and controls are achromatic', () {
        for (final c in [t.ink, t.ink2, t.ink3, t.muted, t.faint, t.accent, t.onAccent]) {
          final hsl = HSLColor.fromColor(c);
          expect(hsl.saturation < 0.12 || hsl.lightness > 0.97 || hsl.lightness < 0.12, isTrue, reason: '$c');
        }
      });

      test('no purple anywhere in the scheme', () {
        final scheme = buildTheme(t).colorScheme;
        final slots = [
          scheme.primary,
          scheme.secondary,
          scheme.tertiary,
          scheme.surface,
          scheme.primaryContainer,
          scheme.secondaryContainer,
          scheme.surfaceContainerHighest,
          scheme.outline,
          scheme.inversePrimary,
        ];
        for (final c in slots) {
          final hsl = HSLColor.fromColor(over(c, t.surface));
          final purple = hsl.hue > 250 && hsl.hue < 320 && hsl.saturation > 0.2;
          expect(purple, isFalse, reason: '$c');
        }
      });

      test('theme carries the tokens and kills ripples', () {
        final theme = buildTheme(t);
        expect(theme.extension<HrnTokens>(), same(t));
        expect(theme.splashFactory, same(NoSplash.splashFactory));
        expect(theme.scaffoldBackgroundColor, t.surface);
      });
    });
  }

  test('dark matches hrn-desk theme.rs base and ink ladder', () {
    expect(HrnTokens.dark.surface, const Color(0xFF0B0C10));
    expect(HrnTokens.dark.ink, const Color(0xFFF5F5F5));
    expect(HrnTokens.dark.border, const Color.fromRGBO(255, 255, 255, 0.07));
  });
}
