import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'buttons.dart';
import 'icons.dart';
import 'theme.dart';
import 'tokens.dart';

enum BmkgTopBarType {
  /// Tab screen: left-aligned title, no back button.
  root,

  /// Detail screen: back arrow (`arrow-left`) + up to 2 actions.
  detail,

  /// Modal/form screen: close (`close`) + actions.
  modal,
}

class BmkgTopBarAction {
  const BmkgTopBarAction({required this.icon, required this.label, required this.onPressed, this.showDot = false, this.pillLabel, this.loading = false});
  final String icon;

  /// Semantic label (e.g. `Export CSV`).
  final String label;
  final VoidCallback? onPressed;
  final bool showDot;

  /// When set, the action renders as a tonal pill with this visible text (spec B 22.4).
  final String? pillLabel;

  /// Pill-only: spinner instead of the icon, not tappable, label gains `, sedang diproses`.
  final bool loading;
}

/// Uniform 52dp AppBar. Linear chrome icons: `arrow-left`, `close`, `add`, `question-circle`, `camera`, `calendar`.
class BmkgTopBar extends StatelessWidget implements PreferredSizeWidget {
  const BmkgTopBar({super.key, required this.title, this.type = BmkgTopBarType.detail, this.onLeading, this.actions = const [], this.subtitle});

  final String title;
  final String? subtitle;
  final BmkgTopBarType type;
  final VoidCallback? onLeading;
  final List<BmkgTopBarAction> actions;

  @override
  Size get preferredSize => const Size.fromHeight(52);

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final leadingIcon = switch (type) {
      BmkgTopBarType.root => null,
      BmkgTopBarType.detail => BmkgIcons.arrowLeft,
      BmkgTopBarType.modal => BmkgIcons.close,
    };
    return Material(
      color: c.bgCanvas,
      animationDuration: Duration.zero,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 52,
          child: Row(
            children: [
              if (leadingIcon != null)
                Padding(
                  padding: const EdgeInsets.only(left: BmkgSpace.s4),
                  child: BmkgIconButton(
                    icon: leadingIcon,
                    semanticLabel: type == BmkgTopBarType.modal ? 'Tutup' : 'Kembali',
                    onPressed: onLeading ?? () => Navigator.maybePop(context),
                  ),
                )
              else
                const SizedBox(width: BmkgSpace.s16),
              if (leadingIcon != null) const SizedBox(width: BmkgSpace.s4),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: type == BmkgTopBarType.root ? BmkgText.headingScreen(c.textPrimary) : BmkgText.headingSection(c.textPrimary),
                  ),
                ),
              ),
              if (actions.isNotEmpty) const SizedBox(width: BmkgSpace.s8),
              for (var i = 0; i < actions.length; i++) ...[
                if (i > 0) const SizedBox(width: BmkgSpace.s4),
                if (actions[i].pillLabel != null)
                  _TopBarPill(action: actions[i])
                else
                  BmkgIconButton(
                    icon: actions[i].icon,
                    semanticLabel: actions[i].label,
                    onPressed: actions[i].onPressed,
                    showDot: actions[i].showDot,
                    style: BmkgIconButtonStyle.ghost,
                  ),
              ],
              const SizedBox(width: BmkgSpace.s16),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tonal pill action (36dp visual, 48dp hit area) for the TopBar, e.g. Laporan `Export`.
class _TopBarPill extends StatelessWidget {
  const _TopBarPill({required this.action});
  final BmkgTopBarAction action;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final enabled = action.onPressed != null && !action.loading;
    final fg = enabled || action.loading ? c.brandText : c.textDisabled;
    return Semantics(
      button: true,
      enabled: enabled,
      label: action.loading ? '${action.label}, sedang diproses' : action.label,
      excludeSemantics: true,
      onTap: enabled ? action.onPressed : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? action.onPressed : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Center(
            widthFactor: 1,
            child: Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(BmkgRadius.full), border: bmkgDarkBorder(c)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (action.loading)
                    SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: fg))
                  else
                    BmkgIcon(action.icon, size: 18, color: fg),
                  const SizedBox(width: 6),
                  Text(action.pillLabel!, maxLines: 1, style: BmkgText.caption(fg).copyWith(fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 4-tab bottom bar + centered `+` FAB. Active tab = `solar:*-bold` + `brand/primary` + `brand/text` label;
/// inactive tab = `solar:*-linear` + `text/muted`. No dot indicator. FAB: tap = record tx, long-press = quick menu.
class BmkgBottomNav extends StatelessWidget {
  const BmkgBottomNav({super.key, required this.index, required this.onSelect, required this.onAdd, this.onAddLongPress});

  /// 0 Home, 1 Reports, 2 Pockets, 3 Settings.
  final int index;
  final ValueChanged<int> onSelect;
  final VoidCallback onAdd;
  final VoidCallback? onAddLongPress;

  static const _tabs = [
    (label: 'Beranda', icon: BmkgIcons.home),
    (label: 'Laporan', icon: BmkgIcons.pieChart),
    (label: 'Kantong', icon: BmkgIcons.moneyBag),
    (label: 'Pengaturan', icon: BmkgIcons.settings),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    Widget tab(int i) {
      final active = i == index;
      final color = active ? c.brandPrimary : c.textMuted;
      return Expanded(
        child: Semantics(
          button: true,
          selected: active,
          label: _tabs[i].label,
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              onSelect(i);
            },
            child: SizedBox(
              height: 64,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  BmkgIcon(
                    _tabs[i].icon,
                    role: active ? BmkgIconRole.emphasis : BmkgIconRole.chrome,
                    originalStroke: !active,
                    size: 24,
                    color: color,
                  ),
                  const SizedBox(height: 4),
                  Text(_tabs[i].label, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.caption(active ? c.brandText : c.textMuted)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return _TopFabHitOutset(
      top: 28,
      halfWidth: 32,
      child: SizedBox(
        height: 64 + bottomInset + 8,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(child: CustomPaint(painter: _CurvedNavPainter(c))),
            Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset + 8),
              child: Row(
                children: [
                  tab(0),
                  tab(1),
                  const Expanded(child: SizedBox(height: 64)),
                  tab(2),
                  tab(3),
                ],
              ),
            ),
            Positioned(
              top: -24,
              left: 0,
              right: 0,
              child: Center(
                child: _ModernFab(onTap: onAdd, onLongPress: onAddLongPress),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Paints the BottomNav background with a concentric cradle around the 56dp FAB
/// with 6dp breathing room and smooth C1 fillet transitions, matching Figma `BmkgBottomNav`.
class _CurvedNavPainter extends CustomPainter {
  const _CurvedNavPainter(this.c);
  final BmkgColors c;

  static const _fabCenterY = 4.0; // 56dp FAB at top: -24 -> center y = 4
  static const _cradleRadius = 34.0; // FAB radius 28 + 6px breathing gap
  static const _filletRadius = 12.0;

  Path _topEdge(double width) {
    final cx = width / 2;
    const sumR = _cradleRadius + _filletRadius; // 46
    const dy = _filletRadius - _fabCenterY; // 8
    final dxF = math.sqrt(sumR * sumR - dy * dy);
    final ratio = _cradleRadius / sumR;
    final p1x = cx - dxF * ratio;
    final p1y = _fabCenterY + dy * ratio;
    final p2x = cx + dxF * ratio;
    return Path()
      ..moveTo(0, 0)
      ..lineTo(cx - dxF, 0)
      ..arcToPoint(Offset(p1x, p1y), radius: const Radius.circular(_filletRadius), clockwise: true)
      ..arcToPoint(Offset(p2x, p1y), radius: const Radius.circular(_cradleRadius), clockwise: false)
      ..arcToPoint(Offset(cx + dxF, 0), radius: const Radius.circular(_filletRadius), clockwise: true)
      ..lineTo(width, 0);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final top = _topEdge(size.width);
    final fillPath = Path.from(top)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();

    // Light: soft upward shadow following the curve.
    final lightStrength = (1.0 - c.darkFactor).clamp(0.0, 1.0);
    if (lightStrength > 0.01) {
      canvas.save();
      canvas.translate(0, -4);
      canvas.drawPath(
        fillPath,
        Paint()
          ..color = const Color(0xFF1E1842).withValues(alpha: 0.08 * lightStrength)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
      );
      canvas.restore();
    }

    canvas.drawPath(fillPath, Paint()..color = c.bgSurface);

    // Dark: 1px hairline following the top edge and cradle curve.
    final darkStrength = c.darkFactor.clamp(0.0, 1.0);
    if (darkStrength > 0.01) {
      canvas.save();
      canvas.translate(0, 0.5);
      canvas.drawPath(
        top,
        Paint()
          ..color = c.borderSubtle.withValues(alpha: c.borderSubtle.a * darkStrength)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_CurvedNavPainter old) => old.c.bgSurface != c.bgSurface || old.c.borderSubtle != c.borderSubtle || old.c.darkFactor != c.darkFactor;
}

class _ModernFab extends StatefulWidget {
  const _ModernFab({required this.onTap, this.onLongPress});
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<_ModernFab> createState() => _ModernFabState();
}

class _ModernFabState extends State<_ModernFab> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final dark = c.darkFactor.clamp(0.0, 1.0);
    final gStart = Color.lerp(const Color(0xFF6B68F0), const Color(0xFFA8AAFF), dark)!;
    final gMid = c.brandPrimary;
    final gEnd = c.brandPressed;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      label: 'Catat transaksi',
      hint: 'Tahan untuk menu cepat',
      excludeSemantics: true,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onTap();
        },
        onLongPress: widget.onLongPress == null
            ? null
            : () {
                setState(() => _pressed = false);
                HapticFeedback.mediumImpact();
                widget.onLongPress!();
              },
        child: AnimatedScale(
          scale: _pressed ? 0.93 : 1.0,
          duration: disableAnim ? Duration.zero : const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          child: Container(
            width: 56,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [gStart, gMid, gEnd], stops: const [0.0, 0.5, 1.0]),
              border: Border.all(color: Colors.white.withValues(alpha: 0.22 + 0.04 * dark)),
              boxShadow: [
                BoxShadow(
                  color: c.brandPrimary.withValues(alpha: 0.34 - 0.04 * dark),
                  offset: Offset(0, 8 - 2 * dark),
                  blurRadius: 18,
                ),
                if (dark < 0.99)
                  BoxShadow(
                    color: const Color(0xFF141624).withValues(alpha: 0.14 * (1 - dark)),
                    offset: const Offset(0, 3),
                    blurRadius: 6,
                  ),
              ],
            ),
            child: BmkgIcon(BmkgIcons.add, originalStroke: true, size: 26, color: c.textOnBrand),
          ),
        ),
      ),
    );
  }
}

/// Forwards taps on the upper part of the FAB protruding above the bar's layout bounds
/// without capturing content area to its left or right.
class _TopFabHitOutset extends SingleChildRenderObjectWidget {
  const _TopFabHitOutset({required this.top, required this.halfWidth, required super.child});
  final double top;
  final double halfWidth;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTopFabHitOutset(top, halfWidth);

  @override
  void updateRenderObject(BuildContext context, _RenderTopFabHitOutset renderObject) {
    renderObject
      ..top = top
      ..halfWidth = halfWidth;
  }
}

class _RenderTopFabHitOutset extends RenderProxyBox {
  _RenderTopFabHitOutset(this.top, this.halfWidth);
  double top;
  double halfWidth;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final inBody = size.contains(position);
    final inFabOutset = position.dy >= -top && position.dy < 0 && (position.dx - size.width / 2).abs() <= halfWidth;
    if (!inBody && !inFabOutset) return false;
    final mapped = position.dy < 0 ? Offset(position.dx, 0.01) : position;
    return super.hitTest(result, position: mapped);
  }
}
