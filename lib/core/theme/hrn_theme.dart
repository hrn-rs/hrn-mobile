import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// ThemeData built only from [HrnTokens]. No seed color: every scheme slot is a token, so no
/// Material tonal (purple) value can leak into a widget we forgot to style.
ThemeData buildTheme(HrnTokens t) {
  final scheme = ColorScheme(
    brightness: t.brightness,
    primary: t.accent,
    onPrimary: t.onAccent,
    primaryContainer: t.fillActive,
    onPrimaryContainer: t.ink,
    secondary: t.ink2,
    onSecondary: t.onAccent,
    secondaryContainer: t.fillActive,
    onSecondaryContainer: t.ink,
    tertiary: t.ink3,
    onTertiary: t.onAccent,
    error: t.err,
    onError: t.onAccent,
    errorContainer: t.diffDelBg,
    onErrorContainer: t.err,
    surface: t.surface,
    onSurface: t.ink,
    onSurfaceVariant: t.ink3,
    surfaceContainerLowest: t.surface,
    surfaceContainerLow: t.panel,
    surfaceContainer: t.panel,
    surfaceContainerHigh: t.elevated,
    surfaceContainerHighest: t.elevated,
    surfaceTint: Colors.transparent,
    outline: t.borderStrong,
    outlineVariant: t.border,
    shadow: t.shadow,
    scrim: t.scrim,
    inverseSurface: t.ink,
    onInverseSurface: t.surface,
    inversePrimary: t.ink2,
  );

  TextStyle s(double size, Color c, [FontWeight w = FontWeight.w400, double? h]) =>
      TextStyle(fontSize: size, color: c, fontWeight: w, height: h, letterSpacing: 0);

  final text = TextTheme(
    titleLarge: s(17, t.ink, FontWeight.w600, 1.3),
    titleMedium: s(15, t.ink, FontWeight.w600, 1.35),
    titleSmall: s(13, t.ink2, FontWeight.w600, 1.35),
    bodyLarge: s(15, t.ink2, FontWeight.w400, 1.55),
    bodyMedium: s(14, t.ink2, FontWeight.w400, 1.5),
    bodySmall: s(12.5, t.ink3, FontWeight.w400, 1.45),
    labelLarge: s(14, t.ink, FontWeight.w500),
    labelMedium: s(12, t.ink3, FontWeight.w500),
    labelSmall: s(11, t.muted, FontWeight.w400),
  );

  final hairline = BorderSide(color: t.border);
  final field = BorderSide(color: t.borderStrong);
  final buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Hrn.rControl));
  const buttonSize = Size(Hrn.target, Hrn.target);

  return ThemeData(
    useMaterial3: true,
    brightness: t.brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: t.surface,
    canvasColor: t.surface,
    cardColor: t.fillSubtle,
    dividerColor: t.border,
    splashFactory: NoSplash.splashFactory,
    highlightColor: t.fillHover,
    hoverColor: t.fillHover,
    focusColor: t.focus,
    splashColor: Colors.transparent,
    textTheme: text,
    extensions: [t],
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    iconTheme: IconThemeData(color: t.ink3, size: 20),
    dividerTheme: DividerThemeData(color: t.border, thickness: 1, space: 1),
    appBarTheme: AppBarTheme(
      backgroundColor: t.surface,
      surfaceTintColor: Colors.transparent,
      foregroundColor: t.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleMedium,
      systemOverlayStyle: t.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: t.isDark ? t.panel : t.surface,
      surfaceTintColor: Colors.transparent,
      scrimColor: t.scrim,
      elevation: 0,
      shape: Border(right: hairline),
      endShape: Border(left: hairline),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (st) => st.contains(WidgetState.disabled) ? t.fillActive : t.accent,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (st) => st.contains(WidgetState.disabled) ? t.faint : t.onAccent,
        ),
        overlayColor: WidgetStatePropertyAll(t.onAccent.withValues(alpha: 0.08)),
        minimumSize: const WidgetStatePropertyAll(buttonSize),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16)),
        shape: WidgetStatePropertyAll(buttonShape),
        elevation: const WidgetStatePropertyAll(0),
        textStyle: WidgetStatePropertyAll(s(14, t.onAccent, FontWeight.w500)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(t.ink2),
        overlayColor: WidgetStatePropertyAll(t.fillHover),
        side: WidgetStatePropertyAll(BorderSide(color: t.borderStrong)),
        minimumSize: const WidgetStatePropertyAll(buttonSize),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14)),
        shape: WidgetStatePropertyAll(buttonShape),
        textStyle: WidgetStatePropertyAll(s(14, t.ink2, FontWeight.w500)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(t.ink3),
        overlayColor: WidgetStatePropertyAll(t.fillHover),
        minimumSize: const WidgetStatePropertyAll(buttonSize),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
        shape: WidgetStatePropertyAll(buttonShape),
        textStyle: WidgetStatePropertyAll(s(13.5, t.ink3, FontWeight.w500)),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(t.ink3),
        overlayColor: WidgetStatePropertyAll(t.fillHover),
        minimumSize: const WidgetStatePropertyAll(buttonSize),
        shape: WidgetStatePropertyAll(buttonShape),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: t.isDark ? t.well : t.card,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
      hintStyle: s(14, t.muted),
      labelStyle: s(13, t.ink3),
      floatingLabelBehavior: FloatingLabelBehavior.never,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(Hrn.rInput), borderSide: field),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(Hrn.rInput), borderSide: field),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Hrn.rInput),
        borderSide: BorderSide(color: t.focus),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Hrn.rInput),
        borderSide: BorderSide(color: t.err.withValues(alpha: 0.5)),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Hrn.rInput),
        borderSide: BorderSide(color: t.err.withValues(alpha: 0.7)),
      ),
      errorStyle: s(12, t.err),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: t.ink,
      selectionColor: t.ink.withValues(alpha: 0.22),
      selectionHandleColor: t.ink2,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(t.ink.withValues(alpha: 0.16)),
      thickness: const WidgetStatePropertyAll(3),
      radius: const Radius.circular(2),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: t.elevated,
      contentTextStyle: s(13.5, t.ink2),
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Hrn.rCard),
        side: BorderSide(color: t.borderStrong),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: t.ink3, linearTrackColor: t.fillActive),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: t.elevated,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: t.elevated,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(Hrn.rPanel)),
        side: BorderSide(color: t.borderStrong),
      ),
    ),
  );
}
