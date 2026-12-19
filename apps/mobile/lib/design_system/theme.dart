import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// BMKG typography scale (docs/DESIGN-BRIEF.md §7.3), Plus Jakarta Sans font.
/// `tabular` is required for amounts, percentages, and numeric dates.
/// Base styles are cached once so theme transitions and 60/90fps animations avoid GoogleFonts lookups per frame.
abstract final class BmkgText {
  static TextStyle _base(double size, double line, FontWeight weight, {double spacing = 0, bool tabular = false}) =>
      GoogleFonts.plusJakartaSans(fontSize: size, height: line / size, fontWeight: weight, letterSpacing: spacing, fontFeatures: tabular ? bmkgTabular : null);

  static final TextStyle _hero = _base(32, 40, FontWeight.w700, spacing: -0.32, tabular: true);
  static final TextStyle _display = _base(22, 30, FontWeight.w700, tabular: true);
  static final TextStyle _screen = _base(18, 26, FontWeight.w600);
  static final TextStyle _section = _base(15, 22, FontWeight.w600);
  static final TextStyle _bodyStrong = _base(13, 20, FontWeight.w600);
  static final TextStyle _bodyStrongTab = _base(13, 20, FontWeight.w600, tabular: true);
  static final TextStyle _body = _base(13, 20, FontWeight.w400);
  static final TextStyle _bodyTab = _base(13, 20, FontWeight.w400, tabular: true);
  static final TextStyle _caption = _base(11, 16, FontWeight.w500);
  static final TextStyle _captionTab = _base(11, 16, FontWeight.w500, tabular: true);

  static TextStyle _tint(TextStyle style, Color? color) => color == null ? style : style.copyWith(color: color);

  /// 32/40 Bold, -1%: hero amount.
  static TextStyle amountHero([Color? color]) => _tint(_hero, color);

  /// 22/30 Bold.
  static TextStyle amountDisplay([Color? color]) => _tint(_display, color);

  /// 18/26 SemiBold: screen title.
  static TextStyle headingScreen([Color? color]) => _tint(_screen, color);

  /// 15/22 SemiBold: section title.
  static TextStyle headingSection([Color? color]) => _tint(_section, color);

  /// 13/20 SemiBold.
  static TextStyle bodyStrong([Color? color, bool tabular = false]) => _tint(tabular ? _bodyStrongTab : _bodyStrong, color);

  /// 13/20 Regular.
  static TextStyle body([Color? color, bool tabular = false]) => _tint(tabular ? _bodyTab : _body, color);

  /// 11/16 Medium: caption, small label, badge.
  static TextStyle caption([Color? color, bool tabular = false]) => _tint(tabular ? _captionTab : _caption, color);
}

/// System status & navigation bar overlay style matching light/dark contrast.
SystemUiOverlayStyle bmkgOverlayStyle(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
    statusBarBrightness: dark ? Brightness.dark : Brightness.light,
    systemNavigationBarColor: dark ? BmkgColors.dark.bgSurface : BmkgColors.light.bgSurface,
    systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
  );
}

/// Global Light/Dark theme. Colors come from [BmkgColors]; components read them via `context.bmkg`.
ThemeData buildBmkgTheme(Brightness brightness) {
  final c = brightness == Brightness.dark ? BmkgColors.dark : BmkgColors.light;
  final scheme = ColorScheme.fromSeed(seedColor: c.brandPrimary, brightness: brightness).copyWith(
    primary: c.brandPrimary,
    onPrimary: c.textOnBrand,
    secondary: c.brandCta,
    onSecondary: c.textOnCta,
    error: c.expenseText,
    onError: c.textOnBrand,
    surface: c.bgSurface,
    onSurface: c.textPrimary,
    outline: c.borderControl,
    outlineVariant: c.borderSubtle,
  );
  final base = ThemeData(
    useMaterial3: true,
    visualDensity: VisualDensity.standard,
    colorScheme: scheme,
    brightness: brightness,
    scaffoldBackgroundColor: c.bgCanvas,
  );
  final text = GoogleFonts.plusJakartaSansTextTheme(base.textTheme).apply(bodyColor: c.textPrimary, displayColor: c.textPrimary);
  final controlShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(BmkgRadius.r12));
  final buttonText = BmkgText.bodyStrong();
  WidgetStateProperty<Color?> pressOnlyOverlay(Color color) =>
      WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.pressed) ? color : Colors.transparent);
  OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(BmkgRadius.r12),
    borderSide: BorderSide(color: color, width: width),
  );
  const sheetTop = BorderRadius.vertical(top: Radius.circular(BmkgRadius.r24));

  return base.copyWith(
    extensions: [c],
    textTheme: text,
    dividerColor: c.borderSubtle,
    hoverColor: Colors.transparent,
    focusColor: Colors.transparent,
    appBarTheme: AppBarTheme(
      backgroundColor: c.bgCanvas,
      foregroundColor: c.textPrimary,
      elevation: 0,
      scrolledUnderElevation: 0,
      systemOverlayStyle: bmkgOverlayStyle(brightness),
      titleTextStyle: BmkgText.headingScreen(c.textPrimary),
    ),
    // Material controls also provide their own hover and focus overlays.
    iconButtonTheme: IconButtonThemeData(style: ButtonStyle(overlayColor: pressOnlyOverlay(c.brandAlpha16))),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ButtonStyle(overlayColor: pressOnlyOverlay(c.brandAlpha16), elevation: const WidgetStatePropertyAll(0)),
    ),
    checkboxTheme: CheckboxThemeData(overlayColor: pressOnlyOverlay(c.brandAlpha16)),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        visualDensity: VisualDensity.standard,
        minimumSize: const Size.fromHeight(BmkgSpace.tap),
        shape: controlShape,
        textStyle: buttonText,
        backgroundColor: c.brandCta,
        foregroundColor: c.textOnCta,
        elevation: 0,
        disabledBackgroundColor: c.brandCta.withValues(alpha: 0.4),
        disabledForegroundColor: c.textOnCta,
      ).copyWith(overlayColor: pressOnlyOverlay(c.brandCtaPressed.withValues(alpha: 0.14))),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.standard,
        minimumSize: const Size.fromHeight(BmkgSpace.tap),
        shape: controlShape,
        textStyle: buttonText,
        foregroundColor: c.brandText,
        side: BorderSide(color: c.brandPrimary),
      ).copyWith(overlayColor: pressOnlyOverlay(c.brandAlpha16)),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.standard,
        minimumSize: const Size(BmkgSpace.tap, BmkgSpace.tap),
        foregroundColor: c.brandText,
        textStyle: buttonText,
      ).copyWith(overlayColor: pressOnlyOverlay(c.brandAlpha16)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.bgSurface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      hintStyle: TextStyle(color: c.textMuted),
      helperStyle: TextStyle(color: c.textSecondary, fontSize: 12),
      border: border(c.borderSubtle),
      enabledBorder: border(c.borderSubtle),
      focusedBorder: border(c.brandPrimary, 2),
      errorBorder: border(c.expenseText),
      focusedErrorBorder: border(c.expenseText, 2),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.bgSurfaceElevated,
      modalBackgroundColor: c.bgSurfaceElevated,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: sheetTop),
      clipBehavior: Clip.antiAlias,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.bgSurfaceElevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(BmkgRadius.r24)),
    ),
    switchTheme: SwitchThemeData(
      overlayColor: pressOnlyOverlay(c.brandAlpha16),
      // Empty icon keeps the OFF thumb at 24 (Figma BmkgSwitch) instead of M3's default 16.
      thumbIcon: const WidgetStatePropertyAll(Icon(null)),
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.textOnBrand : c.borderControl),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.brandPrimary : c.bgSubtle),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.transparent : c.borderControl),
    ),
    snackBarTheme: SnackBarThemeData(backgroundColor: c.bgSurfaceElevated, contentTextStyle: BmkgText.body(c.textPrimary)),
  );
}
