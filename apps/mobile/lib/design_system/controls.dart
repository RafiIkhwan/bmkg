import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'icons.dart';
import 'theme.dart';
import 'tokens.dart';

/// One segment for [BmkgSegmentControl]. [activeColor]/[activeForeground] tint the selected segment
/// (e.g. transaction type); when omitted the selected segment uses a white surface over the track.
class BmkgSegment<T> {
  const BmkgSegment({required this.value, required this.label, this.activeColor, this.activeForeground, this.badgeCount = 0});
  final T value;
  final String label;
  final Color? activeColor;
  final Color? activeForeground;

  /// Count badge after the label (spec B 22.4); 0 = no badge and no leftover space.
  final int badgeCount;
}

/// Single segmented control (replaces `SegmentTabs` and M3 `SegmentedButton`): 2 or 3 segments, height 48.
class BmkgSegmentControl<T> extends StatelessWidget {
  const BmkgSegmentControl({super.key, required this.segments, required this.selected, required this.onChanged})
    : assert(segments.length >= 2 && segments.length <= 3, 'Segment control berisi 2 atau 3 segmen');

  final List<BmkgSegment<T>> segments;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final selectedIndex = segments.indexWhere((s) => s.value == selected).clamp(0, segments.length - 1);
    final activeSeg = segments[selectedIndex];
    final hasCustomColor = activeSeg.activeColor != null;
    final alignX = segments.length <= 1 ? 0.0 : -1.0 + (2.0 * selectedIndex / (segments.length - 1));
    final dur = disableAnim ? Duration.zero : const Duration(milliseconds: 240);
    return Container(
      height: 48,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: c.bgSubtle, borderRadius: BorderRadius.circular(BmkgRadius.r16)),
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedAlign(
                duration: dur,
                curve: Curves.easeOutCubic,
                alignment: Alignment(alignX, 0),
                child: FractionallySizedBox(
                  widthFactor: 1 / segments.length,
                  heightFactor: 1,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: activeSeg.activeColor ?? c.bgSurface,
                      borderRadius: BorderRadius.circular(BmkgRadius.r12),
                      border: !hasCustomColor ? bmkgDarkBorder(c) : null,
                      boxShadow: !hasCustomColor ? bmkgCardShadow(c) : null,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final s in segments)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: s.value == selected,
                    label: s.badgeCount > 0 ? '${s.label}, ${s.badgeCount} item' : s.label,
                    excludeSemantics: true,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        if (s.value == selected) return;
                        HapticFeedback.selectionClick();
                        onChanged(s.value);
                      },
                      child: SizedBox.expand(
                        child: Center(
                          child: AnimatedDefaultTextStyle(
                            duration: disableAnim ? Duration.zero : const Duration(milliseconds: 200),
                            curve: Curves.easeOutCubic,
                            style: BmkgText.bodyStrong(s.value == selected ? (s.activeForeground ?? c.textPrimary) : c.textSecondary),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(child: Text(s.label, maxLines: 1, overflow: TextOverflow.ellipsis)),
                                if (s.badgeCount > 0) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    constraints: const BoxConstraints(minWidth: 20, minHeight: 18),
                                    padding: const EdgeInsets.symmetric(horizontal: 5),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: s.value == selected ? (s.activeColor != null ? c.bgSurface : c.brandPrimary) : c.brandPrimary,
                                      borderRadius: BorderRadius.circular(BmkgRadius.full),
                                    ),
                                    child: Text(
                                      s.badgeCount > 99 ? '99+' : '${s.badgeCount}',
                                      maxLines: 1,
                                      style: BmkgText.caption(
                                        s.value == selected && s.activeColor != null ? (s.activeForeground ?? c.textPrimary) : c.textOnBrand,
                                        true,
                                      ).copyWith(fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Filter/preset/period chip, 36dp visual height with full 48dp hit target.
/// Selected = `brand/primary` + `text/on-brand` (per Figma `BmkgPillChip`).
/// Optional [leadingIcon] and [onClear] (e.g. date range pill `1-15 Des x`).
class BmkgPillChip extends StatelessWidget {
  const BmkgPillChip({
    super.key,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.leadingIcon,
    this.onClear,
    this.badgeCount = 0,
  });

  final String label;
  final VoidCallback? onTap;
  final bool selected;
  final String? leadingIcon;
  final VoidCallback? onClear;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final fg = selected ? c.textOnBrand : c.textSecondary;
    final dur = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 180);
    final decoration = BoxDecoration(
      color: selected ? c.brandPrimary : c.bgSurface,
      borderRadius: BorderRadius.circular(BmkgRadius.full),
      border: Border.all(color: selected ? c.brandPrimary : c.borderSubtle),
    );
    final labelStyle = BmkgText.caption(fg, true).copyWith(fontWeight: FontWeight.w600);
    final semanticLabel = badgeCount > 0 ? '$label, $badgeCount item' : label;
    void handleTap() {
      if (onTap == null) return;
      HapticFeedback.selectionClick();
      onTap!();
    }

    if (onClear == null) {
      return Semantics(
        button: true,
        selected: selected,
        label: semanticLabel,
        excludeSemantics: true,
        onTap: onTap,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap == null ? null : handleTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: BmkgSpace.tap),
            child: Center(
              widthFactor: 1,
              child: AnimatedContainer(
                duration: dur,
                curve: Curves.easeOutCubic,
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: decoration,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (leadingIcon != null) ...[BmkgIcon(leadingIcon!, size: 16, color: fg), const SizedBox(width: 6)],
                    Text(label, style: labelStyle),
                    if (badgeCount > 0) ...[
                      const SizedBox(width: 6),
                      Container(
                        constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: selected ? c.textOnBrand.withValues(alpha: 0.22) : c.brandSoft,
                          borderRadius: BorderRadius.circular(BmkgRadius.full),
                        ),
                        child: Text(
                          badgeCount > 99 ? '99+' : '$badgeCount',
                          maxLines: 1,
                          style: BmkgText.caption(selected ? c.textOnBrand : c.brandText, true).copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    // With clear button (×): the 36dp pill background sits behind while both tap zones (label & ×)
    // span the full 48dp height so top/bottom edges are equally easy to tap.
    return SizedBox(
      height: BmkgSpace.tap,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            top: (BmkgSpace.tap - 36) / 2,
            bottom: (BmkgSpace.tap - 36) / 2,
            child: IgnorePointer(
              child: AnimatedContainer(duration: dur, curve: Curves.easeOutCubic, decoration: decoration),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                button: true,
                selected: selected,
                label: label,
                excludeSemantics: true,
                onTap: onTap,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTap == null ? null : handleTap,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 14, right: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (leadingIcon != null) ...[BmkgIcon(leadingIcon!, size: 16, color: fg), const SizedBox(width: 6)],
                        Text(label, style: labelStyle),
                      ],
                    ),
                  ),
                ),
              ),
              Semantics(
                button: true,
                label: 'Hapus $label',
                excludeSemantics: true,
                onTap: onClear,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onClear!();
                  },
                  child: Padding(
                    padding: const EdgeInsets.only(left: 4, right: 12),
                    child: Center(child: BmkgIcon(BmkgIcons.closeCircle, size: 16, color: fg)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

enum BmkgBadgeTone { brand, income, expense, warning, transfer, neutral }

/// Small semantic badge (radius 8). Optional icon uses `content` (duotone) style at 12px.
class BmkgBadge extends StatelessWidget {
  const BmkgBadge(this.label, {super.key, this.tone = BmkgBadgeTone.neutral, this.icon});

  final String label;
  final BmkgBadgeTone tone;
  final String? icon;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final (bg, fg) = switch (tone) {
      BmkgBadgeTone.brand => (c.brandSoft, c.brandText),
      BmkgBadgeTone.income => (c.incomeBg, c.incomeText),
      BmkgBadgeTone.expense => (c.expenseBg, c.expenseText),
      BmkgBadgeTone.warning => (c.warningBg, c.warningText),
      BmkgBadgeTone.transfer => (c.transferBg, c.transferText),
      BmkgBadgeTone.neutral => (c.bgSubtle, c.textSecondary),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(BmkgRadius.r8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[BmkgIcon(icon!, role: BmkgIconRole.content, size: 12, color: fg), const SizedBox(width: 4)],
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.caption(fg, true)),
          ),
        ],
      ),
    );
  }
}

/// Single switch; ON = `brand/primary` (configured in theme).
class BmkgSwitch extends StatelessWidget {
  const BmkgSwitch({super.key, required this.value, required this.onChanged, required this.semanticLabel});

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) => Semantics(
    label: semanticLabel,
    child: Switch(
      value: value,
      onChanged: onChanged == null
          ? null
          : (v) {
              HapticFeedback.selectionClick();
              onChanged!(v);
            },
    ),
  );
}
