import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

/// Token warna BMKG v2.1 "Obsidian Ink & Periwinkle Iris" (sumber: variabel Figma `BMKG Color` Light dan
/// `BMKG Color (Dark)`, salinan di docs/DESIGN-BRIEF.md §7.1). Nama field = nama token (`bg/canvas` -> bgCanvas).
///
/// Aturan pakai: token `*Fg` hanya untuk ikon, bar, dan chart; teks selalu `*Text`. Tombol primer memakai
/// `brandCta` (bukan `brandPrimary`), supaya ungu tetap ±10% layar.
@immutable
class BmkgColors extends ThemeExtension<BmkgColors> {
  const BmkgColors({
    required this.bgCanvas,
    required this.bgSurface,
    required this.bgSurfaceElevated,
    required this.bgSubtle,
    required this.bgSkeleton,
    required this.bgSkeletonHighlight,
    required this.bgScrim,
    required this.bgCamera,
    required this.borderSubtle,
    required this.borderControl,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.textDisabled,
    required this.brandCta,
    required this.brandCtaPressed,
    required this.textOnCta,
    required this.brandPrimary,
    required this.brandPressed,
    required this.brandSoft,
    required this.brandText,
    required this.textOnBrand,
    required this.textOnBrandMuted,
    required this.brandHeroStart,
    required this.brandHeroEnd,
    required this.glowIris,
    required this.glowMint,
    required this.textOnHero,
    required this.textOnHeroMuted,
    required this.overlayOnBrand8,
    required this.overlayOnBrand12,
    required this.overlayOnBrand16,
    required this.overlayOnBrand22,
    required this.tooltipBg,
    required this.tooltipText,
    required this.incomeFg,
    required this.incomeText,
    required this.incomeBg,
    required this.expenseFg,
    required this.expenseText,
    required this.expenseBg,
    required this.warningFg,
    required this.warningText,
    required this.warningBg,
    required this.transferFg,
    required this.transferText,
    required this.transferBg,
    required this.expenseAlpha16,
    required this.warningAlpha16,
    required this.incomeAlpha16,
    required this.transferAlpha16,
    required this.brandAlpha16,
    required this.neutralAlpha16,
    required this.categories,
    required this.isDark,
    required this.darkFactor,
  });

  final Color bgCanvas, bgSurface, bgSurfaceElevated, bgSubtle, bgSkeleton, bgSkeletonHighlight, bgScrim, bgCamera;
  final Color borderSubtle, borderControl;
  final Color textPrimary, textSecondary, textMuted, textDisabled;
  final Color brandCta, brandCtaPressed, textOnCta;
  final Color brandPrimary, brandPressed, brandSoft, brandText, textOnBrand, textOnBrandMuted;
  final Color brandHeroStart, brandHeroEnd, glowIris, glowMint, textOnHero, textOnHeroMuted;
  final Color overlayOnBrand8, overlayOnBrand12, overlayOnBrand16, overlayOnBrand22;
  final Color tooltipBg, tooltipText;
  final Color incomeFg, incomeText, incomeBg, expenseFg, expenseText, expenseBg;
  final Color warningFg, warningText, warningBg, transferFg, transferText, transferBg;

  /// Tint 16% yang alfanya tertanam di warna: border dan lingkaran ikon `BmkgStatusBanner` / `BmkgCallout`.
  final Color expenseAlpha16, warningAlpha16, incomeAlpha16, transferAlpha16, brandAlpha16, neutralAlpha16;

  /// `category/<slug>/fg` dan `/bg` (13 slug, docs/DESIGN-BRIEF.md §7.2).
  final Map<String, ({Color fg, Color bg})> categories;
  final bool isDark;

  /// 0.0 pada tema terang, 1.0 pada tema gelap; terinterpolasi halus saat berganti tema.
  final double darkFactor;

  /// Pasangan warna kategori; slug tak dikenal jatuh ke `other` (tidak pernah null).
  ({Color fg, Color bg}) category(String slug) => categories[slug] ?? categories['other']!;

  static const light = BmkgColors(
    bgCanvas: Color(0xFFF6F7FA),
    bgSurface: Color(0xFFFFFFFF),
    bgSurfaceElevated: Color(0xFFFFFFFF),
    bgSubtle: Color(0xFFEEF0F5),
    bgSkeleton: Color(0xFFE3E6EE),
    bgSkeletonHighlight: Color(0xFFF3F5FA),
    bgScrim: Color(0x80141624),
    bgCamera: Color(0xFF12131F),
    borderSubtle: Color(0xFFE6E8F0),
    borderControl: Color(0xFF858CA0),
    textPrimary: Color(0xFF141624),
    textSecondary: Color(0xFF52586B),
    textMuted: Color(0xFF636A80),
    textDisabled: Color(0xFF9CA2B5),
    brandCta: Color(0xFF161826),
    brandCtaPressed: Color(0xFF26293D),
    textOnCta: Color(0xFFFFFFFF),
    brandPrimary: Color(0xFF5552D9),
    brandPressed: Color(0xFF4340BF),
    brandSoft: Color(0xFFEFEFFF),
    brandText: Color(0xFF4643C7),
    textOnBrand: Color(0xFFFFFFFF),
    textOnBrandMuted: Color(0xFFE6E6FF),
    brandHeroStart: Color(0xFF161729),
    brandHeroEnd: Color(0xFF2C2B5E),
    glowIris: Color(0x476D6FF2),
    glowMint: Color(0x2434D399),
    textOnHero: Color(0xFFFFFFFF),
    textOnHeroMuted: Color(0xFFD4D6F5),
    overlayOnBrand8: Color(0x14FFFFFF),
    overlayOnBrand12: Color(0x1FFFFFFF),
    overlayOnBrand16: Color(0x29FFFFFF),
    overlayOnBrand22: Color(0x38FFFFFF),
    tooltipBg: Color(0xFF161826),
    tooltipText: Color(0xFFFFFFFF),
    incomeFg: Color(0xFF10B981),
    incomeText: Color(0xFF117A4B),
    incomeBg: Color(0xFFE8F8F0),
    expenseFg: Color(0xFFE5484D),
    expenseText: Color(0xFFC23030),
    expenseBg: Color(0xFFFDEEEE),
    warningFg: Color(0xFFD97706),
    warningText: Color(0xFF9E5306),
    warningBg: Color(0xFFFFF5E4),
    transferFg: Color(0xFF0284C7),
    transferText: Color(0xFF0369A1),
    transferBg: Color(0xFFE8F5FD),
    expenseAlpha16: Color(0x29E5484D),
    warningAlpha16: Color(0x29D97706),
    incomeAlpha16: Color(0x2910B981),
    transferAlpha16: Color(0x290284C7),
    brandAlpha16: Color(0x295552D9),
    neutralAlpha16: Color(0x29636A80),
    categories: {
      'food': (fg: Color(0xFFE5484D), bg: Color(0xFFFDEEEE)),
      'transport': (fg: Color(0xFF5552D9), bg: Color(0xFFEFEFFF)),
      'housing': (fg: Color(0xFF0284C7), bg: Color(0xFFE8F5FD)),
      'shopping': (fg: Color(0xFFD97706), bg: Color(0xFFFFF5E4)),
      'entertainment': (fg: Color(0xFFDB2777), bg: Color(0xFFFDF0F6)),
      'education': (fg: Color(0xFF0D9488), bg: Color(0xFFE6F7F5)),
      'health': (fg: Color(0xFF10B981), bg: Color(0xFFE8F8F0)),
      'admin': (fg: Color(0xFF64748B), bg: Color(0xFFEEF0F5)),
      'allowance': (fg: Color(0xFF10B981), bg: Color(0xFFE8F8F0)),
      'salary': (fg: Color(0xFF0D9488), bg: Color(0xFFE6F7F5)),
      'gift': (fg: Color(0xFF8B5CF6), bg: Color(0xFFF3EEFE)),
      'cashback': (fg: Color(0xFF0284C7), bg: Color(0xFFE8F5FD)),
      'other': (fg: Color(0xFF64748B), bg: Color(0xFFEEF0F5)),
    },
    isDark: false,
    darkFactor: 0,
  );

  static const dark = BmkgColors(
    bgCanvas: Color(0xFF0C0D14),
    bgSurface: Color(0xFF151621),
    bgSurfaceElevated: Color(0xFF1E2030),
    bgSubtle: Color(0xFF202233),
    bgSkeleton: Color(0xFF232538),
    bgSkeletonHighlight: Color(0xFF2E314A),
    bgScrim: Color(0xB3000000),
    bgCamera: Color(0xFF05060B),
    borderSubtle: Color(0xFF26283B),
    borderControl: Color(0xFF636882),
    textPrimary: Color(0xFFF3F4FA),
    textSecondary: Color(0xFFA3A8BC),
    textMuted: Color(0xFF858BA3),
    textDisabled: Color(0xFF54586E),
    brandCta: Color(0xFFF3F4FA),
    brandCtaPressed: Color(0xFFDCE0F0),
    textOnCta: Color(0xFF12131F),
    brandPrimary: Color(0xFF9395FF),
    brandPressed: Color(0xFF7E80F5),
    brandSoft: Color(0xFF232345),
    brandText: Color(0xFFA7A9FF),
    textOnBrand: Color(0xFF0D0E1A),
    textOnBrandMuted: Color(0xFF262750),
    brandHeroStart: Color(0xFF1B1B36),
    brandHeroEnd: Color(0xFF101122),
    glowIris: Color(0x476D6FF2),
    glowMint: Color(0x2434D399),
    textOnHero: Color(0xFFF3F4FA),
    textOnHeroMuted: Color(0xFFB9BCE6),
    overlayOnBrand8: Color(0x14FFFFFF),
    overlayOnBrand12: Color(0x1FFFFFFF),
    overlayOnBrand16: Color(0x29FFFFFF),
    overlayOnBrand22: Color(0x38FFFFFF),
    tooltipBg: Color(0xFFF3F4FA),
    tooltipText: Color(0xFF12131F),
    incomeFg: Color(0xFF34D399),
    incomeText: Color(0xFF5CE1A8),
    incomeBg: Color(0xFF0F2B20),
    expenseFg: Color(0xFFFB7175),
    expenseText: Color(0xFFFCA5A5),
    expenseBg: Color(0xFF38181C),
    warningFg: Color(0xFFF59E0B),
    warningText: Color(0xFFFCD34D),
    warningBg: Color(0xFF33240C),
    transferFg: Color(0xFF38BDF8),
    transferText: Color(0xFF7DD3FC),
    transferBg: Color(0xFF0F2738),
    expenseAlpha16: Color(0x29FB7175),
    warningAlpha16: Color(0x29F59E0B),
    incomeAlpha16: Color(0x2934D399),
    transferAlpha16: Color(0x2938BDF8),
    brandAlpha16: Color(0x299395FF),
    neutralAlpha16: Color(0x29858BA3),
    categories: {
      'food': (fg: Color(0xFFFB7175), bg: Color(0xFF38181C)),
      'transport': (fg: Color(0xFF9395FF), bg: Color(0xFF232345)),
      'housing': (fg: Color(0xFF38BDF8), bg: Color(0xFF0F2738)),
      'shopping': (fg: Color(0xFFF59E0B), bg: Color(0xFF33240C)),
      'entertainment': (fg: Color(0xFFF472B6), bg: Color(0xFF381529)),
      'education': (fg: Color(0xFF2DD4BF), bg: Color(0xFF0E2C2A)),
      'health': (fg: Color(0xFF34D399), bg: Color(0xFF0F2B20)),
      'admin': (fg: Color(0xFF94A3B8), bg: Color(0xFF202233)),
      'allowance': (fg: Color(0xFF34D399), bg: Color(0xFF0F2B20)),
      'salary': (fg: Color(0xFF2DD4BF), bg: Color(0xFF0E2C2A)),
      'gift': (fg: Color(0xFFA78BFA), bg: Color(0xFF251C40)),
      'cashback': (fg: Color(0xFF38BDF8), bg: Color(0xFF0F2738)),
      'other': (fg: Color(0xFF94A3B8), bg: Color(0xFF202233)),
    },
    isDark: true,
    darkFactor: 1,
  );

  /// Interpolasi halus tiap warna agar pergantian Tema Terang <-> Gelap berjalan mulus tanpa patah.
  @override
  BmkgColors lerp(ThemeExtension<BmkgColors>? other, double t) {
    if (other is! BmkgColors) return this;
    if (t <= 0) return this;
    if (t >= 1) return other;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return BmkgColors(
      bgCanvas: c(bgCanvas, other.bgCanvas),
      bgSurface: c(bgSurface, other.bgSurface),
      bgSurfaceElevated: c(bgSurfaceElevated, other.bgSurfaceElevated),
      bgSubtle: c(bgSubtle, other.bgSubtle),
      bgSkeleton: c(bgSkeleton, other.bgSkeleton),
      bgSkeletonHighlight: c(bgSkeletonHighlight, other.bgSkeletonHighlight),
      bgScrim: c(bgScrim, other.bgScrim),
      bgCamera: c(bgCamera, other.bgCamera),
      borderSubtle: c(borderSubtle, other.borderSubtle),
      borderControl: c(borderControl, other.borderControl),
      textPrimary: c(textPrimary, other.textPrimary),
      textSecondary: c(textSecondary, other.textSecondary),
      textMuted: c(textMuted, other.textMuted),
      textDisabled: c(textDisabled, other.textDisabled),
      brandCta: c(brandCta, other.brandCta),
      brandCtaPressed: c(brandCtaPressed, other.brandCtaPressed),
      textOnCta: c(textOnCta, other.textOnCta),
      brandPrimary: c(brandPrimary, other.brandPrimary),
      brandPressed: c(brandPressed, other.brandPressed),
      brandSoft: c(brandSoft, other.brandSoft),
      brandText: c(brandText, other.brandText),
      textOnBrand: c(textOnBrand, other.textOnBrand),
      textOnBrandMuted: c(textOnBrandMuted, other.textOnBrandMuted),
      brandHeroStart: c(brandHeroStart, other.brandHeroStart),
      brandHeroEnd: c(brandHeroEnd, other.brandHeroEnd),
      glowIris: c(glowIris, other.glowIris),
      glowMint: c(glowMint, other.glowMint),
      textOnHero: c(textOnHero, other.textOnHero),
      textOnHeroMuted: c(textOnHeroMuted, other.textOnHeroMuted),
      overlayOnBrand8: c(overlayOnBrand8, other.overlayOnBrand8),
      overlayOnBrand12: c(overlayOnBrand12, other.overlayOnBrand12),
      overlayOnBrand16: c(overlayOnBrand16, other.overlayOnBrand16),
      overlayOnBrand22: c(overlayOnBrand22, other.overlayOnBrand22),
      tooltipBg: c(tooltipBg, other.tooltipBg),
      tooltipText: c(tooltipText, other.tooltipText),
      incomeFg: c(incomeFg, other.incomeFg),
      incomeText: c(incomeText, other.incomeText),
      incomeBg: c(incomeBg, other.incomeBg),
      expenseFg: c(expenseFg, other.expenseFg),
      expenseText: c(expenseText, other.expenseText),
      expenseBg: c(expenseBg, other.expenseBg),
      warningFg: c(warningFg, other.warningFg),
      warningText: c(warningText, other.warningText),
      warningBg: c(warningBg, other.warningBg),
      transferFg: c(transferFg, other.transferFg),
      transferText: c(transferText, other.transferText),
      transferBg: c(transferBg, other.transferBg),
      expenseAlpha16: c(expenseAlpha16, other.expenseAlpha16),
      warningAlpha16: c(warningAlpha16, other.warningAlpha16),
      incomeAlpha16: c(incomeAlpha16, other.incomeAlpha16),
      transferAlpha16: c(transferAlpha16, other.transferAlpha16),
      brandAlpha16: c(brandAlpha16, other.brandAlpha16),
      neutralAlpha16: c(neutralAlpha16, other.neutralAlpha16),
      categories: {
        for (final k in categories.keys)
          k: (fg: c(categories[k]!.fg, (other.categories[k] ?? other.categories['other']!).fg), bg: c(categories[k]!.bg, (other.categories[k] ?? other.categories['other']!).bg)),
      },
      isDark: t >= 0.5 ? other.isDark : isDark,
      darkFactor: lerpDouble(darkFactor, other.darkFactor, t)!,
    );
  }

  @override
  BmkgColors copyWith() => this;
}

/// Akses token dari widget: `context.bmkg.textPrimary`. Jatuh ke palet terang/gelap menurut kecerahan tema
/// bila `MaterialApp` dibuat tanpa tema BMKG (mis. di test), jadi tidak pernah null.
extension BmkgThemeAccess on BuildContext {
  BmkgColors get bmkg {
    final theme = Theme.of(this);
    return theme.extension<BmkgColors>() ?? (theme.brightness == Brightness.dark ? BmkgColors.dark : BmkgColors.light);
  }
}

/// Skala spasi `BMKG Dimension` (`space/*`) dan tap target.
abstract final class BmkgSpace {
  static const s4 = 4.0;
  static const s8 = 8.0;
  static const s12 = 12.0;
  static const s16 = 16.0;
  static const s20 = 20.0;
  static const s24 = 24.0;
  static const s32 = 32.0;

  /// `size/tap`: tap target minimal.
  static const tap = 48.0;
}

/// Skala radius `radius/*`.
abstract final class BmkgRadius {
  static const r8 = 8.0;
  static const r12 = 12.0;
  static const r16 = 16.0;
  static const r20 = 20.0;
  static const r24 = 24.0;
  static const full = 999.0;
}

/// Elevation/Card dan Elevation/Raised (Light). Mode gelap tidak memakai bayangan: langkah luminans permukaan + hairline.
/// Alfa bayangan ikut pudar halus mengikuti [BmkgColors.darkFactor] saat transisi tema.
List<BoxShadow> bmkgCardShadow(BmkgColors c) {
  final strength = (1.0 - c.darkFactor).clamp(0.0, 1.0);
  if (strength <= 0.01) return const [];
  return [BoxShadow(color: const Color(0x0D1E1842).withValues(alpha: 0.05 * strength), offset: const Offset(0, 12), blurRadius: 32)];
}

List<BoxShadow> bmkgRaisedShadow(BmkgColors c) {
  final strength = (1.0 - c.darkFactor).clamp(0.0, 1.0);
  if (strength <= 0.01) return const [];
  return [BoxShadow(color: const Color(0x1F1E1842).withValues(alpha: 0.12 * strength), offset: const Offset(0, 8), blurRadius: 24)];
}

/// Hairline 1px untuk permukaan di mode gelap yang pudar halus mengikuti [BmkgColors.darkFactor].
BorderSide bmkgDarkBorderSide(BmkgColors c) {
  final strength = c.darkFactor.clamp(0.0, 1.0);
  if (strength <= 0.01) return BorderSide.none;
  return BorderSide(color: c.borderSubtle.withValues(alpha: c.borderSubtle.a * strength));
}

Border? bmkgDarkBorder(BmkgColors c) {
  final side = bmkgDarkBorderSide(c);
  return side == BorderSide.none ? null : Border.fromBorderSide(side);
}

/// Angka tabular supaya nominal, persentase, dan tanggal sejajar di kolom.
const bmkgTabular = [FontFeature.tabularFigures()];
