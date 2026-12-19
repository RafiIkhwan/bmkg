import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'icons.dart';
import 'theme.dart';
import 'tokens.dart';

/// Single donut segment. [value] is unitless (e.g. cents); slice width = value / total.
class BmkgDonutSegment {
  const BmkgDonutSegment({required this.label, required this.value, required this.color});
  final String label;
  final double value;
  final Color color;
}

/// Donut geometry (pure Dart, no Flutter) so angles and hit-testing can be unit tested without painting.
abstract final class DonutGeometry {
  /// Normalizes display weights so very small slices (skewed data) keep a readable minimum angle,
  /// uniform thickness, and easy tap target; displayed values and percentages remain 100% true to raw data.
  static List<double> displayWeights(List<double> values, {double minShare = 0.055}) {
    final pos = [for (final v in values) math.max(0.0, v)];
    final total = pos.fold<double>(0, (a, b) => a + b);
    final activeCount = pos.where((v) => v > 0).length;
    if (total <= 0 || activeCount <= 1) return pos;
    final shares = [for (final v in pos) v / total];
    if (!shares.any((s) => s > 0 && s < minShare)) return shares;
    final floor = math.min(minShare, 0.56 / activeCount);
    final result = List<double>.from(shares);
    final locked = List<bool>.filled(values.length, false);
    for (var pass = 0; pass < values.length; pass++) {
      var changed = false;
      var lockedSum = 0.0;
      var freeSum = 0.0;
      for (var i = 0; i < result.length; i++) {
        if (result[i] <= 0) continue;
        if (!locked[i] && result[i] < floor) {
          result[i] = floor;
          locked[i] = true;
          changed = true;
        }
        if (locked[i]) {
          lockedSum += result[i];
        } else {
          freeSum += result[i];
        }
      }
      if (!changed) break;
      final remaining = math.max(0.0, 1.0 - lockedSum);
      if (freeSum > 0) {
        for (var i = 0; i < result.length; i++) {
          if (result[i] > 0 && !locked[i]) result[i] = result[i] / freeSum * remaining;
        }
      }
    }
    return result;
  }

  /// Start angle (rad) of each slice, clockwise from 12 o'clock. Length = segments + 1 (last element = 2π).
  static List<double> boundaries(List<double> values) {
    final weights = displayWeights(values);
    final total = weights.fold<double>(0, (a, b) => a + math.max(0, b));
    if (total <= 0) return [-math.pi / 2];
    final out = <double>[-math.pi / 2];
    for (final w in weights) {
      out.add(out.last + math.max(0, w) / total * 2 * math.pi);
    }
    return out;
  }

  /// Index of the slice hit by [point] (local coords of [size] x [size] box), or null if outside the ring.
  static int? hit(Offset point, double size, double ringWidth, List<double> values, {double slop = 8}) {
    final center = Offset(size / 2, size / 2);
    final d = point - center;
    final r = d.distance;
    final outer = size / 2 + slop;
    final inner = size / 2 - ringWidth - slop;
    if (r > outer || r < inner) return null;
    final b = boundaries(values);
    if (b.length < 2) return null;
    var angle = math.atan2(d.dy, d.dx);
    // Normalize to [-π/2, 3π/2) to match boundaries().
    if (angle < -math.pi / 2) angle += 2 * math.pi;
    for (var i = 0; i < values.length; i++) {
      if (values[i] > 0 && angle >= b[i] && angle < b[i + 1]) return i;
    }
    return null;
  }

  /// Midpoint angle of slice [index] (rad).
  static double mid(List<double> values, int index) {
    final b = boundaries(values);
    return (b[index] + b[index + 1]) / 2;
  }
}

String _tooltipPercent(double part, double total) {
  if (total <= 0 || part <= 0) return '0%';
  final p = (part / total * 100).round();
  return p == 0 ? '<1%' : '$p%';
}

/// Native interactive donut chart (`CustomPainter`, 0 dependencies): 212dp, ring 26, rounded ends, 6° gap.
/// Tap a slice to expand it +6, dim others to 40%, attach a percentage pill, and switch the center to
/// name + amount + "Lihat N transaksi →" pill. Tap outside slices to reset.
class BmkgDonutChart extends StatelessWidget {
  const BmkgDonutChart({
    super.key,
    required this.segments,
    required this.selectedIndex,
    required this.onSelect,
    required this.totalLabel,
    required this.totalText,
    this.selectedLabelOverride,
    this.selectedText,
    this.selectedPercentOverride,
    this.selectedCountText,
    this.onShowTransactions,
    this.hidden = false,
    this.size = 212,
    this.ringWidth = 26,
    this.gapDegrees = 6,
    this.emptyText = 'Belum ada pengeluaran',
  });

  final List<BmkgDonutSegment> segments;
  final int? selectedIndex;
  final ValueChanged<int?> onSelect;

  /// Center copy when nothing is selected: "Total Pengeluaran" + amount.
  final String totalLabel;
  final String totalText;

  /// Center copy when a slice is selected (optional override when the slice represents an "Other" group).
  final String? selectedLabelOverride;
  final String? selectedText;
  final String? selectedPercentOverride;
  final String? selectedCountText;
  final VoidCallback? onShowTransactions;
  final bool hidden;
  final double size;
  final double ringWidth;
  final double gapDegrees;
  final String emptyText;

  double get _total => segments.fold<double>(0, (a, s) => a + math.max(0, s.value));

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final values = [for (final s in segments) s.value];
    final selected = selectedIndex != null && selectedIndex! < segments.length ? selectedIndex : null;
    final empty = _total <= 0;
    final animate = !MediaQuery.disableAnimationsOf(context);
    final pad = 14.0; // room for expanded slice and tooltip
    final box = size + pad * 2;

    return Semantics(
      container: true,
      label: empty
          ? emptyText
          : hidden
          ? 'Diagram pengeluaran per kategori, nominal disembunyikan'
          : 'Diagram pengeluaran per kategori. $totalLabel $totalText',
      child: SizedBox(
        width: box,
        height: box,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) {
            if (empty || hidden) return;
            final hit = DonutGeometry.hit(d.localPosition - Offset(pad, pad), size, ringWidth, values);
            HapticFeedback.selectionClick();
            onSelect(hit == selected ? null : hit);
          },
          // Percent tooltip hangs outside the ring (Figma Donut State=Selected): Stack must not clip it.
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Positioned(
                left: pad,
                top: pad,
                width: size,
                height: size,
                child: TweenAnimationBuilder<double>(
                  key: ValueKey(selected),
                  tween: Tween(begin: animate ? 0 : 1, end: 1),
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  builder: (_, t, _) => CustomPaint(
                    painter: _DonutPainter(
                      segments: segments,
                      selected: selected,
                      ringWidth: ringWidth,
                      gapDegrees: gapDegrees,
                      track: c.bgSubtle,
                      progress: t,
                      empty: empty || hidden,
                    ),
                  ),
                ),
              ),
              Positioned(
                // Center area = inner ring diameter (Figma Center 160 for donut 212, ring 26).
                left: pad + ringWidth,
                top: pad + ringWidth,
                width: size - 2 * ringWidth,
                height: size - 2 * ringWidth,
                child: _Center(
                  label: selected == null ? (empty ? emptyText : totalLabel) : (selectedLabelOverride ?? segments[selected].label),
                  value: empty ? null : (hidden ? totalText : (selected == null ? totalText : selectedText ?? totalText)),
                  actionText: selected == null || hidden ? null : selectedCountText,
                  onAction: onShowTransactions,
                  selected: selected != null,
                ),
              ),
              if (selected != null && !hidden)
                _Tooltip(
                  angle: DonutGeometry.mid(values, selected),
                  radius: size / 2 + 3,
                  center: Offset(box / 2, box / 2),
                  text: selectedPercentOverride ?? _tooltipPercent(segments[selected].value, _total),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Center extends StatelessWidget {
  const _Center({required this.label, required this.value, required this.actionText, required this.onAction, required this.selected});
  final bool selected;
  final String label;
  final String? value;
  final String? actionText;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: selected ? BmkgText.bodyStrong(c.textPrimary) : BmkgText.caption(c.textSecondary),
        ),
        if (value != null)
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value!, style: BmkgText.amountDisplay(c.textPrimary).copyWith(fontSize: 18, height: 26 / 18)),
          ),
        if (actionText != null) ...[
          const SizedBox(height: 6),
          Semantics(
            button: true,
            label: actionText,
            excludeSemantics: true,
            child: GestureDetector(
              onTap: onAction,
              child: Container(
                constraints: const BoxConstraints(minHeight: 28),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(BmkgRadius.full)),
                // Single line; scales down at large font sizes to stay inside the ring.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('$actionText →', maxLines: 1, style: BmkgText.caption(c.brandText).copyWith(fontWeight: FontWeight.w600)),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _Tooltip extends StatelessWidget {
  const _Tooltip({required this.angle, required this.radius, required this.center, required this.text});
  final double angle;
  final double radius;
  final Offset center;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final p = center + Offset(math.cos(angle), math.sin(angle)) * radius;
    return Positioned(
      left: p.dx,
      top: p.dy,
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: ExcludeSemantics(
          child: IgnorePointer(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(color: c.tooltipBg, borderRadius: BorderRadius.circular(BmkgRadius.full), boxShadow: bmkgRaisedShadow(c)),
              child: Text(text, maxLines: 1, softWrap: false, style: BmkgText.caption(c.tooltipText, true)),
            ),
          ),
        ),
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter({
    required this.segments,
    required this.selected,
    required this.ringWidth,
    required this.gapDegrees,
    required this.track,
    required this.progress,
    required this.empty,
  });
  final List<BmkgDonutSegment> segments;
  final int? selected;
  final double ringWidth;
  final double gapDegrees;
  final Color track;
  final double progress;
  final bool empty;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.width - ringWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = ringWidth
      ..color = track;
    if (empty) {
      canvas.drawCircle(center, radius, trackPaint);
      return;
    }
    final values = [for (final s in segments) s.value];
    final b = DonutGeometry.boundaries(values);
    final positive = [
      for (var i = 0; i < segments.length; i++)
        if (segments[i].value > 0) i,
    ];
    final single = positive.length == 1;
    // Uniform 3.5°–4° gap using smooth rounded annular sectors (r=5.5px) so tiny slices stay
    // clean curved arcs instead of collapsing into round dots.
    final effectiveGapDeg = math.min(gapDegrees, 3.8);
    final rawGap = single ? 0.0 : effectiveGapDeg * math.pi / 180;
    final p = progress.clamp(0.0, 1.0);
    for (var i = 0; i < segments.length; i++) {
      if (segments[i].value <= 0) continue;
      final isSel = selected == i;
      final drawRadius = isSel ? radius + 3 : radius;
      final drawWidth = isSel ? ringWidth + 6 : ringWidth;
      final drawRect = isSel ? Rect.fromCircle(center: center, radius: drawRadius) : rect;
      final dim = selected != null && !isSel ? 0.4 : 1.0;
      final color = segments[i].color.withValues(alpha: segments[i].color.a * dim);
      if (single) {
        final paint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.butt
          ..strokeWidth = drawWidth
          ..color = color;
        canvas.drawArc(drawRect, b[i], 2 * math.pi * p, false, paint);
        continue;
      }
      final slice = b[i + 1] - b[i];
      final mid = (b[i] + b[i + 1]) / 2;
      final localGap = math.min(rawGap, slice * 0.28);
      final span = math.max(0.04, slice - localGap);
      final sweep = span * p;
      final from = mid - sweep / 2;
      final innerR = drawRadius - drawWidth / 2;
      final outerR = drawRadius + drawWidth / 2;
      final path = _roundedAnnularArc(center, innerR, outerR, from, sweep, cornerRadius: 5.5);
      canvas.drawPath(path, Paint()..color = color);
    }
  }

  static Path _roundedAnnularArc(Offset center, double innerR, double outerR, double startAngle, double sweepAngle, {double cornerRadius = 5.5}) {
    if (sweepAngle >= 2 * math.pi - 0.005) {
      return Path()
        ..fillType = PathFillType.evenOdd
        ..addOval(Rect.fromCircle(center: center, radius: outerR))
        ..addOval(Rect.fromCircle(center: center, radius: innerR));
    }
    final cr = math.min(cornerRadius, (outerR - innerR) / 2);
    final outerPad = math.min(cr / outerR, sweepAngle * 0.35);
    final innerPad = math.min(cr / innerR, sweepAngle * 0.35);
    final a0 = startAngle;
    final a1 = startAngle + sweepAngle;
    Offset pt(double r, double a) => Offset(center.dx + r * math.cos(a), center.dy + r * math.sin(a));

    return Path()
      ..moveTo(pt(outerR - cr, a0).dx, pt(outerR - cr, a0).dy)
      ..quadraticBezierTo(pt(outerR, a0).dx, pt(outerR, a0).dy, pt(outerR, a0 + outerPad).dx, pt(outerR, a0 + outerPad).dy)
      ..arcTo(Rect.fromCircle(center: center, radius: outerR), a0 + outerPad, sweepAngle - 2 * outerPad, false)
      ..quadraticBezierTo(pt(outerR, a1).dx, pt(outerR, a1).dy, pt(outerR - cr, a1).dx, pt(outerR - cr, a1).dy)
      ..lineTo(pt(innerR + cr, a1).dx, pt(innerR + cr, a1).dy)
      ..quadraticBezierTo(pt(innerR, a1).dx, pt(innerR, a1).dy, pt(innerR, a1 - innerPad).dx, pt(innerR, a1 - innerPad).dy)
      ..arcTo(Rect.fromCircle(center: center, radius: innerR), a1 - innerPad, -(sweepAngle - 2 * innerPad), false)
      ..quadraticBezierTo(pt(innerR, a0).dx, pt(innerR, a0).dy, pt(innerR + cr, a0).dx, pt(innerR + cr, a0).dy)
      ..close();
  }

  @override
  bool shouldRepaint(_DonutPainter old) =>
      old.selected != selected ||
      old.progress != progress ||
      old.empty != empty ||
      old.track != track ||
      old.segments != segments ||
      old.ringWidth != ringWidth;
}

/// 52dp progress ring (6px stroke, rounded caps) for pocket list and Home. 100% = `income-fg`.
class BmkgProgressRing extends StatelessWidget {
  const BmkgProgressRing({super.key, required this.progress, this.size = 52, this.strokeWidth = 6, this.showLabel = true, this.semanticLabel});

  /// 0..1 (values outside this range are clamped).
  final double progress;
  final double size;
  final double strokeWidth;
  final bool showLabel;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final p = progress.clamp(0.0, 1.0);
    final pct = (p * 100).round();
    return Semantics(
      label: semanticLabel ?? 'Progres $pct persen',
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            CustomPaint(size: Size.square(size), painter: _RingPainter(p, strokeWidth, c.bgSubtle, p >= 1 ? c.incomeFg : c.brandPrimary)),
            if (showLabel)
              ExcludeSemantics(
                child: Text(
                  '$pct%',
                  style: size >= 70
                      ? BmkgText.headingSection(c.textPrimary).copyWith(fontFeatures: bmkgTabular)
                      : BmkgText.caption(c.textPrimary, true).copyWith(fontSize: 11, fontWeight: FontWeight.w700),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.progress, this.stroke, this.track, this.arc);
  final double progress;
  final double stroke;
  final Color track;
  final Color arc;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: (size.width - stroke) / 2);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(rect.center, rect.width / 2, base..color = track);
    if (progress > 0) canvas.drawArc(rect, -math.pi / 2, math.max(0.001, progress * 2 * math.pi), false, base..color = arc);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.progress != progress || old.arc != arc || old.track != track || old.stroke != stroke;
}

/// Goal progress bar: 10dp Iris -> Mint gradient bar + 16dp white thumb with `brand/primary` ring at progress point.
class BmkgGoalProgressBar extends StatelessWidget {
  const BmkgGoalProgressBar({super.key, required this.progress, this.semanticLabel});
  final double progress;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final p = progress.clamp(0.0, 1.0);
    return Semantics(
      label: semanticLabel ?? 'Progres ${(p * 100).round()} persen',
      child: SizedBox(
        height: 16,
        child: LayoutBuilder(
          builder: (_, box) {
            final usable = box.maxWidth - 16;
            return Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 10,
                  decoration: BoxDecoration(color: c.bgSubtle, borderRadius: BorderRadius.circular(BmkgRadius.full)),
                ),
                Container(
                  height: 10,
                  width: 8 + usable * p + (p > 0 ? 0 : 0),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(BmkgRadius.full),
                    gradient: LinearGradient(colors: [c.brandPrimary, c.incomeFg]),
                  ),
                ),
                Positioned(
                  left: usable * p,
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      border: Border.all(color: c.brandPrimary, width: 3),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// One stacked segment of a trend bar. [value] is in cents (geometry only).
class BmkgStackedSegment {
  const BmkgStackedSegment({required this.label, required this.value, required this.color});
  final String label;
  final double value;
  final Color color;
}

/// One trend bucket. [totalText] is already formatted/masked by the caller.
class BmkgStackedBar {
  const BmkgStackedBar({required this.label, required this.rangeLabel, required this.totalText, required this.segments});
  final String label;
  final String rangeLabel;
  final String totalText;
  final List<BmkgStackedSegment> segments;

  double get total => segments.fold(0.0, (a, s) => a + math.max(0.0, s.value));
}

/// Adaptive stacked category trend (spec B 22.3): 3-13 bars, segment order bottom-to-top,
/// tooltip `rangeLabel · totalText` (mask only when hidden), empty buckets keep their slot.
class BmkgStackedBarTrend extends StatelessWidget {
  const BmkgStackedBarTrend({super.key, required this.bars, required this.activeIndex, required this.onSelect, this.hidden = false, this.height = 212});

  final List<BmkgStackedBar> bars;
  final int activeIndex;
  final ValueChanged<int> onSelect;
  final bool hidden;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    if (bars.isEmpty) return SizedBox(height: height);
    final active = activeIndex.clamp(0, bars.length - 1);
    final maxTotal = bars.fold<double>(0, (a, b) => math.max(a, b.total));
    // Plot height: component minus tooltip row (28) and axis label row.
    final plot = math.max(0.0, height - 28 - 8 - 20);
    return Semantics(
      container: true,
      label: 'Grafik tren pengeluaran per kategori',
      child: SizedBox(
        height: height,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final slot = constraints.maxWidth / bars.length;
            final barWidth = (slot * 0.55).clamp(10.0, 32.0);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < bars.length; i++)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: i == active,
                      label: hidden ? 'Nominal disembunyikan' : '${bars[i].rangeLabel}, ${bars[i].totalText}',
                      excludeSemantics: true,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => onSelect(i),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            SizedBox(
                              height: 28,
                              child: i != active
                                  ? null
                                  : OverflowBox(
                                      maxWidth: math.min(200.0, constraints.maxWidth),
                                      alignment: i == 0 && bars.length > 1
                                          ? Alignment.centerLeft
                                          : (i == bars.length - 1 && bars.length > 1 ? Alignment.centerRight : Alignment.center),
                                      // Sweep B5: long tooltip text ellipsizes/scales inside its bounds
                                      // instead of overflowing at large text scale.
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Container(
                                          margin: const EdgeInsets.only(bottom: 4),
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                          decoration: BoxDecoration(color: c.tooltipBg, borderRadius: BorderRadius.circular(BmkgRadius.full)),
                                          child: ConstrainedBox(
                                            constraints: BoxConstraints(maxWidth: math.min(184.0, constraints.maxWidth)),
                                            child: Text(
                                              hidden ? '•••••' : '${bars[i].rangeLabel} · ${bars[i].totalText}',
                                              maxLines: 1,
                                              softWrap: false,
                                              overflow: TextOverflow.ellipsis,
                                              style: BmkgText.caption(c.tooltipText, true),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                            ),
                            // Sweep B5: a tiny positive bar is at least as tall as the 6dp empty stub.
                            _stack(
                              c,
                              bars[i],
                              barWidth,
                              maxTotal <= 0 || bars[i].total <= 0 ? 0 : math.min(plot, math.max(6.0, bars[i].total / maxTotal * plot)),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              height: 20,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  bars[i].label,
                                  maxLines: 1,
                                  style: BmkgText.caption(i == active ? c.textPrimary : c.textMuted)
                                      .copyWith(fontWeight: i == active ? FontWeight.w600 : FontWeight.w500),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _stack(BmkgColors c, BmkgStackedBar bar, double width, double barHeight) {
    final visible = [
      for (final s in bar.segments)
        if (s.value > 0) s,
    ];
    if (visible.isEmpty || barHeight <= 0) {
      return Container(
        width: width,
        height: 6,
        decoration: BoxDecoration(color: c.bgSubtle, borderRadius: BorderRadius.circular(3)),
      );
    }
    final total = bar.total;
    // Segment heights proportional, min 2dp for visible segments, never above the bar height:
    // start from proportional, raise tiny ones, then shave the excess off the tallest.
    final heights = [for (final s in visible) math.max(2.0, s.value / total * barHeight)];
    var excess = heights.fold<double>(0, (a, b) => a + b) - barHeight;
    if (excess > 0) {
      final order = List.generate(heights.length, (i) => i)..sort((a, b) => heights[b].compareTo(heights[a]));
      for (final idx in order) {
        if (excess <= 0) break;
        final shave = math.min(excess, math.max(0.0, heights[idx] - 2));
        heights[idx] -= shave;
        excess -= shave;
      }
      // Bar shorter than 2dp per segment: scale down proportionally instead.
      if (excess > 0) {
        final sum = heights.fold<double>(0, (a, b) => a + b);
        for (var i = 0; i < heights.length; i++) {
          heights[i] = heights[i] / sum * barHeight;
        }
      }
    }
    return SizedBox(
      width: width,
      height: barHeight,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        // First segment (largest category) at the bottom.
        children: [
          for (var i = visible.length - 1; i >= 0; i--)
            Container(
              width: width,
              height: heights[i],
              decoration: BoxDecoration(
                color: visible[i].color,
                borderRadius: i == visible.length - 1 ? const BorderRadius.vertical(top: Radius.circular(6)) : BorderRadius.zero,
              ),
            ),
        ],
      ),
    );
  }
}

/// `Donut | Bar Tren` icon toggle on the "Pengeluaran per kategori" card.
class BmkgChartToggle extends StatelessWidget {
  const BmkgChartToggle({super.key, required this.showBars, required this.onChanged});
  final bool showBars;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    Widget cell(bool bars, String icon, String label) {
      final active = bars == showBars;
      return Semantics(
        button: true,
        selected: active,
        label: label,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (active) return;
            HapticFeedback.selectionClick();
            onChanged(bars);
          },
          child: SizedBox(
            width: 40,
            height: 28,
            child: Center(child: BmkgIcon(icon, size: 16, color: active ? c.textPrimary : c.textMuted)),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: c.bgSubtle, borderRadius: BorderRadius.circular(BmkgRadius.full)),
      child: Stack(
        children: [
          AnimatedPositioned(
            duration: disableAnim ? Duration.zero : const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            left: showBars ? 40 : 0,
            top: 0,
            width: 40,
            height: 28,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: c.bgSurface,
                borderRadius: BorderRadius.circular(BmkgRadius.full),
                border: bmkgDarkBorder(c),
                boxShadow: bmkgCardShadow(c),
              ),
            ),
          ),
          Row(mainAxisSize: MainAxisSize.min, children: [cell(false, BmkgIcons.pieChart, 'Tampilan donut'), cell(true, BmkgIcons.chart2, 'Tampilan bar tren')]),
        ],
      ),
    );
  }
}
