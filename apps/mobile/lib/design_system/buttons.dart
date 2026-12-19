import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'icons.dart';
import 'theme.dart';
import 'tokens.dart';

/// Primary action button for form screens: transparent background, pinned to screen bottom. `Scaffold` shrinks the body when the keyboard
/// opens, so this bar automatically rises 12 above the keyboard; when closed it respects the bottom safe area.
class BmkgActionBar extends StatelessWidget {
  const BmkgActionBar({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(padding: EdgeInsets.fromLTRB(16, 4, 16, 12 + MediaQuery.paddingOf(context).bottom), child: child);
}

enum BmkgButtonVariant { primary, secondary, ghost, destructive, ghostDestructive }

enum BmkgButtonSize {
  /// 48dp: standard size, passes tap target requirement.
  md(BmkgSpace.tap),

  /// 40dp: compact inside cards; hit target remains 48dp.
  sm(40);

  const BmkgButtonSize(this.height);
  final double height;
}

/// BMKG button. Primary uses `brand/cta` (not purple) so the screen stays restrained.
/// `loading` locks width and disables taps; subtle haptic feedback on valid taps.
class BmkgButton extends StatelessWidget {
  const BmkgButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.variant = BmkgButtonVariant.primary,
    this.size = BmkgButtonSize.md,
    this.loading = false,
    this.loadingLabel,
    this.icon,
    this.expand = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final BmkgButtonVariant variant;
  final BmkgButtonSize size;
  final bool loading;

  /// Label while [loading] (e.g. "Memeriksa…"); spinner + label matching Figma Loading state. Null = spinner only.
  final String? loadingLabel;

  /// `chrome` (linear) icon left of the label.
  final String? icon;

  /// Fill parent width (default) or shrink-wrap content.
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final (bg, fg, pressed) = switch (variant) {
      BmkgButtonVariant.primary => (c.brandCta, c.textOnCta, c.brandCtaPressed),
      BmkgButtonVariant.secondary => (c.brandSoft, c.brandText, c.brandAlpha16),
      BmkgButtonVariant.destructive => (c.expenseBg, c.expenseText, c.expenseAlpha16),
      BmkgButtonVariant.ghost => (Colors.transparent, c.brandText, c.brandAlpha16),
      BmkgButtonVariant.ghostDestructive => (Colors.transparent, c.expenseText, c.expenseAlpha16),
    };
    final solid = bg != Colors.transparent;
    final enabled = onPressed != null && !loading;
    final style = ButtonStyle(
      visualDensity: VisualDensity.standard,
      minimumSize: WidgetStatePropertyAll(Size(expand ? double.infinity : size.height, size.height)),
      padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: size == BmkgButtonSize.md ? 20 : 16, vertical: 0)),
      elevation: const WidgetStatePropertyAll(0),
      shadowColor: const WidgetStatePropertyAll(Colors.transparent),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      animationDuration: const Duration(milliseconds: 150),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(BmkgRadius.r12))),
      side: variant == BmkgButtonVariant.destructive ? WidgetStatePropertyAll(BorderSide(color: c.expenseAlpha16)) : null,
      tapTargetSize: MaterialTapTargetSize.padded,
      textStyle: WidgetStatePropertyAll(BmkgText.bodyStrong()),
      backgroundColor: WidgetStateProperty.resolveWith((s) {
        if (loading) return bg;
        if (s.contains(WidgetState.disabled)) return solid ? c.bgSubtle : Colors.transparent;
        return s.contains(WidgetState.pressed) ? pressed : bg;
      }),
      foregroundColor: WidgetStateProperty.resolveWith((s) {
        if (loading) return fg;
        if (s.contains(WidgetState.disabled)) return solid ? c.textSecondary : c.textMuted;
        return fg;
      }),
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      splashFactory: NoSplash.splashFactory,
    );
    final spinner = SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: fg, backgroundColor: fg.withValues(alpha: 0.3)));
    final content = loading
        ? (loadingLabel == null
              ? spinner
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [spinner, const SizedBox(width: 8), Flexible(child: Text(loadingLabel!, maxLines: 1, overflow: TextOverflow.ellipsis))],
                ))
        : Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[BmkgIcon(icon!, size: 20, color: enabled || loading ? fg : c.textDisabled), const SizedBox(width: 8)],
              Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
            ],
          );
    void tap() {
      HapticFeedback.selectionClick();
      onPressed!();
    }

    return Semantics(
      container: true,
      label: loading ? '$label, sedang memproses' : null,
      child: solid
          ? FilledButton(onPressed: enabled ? tap : (loading ? () {} : null), style: style, child: content)
          : TextButton(onPressed: enabled ? tap : (loading ? () {} : null), style: style, child: content),
    );
  }
}

enum BmkgIconButtonStyle { ghost, tonal, surface, destructive, onBrand, onBrandGhost }

/// 48x48 icon button. Icon follows style role (default `chrome`, linear); [showDot] marks pending items.
class BmkgIconButton extends StatelessWidget {
  const BmkgIconButton({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.onPressed,
    this.style = BmkgIconButtonStyle.ghost,
    this.role = BmkgIconRole.chrome,
    this.iconSize = 24,
    this.showDot = false,
    this.badgeText,
  });

  final String icon;
  final String semanticLabel;
  final VoidCallback? onPressed;
  final BmkgIconButtonStyle style;
  final BmkgIconRole role;
  final double iconSize;
  final bool showDot;

  /// Small numeric pill in the top-right corner (e.g. Inbox count); replaces [showDot] when provided.
  final String? badgeText;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final (bg, fg, border, shadow) = switch (style) {
      BmkgIconButtonStyle.ghost => (Colors.transparent, c.textPrimary, null, const <BoxShadow>[]),
      BmkgIconButtonStyle.tonal => (c.brandSoft, c.brandPrimary, null, const <BoxShadow>[]),
      BmkgIconButtonStyle.surface => (c.bgSurface, c.textPrimary, bmkgDarkBorder(c), bmkgCardShadow(c)),
      BmkgIconButtonStyle.destructive => (c.expenseBg, c.expenseText, null, const <BoxShadow>[]),
      BmkgIconButtonStyle.onBrand => (c.overlayOnBrand16, c.textOnHero, null, const <BoxShadow>[]),
      // Utility icon over dark Hero (Light and Dark): transparent background, text-on-Hero color.
      BmkgIconButtonStyle.onBrandGhost => (Colors.transparent, c.textOnHeroMuted, null, const <BoxShadow>[]),
    };
    final onBrandShape = style == BmkgIconButtonStyle.onBrand || style == BmkgIconButtonStyle.onBrandGhost;
    final circular = onBrandShape || style == BmkgIconButtonStyle.surface;
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: onPressed,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onPressed!();
              },
        child: SizedBox.square(
          dimension: BmkgSpace.tap,
          child: Center(
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  // Figma: Style=Surface is a 48 circle (shadow in Light, hairline in Dark);
                  // Ghost/Tonal/Destructive variants = 48 squircle (radius 12); OnBrand = 40 circle.
                  width: onBrandShape ? 40 : BmkgSpace.tap,
                  height: onBrandShape ? 40 : BmkgSpace.tap,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: bg,
                    shape: circular ? BoxShape.circle : BoxShape.rectangle,
                    borderRadius: circular ? null : BorderRadius.circular(BmkgRadius.r12),
                    border: border,
                    boxShadow: shadow,
                  ),
                  child: BmkgIcon(icon, role: role, size: iconSize, color: onPressed == null ? c.textDisabled : fg),
                ),
                if (badgeText != null)
                  Positioned(
                    top: -2,
                    right: -4,
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 24, minHeight: 20),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: c.brandPrimary,
                        borderRadius: BorderRadius.circular(BmkgRadius.full),
                        border: Border.all(color: c.bgCanvas, width: 2),
                      ),
                      child: Text(badgeText!, maxLines: 1, style: BmkgText.caption(c.textOnBrand, true).copyWith(fontWeight: FontWeight.w600)),
                    ),
                  )
                else if (showDot)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: c.warningFg,
                        shape: BoxShape.circle,
                        border: Border.all(color: c.bgCanvas, width: 2),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
