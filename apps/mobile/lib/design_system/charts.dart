import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'icons.dart';
import 'theme.dart';
import 'tokens.dart';

/// Satu irisan donut. [value] bebas satuan (mis. sen); lebar irisan = value / total.
class BmkgDonutSegment {
  const BmkgDonutSegment({required this.label, required this.value, required this.color});
  final String label;
  final double value;
  final Color color;
}

/// Geometri donut: murni (tanpa Flutter), supaya sudut irisan dan hit-test bisa diuji tanpa menggambar.
abstract final class DonutGeometry {
  /// Menormalisasi bobot tampilan agar irisan bernilai sangat kecil (data jomplang) tetap memiliki
  /// sudut minimum yang terbaca, seragam tebalnya, dan mudah diketuk, sementara angka & persentase
  /// yang ditampilkan tetap 100% sesuai data asli.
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

  /// Sudut awal (rad) tiap irisan, mulai dari jam 12, searah jarum jam. Panjang = segments + 1 (elemen terakhir = 2π).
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

  /// Indeks irisan yang disentuh [point] (koordinat lokal kotak [size] x [size]), atau null bila di luar cincin.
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
    // Normalisasi ke rentang [-π/2, 3π/2) agar sebangun dengan boundaries().
    if (angle < -math.pi / 2) angle += 2 * math.pi;
    for (var i = 0; i < values.length; i++) {
      if (values[i] > 0 && angle >= b[i] && angle < b[i + 1]) return i;
    }
    return null;
  }

  /// Sudut tengah irisan [index] (rad).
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

/// Donut chart interaktif native (`CustomPainter`, 0 dependency): 212dp, cincin 26, ujung membulat, celah 6°.
/// Ketuk irisan = irisan membesar +6, lainnya meredup 40%, tooltip pill menempel di irisan, bagian tengah berubah
/// menjadi nama + nominal + pill "Lihat N transaksi →". Ketuk di luar irisan untuk reset.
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

  /// Tengah saat tidak ada yang dipilih: "Total Pengeluaran" + nominal.
  final String totalLabel;
  final String totalText;

  /// Tengah saat irisan dipilih: nominal & label irisan (opsional override saat irisan mewakili grup "Lainnya").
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
    final pad = 14.0; // ruang untuk irisan yang membesar dan tooltip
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
          // Tooltip persen menggantung di luar cincin (Figma Donut State=Selected): Stack tidak boleh memotongnya.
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
                    painter: _DonutPainter(segments: segments, selected: selected, ringWidth: ringWidth, gapDegrees: gapDegrees, track: c.bgSubtle, progress: t, empty: empty || hidden),
                  ),
                ),
              ),
              Positioned(
                // Area tengah = diameter dalam cincin (Figma Center 160 untuk donut 212, cincin 26).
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
        Text(label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: selected ? BmkgText.bodyStrong(c.textPrimary) : BmkgText.caption(c.textSecondary)),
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
                // Satu baris; pada font besar mengecil agar tetap muat di dalam cincin.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '$actionText →',
                    maxLines: 1,
                    style: BmkgText.caption(c.brandText).copyWith(fontWeight: FontWeight.w600),
                  ),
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
  _DonutPainter({required this.segments, required this.selected, required this.ringWidth, required this.gapDegrees, required this.track, required this.progress, required this.empty});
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
    // Celah seragam 3,5°–4° memakai sektor melengkung bersudut halus (r=5.5px) agar irisan kecil tetap
    // berbentuk busur lengkung yang rapi — tidak pernah menyusut menjadi titik/manik-manik bulat.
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
  bool shouldRepaint(_DonutPainter old) => old.selected != selected || old.progress != progress || old.empty != empty || old.track != track || old.segments != segments || old.ringWidth != ringWidth;
}

/// Progress ring 52dp (garis 6, ujung membulat) untuk daftar kantong dan Beranda. 100% = `income-fg`.
class BmkgProgressRing extends StatelessWidget {
  const BmkgProgressRing({super.key, required this.progress, this.size = 52, this.strokeWidth = 6, this.showLabel = true, this.semanticLabel});

  /// 0..1 (nilai di luar rentang dipotong).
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

/// Bar progres Goal: bar 10dp bergradien Iris -> Mint + thumb putih 16dp ber-ring `brand/primary` di titik progres.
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

/// Bar tren 6 periode dengan tooltip pill di atas bar aktif. [values] dalam satuan bebas (tinggi relatif ke nilai terbesar).
class BmkgBarTrend extends StatelessWidget {
  const BmkgBarTrend({super.key, required this.values, required this.labels, required this.activeIndex, required this.onSelect, required this.valueText, this.hidden = false, this.height = 212});

  final List<double> values;
  final List<String> labels;
  final int activeIndex;
  final ValueChanged<int> onSelect;

  /// Teks tooltip untuk nilai bar aktif (sudah diformat, mis. "Rp 1,2jt").
  final String valueText;
  final bool hidden;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final maxV = values.fold<double>(0, (a, b) => math.max(a, b));
    return Semantics(
      container: true,
      label: hidden ? 'Grafik tren pengeluaran, nominal disembunyikan' : 'Grafik tren pengeluaran enam periode',
      child: SizedBox(
        height: height,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < values.length; i++)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: i == activeIndex,
                  label: labels[i],
                  excludeSemantics: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onSelect(i),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (i == activeIndex)
                          // Pil tooltip lebih lebar dari satu kolom bar: satu baris, melebar ke samping tanpa mengubah tinggi kolom.
                          // Bar pertama/terakhir rata ke tepi supaya pil tidak keluar dari kartu (Figma: rata kanan pada bar terakhir).
                          SizedBox(
                            height: 28,
                            child: OverflowBox(
                              maxWidth: 160,
                              alignment: i == 0 && values.length > 1 ? Alignment.centerLeft : (i == values.length - 1 && values.length > 1 ? Alignment.centerRight : Alignment.center),
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 4),
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(color: c.tooltipBg, borderRadius: BorderRadius.circular(BmkgRadius.full)),
                                child: Text(hidden ? '•••••' : valueText, maxLines: 1, softWrap: false, style: BmkgText.caption(c.tooltipText, true)),
                              ),
                            ),
                          ),
                        Container(
                          width: 32,
                          height: math.max(6, (maxV <= 0 ? 0 : values[i] / maxV) * (height - 72)),
                          decoration: BoxDecoration(color: i == activeIndex ? c.brandPrimary : c.brandSoft, borderRadius: BorderRadius.circular(8)),
                        ),
                        const SizedBox(height: 8),
                        Text(labels[i], style: BmkgText.caption(i == activeIndex ? c.textPrimary : c.textMuted)),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Toggle ikon `Donut | Bar Tren` di kartu "Pengeluaran per kategori".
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
