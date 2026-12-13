import 'package:material_ui/material_ui.dart';

/// Semantic tokens from THEME_ARCHITECTURE_PLAN.md, shared with hrn-desk and the PWA.
@immutable
class HrnTokens extends ThemeExtension<HrnTokens> {
  const HrnTokens({
    required this.brightness,
    required this.surface,
    required this.panel,
    required this.elevated,
    required this.border,
    required this.borderStrong,
    required this.borderFaint,
    required this.fillSubtle,
    required this.fillHover,
    required this.fillActive,
    required this.ink,
    required this.ink2,
    required this.ink3,
    required this.muted,
    required this.faint,
    required this.accent,
    required this.onAccent,
    required this.focus,
    required this.ok,
    required this.err,
    required this.warn,
    required this.codeBg,
    required this.codeInk,
    required this.diffAddBg,
    required this.diffAddInk,
    required this.diffDelBg,
    required this.diffDelInk,
    required this.reasoningRule,
    required this.reasoningInk,
    required this.approvalBg,
    required this.scrim,
    required this.shadow,
  });

  final Brightness brightness;
  final Color surface;
  final Color panel;
  final Color elevated;
  final Color border;
  final Color borderStrong;
  final Color borderFaint;
  final Color fillSubtle;
  final Color fillHover;
  final Color fillActive;
  final Color ink;
  final Color ink2;
  final Color ink3;
  final Color muted;
  final Color faint;
  final Color accent;
  final Color onAccent;
  final Color focus;
  final Color ok;
  final Color err;
  final Color warn;
  final Color codeBg;
  final Color codeInk;
  final Color diffAddBg;
  final Color diffAddInk;
  final Color diffDelBg;
  final Color diffDelInk;
  final Color reasoningRule;
  final Color reasoningInk;
  final Color approvalBg;
  final Color scrim;
  final Color shadow;

  bool get isDark => brightness == Brightness.dark;

  static const dark = HrnTokens(
    brightness: Brightness.dark,
    surface: Color(0xFF0B0C10),
    panel: Color(0xFF0F1014),
    elevated: Color(0xFA15171E),
    border: Color.fromRGBO(255, 255, 255, 0.07),
    borderStrong: Color.fromRGBO(255, 255, 255, 0.12),
    borderFaint: Color.fromRGBO(255, 255, 255, 0.035),
    fillSubtle: Color.fromRGBO(255, 255, 255, 0.03),
    fillHover: Color.fromRGBO(255, 255, 255, 0.05),
    fillActive: Color.fromRGBO(255, 255, 255, 0.08),
    ink: Color(0xFFF5F5F5),
    ink2: Color(0xFFC7C7C7),
    ink3: Color(0xFF949494),
    muted: Color(0xFF6B6B6B),
    faint: Color(0xFF4C4C4C),
    accent: Color(0xFFF5F5F5),
    onAccent: Color(0xFF0A0A0A),
    focus: Color.fromRGBO(255, 255, 255, 0.22),
    ok: Color(0xFF79C398),
    err: Color(0xFFD87981),
    warn: Color(0xFFD3B069),
    codeBg: Color.fromRGBO(0, 0, 0, 0.30),
    codeInk: Color(0xFFC7C7C7),
    diffAddBg: Color.fromRGBO(121, 195, 152, 0.085),
    diffAddInk: Color.fromRGBO(121, 195, 152, 0.95),
    diffDelBg: Color.fromRGBO(216, 121, 129, 0.085),
    diffDelInk: Color.fromRGBO(216, 121, 129, 0.95),
    reasoningRule: Color.fromRGBO(255, 255, 255, 0.07),
    reasoningInk: Color(0xFF949494),
    approvalBg: Color(0xFF15171E),
    scrim: Color.fromRGBO(0, 0, 0, 0.45),
    shadow: Color.fromRGBO(0, 0, 0, 0.42),
  );

  static const light = HrnTokens(
    brightness: Brightness.light,
    surface: Color(0xFFF4F5F8),
    panel: Color(0xFFFAFAFC),
    elevated: Color(0xFFFAFBFD),
    border: Color.fromRGBO(0, 0, 0, 0.075),
    borderStrong: Color.fromRGBO(0, 0, 0, 0.13),
    borderFaint: Color.fromRGBO(0, 0, 0, 0.04),
    fillSubtle: Color.fromRGBO(0, 0, 0, 0.028),
    fillHover: Color.fromRGBO(0, 0, 0, 0.045),
    fillActive: Color.fromRGBO(0, 0, 0, 0.07),
    ink: Color(0xFF15171C),
    ink2: Color(0xFF353841),
    ink3: Color(0xFF5C616B),
    muted: Color(0xFF7E838D),
    faint: Color(0xFFA4A8B0),
    accent: Color(0xFF15171C),
    onAccent: Color(0xFFFFFFFF),
    focus: Color.fromRGBO(0, 0, 0, 0.28),
    ok: Color(0xFF297A4B),
    err: Color(0xFFBE2D39),
    warn: Color(0xFF986416),
    codeBg: Color.fromRGBO(0, 0, 0, 0.035),
    codeInk: Color(0xFF2B2E35),
    diffAddBg: Color.fromRGBO(41, 122, 75, 0.09),
    diffAddInk: Color(0xFF297A4B),
    diffDelBg: Color.fromRGBO(190, 45, 57, 0.08),
    diffDelInk: Color(0xFFBE2D39),
    reasoningRule: Color.fromRGBO(0, 0, 0, 0.09),
    reasoningInk: Color(0xFF5C616B),
    approvalBg: Color(0xFFFFFFFF),
    scrim: Color.fromRGBO(20, 24, 32, 0.22),
    shadow: Color.fromRGBO(20, 24, 32, 0.12),
  );

  static HrnTokens of(BuildContext context) => Theme.of(context).extension<HrnTokens>() ?? dark;

  @override
  HrnTokens copyWith() => this;

  @override
  HrnTokens lerp(HrnTokens? other, double t) => (other == null || t < 0.5) ? this : other;
}

/// Depth built from the palette above: only black/white alpha, never a new hue.
extension HrnDepth on HrnTokens {
  /// Lifted card face. Light cards are pure white on the porcelain canvas.
  Color get card => isDark ? const Color(0xFF111217) : const Color(0xFFFFFFFF);

  /// Header strip on a card, one step above its face.
  Color get cardHeader => isDark ? const Color.fromRGBO(255, 255, 255, 0.022) : const Color(0xFFFAFBFD);

  /// Inset code well inside a card.
  Color get well => isDark ? const Color(0xFF0A0B0E) : const Color(0xFFF6F7F9);

  /// Top-edge light catch and the rest of the rim, for [RimPainter].
  Color get rimTop => isDark ? const Color.fromRGBO(255, 255, 255, 0.10) : const Color.fromRGBO(0, 0, 0, 0.07);
  Color get rimBottom => isDark ? const Color.fromRGBO(255, 255, 255, 0.045) : const Color.fromRGBO(0, 0, 0, 0.085);

  /// Translucent chrome behind the blur on the bars and the dock.
  Color get glass => isDark ? const Color.fromRGBO(11, 12, 16, 0.72) : const Color.fromRGBO(244, 245, 248, 0.74);
  Color get glassRaised => isDark ? const Color.fromRGBO(21, 23, 30, 0.78) : const Color.fromRGBO(255, 255, 255, 0.80);

  List<BoxShadow> get cardShadow => isDark
      ? const [BoxShadow(color: Color.fromRGBO(0, 0, 0, 0.35), offset: Offset(0, 1), blurRadius: 2)]
      : const [
          BoxShadow(color: Color.fromRGBO(15, 23, 42, 0.04), offset: Offset(0, 1), blurRadius: 2),
          BoxShadow(color: Color.fromRGBO(15, 23, 42, 0.08), offset: Offset(0, 6), blurRadius: 18, spreadRadius: -6),
        ];

  List<BoxShadow> get floatShadow => isDark
      ? const [
          BoxShadow(color: Color.fromRGBO(0, 0, 0, 0.40), offset: Offset(0, 2), blurRadius: 6),
          BoxShadow(color: Color.fromRGBO(0, 0, 0, 0.55), offset: Offset(0, 18), blurRadius: 40, spreadRadius: -10),
        ]
      : const [
          BoxShadow(color: Color.fromRGBO(15, 23, 42, 0.05), offset: Offset(0, 1), blurRadius: 3),
          BoxShadow(color: Color.fromRGBO(15, 23, 42, 0.12), offset: Offset(0, 16), blurRadius: 36, spreadRadius: -10),
        ];
}

/// Radii and type scale, from hrn-desk.
abstract final class Hrn {
  static const mono = 'CascadiaMono';
  static const rChip = 5.0;
  static const rControl = 8.0;
  static const rCard = 10.0;
  static const rInput = 11.0;
  static const rPrompt = 14.0;
  static const rPanel = 16.0;
  static const rDock = 22.0;
  static const target = 44.0;

  /// Inner radius for an element inset by [padding] inside a surface of [outer] radius.
  static double inner(double outer, double padding) => (outer - padding) < 6 ? 6 : outer - padding;

  static const tabular = [FontFeature.tabularFigures()];
}
