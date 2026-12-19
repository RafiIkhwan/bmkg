import 'dart:math' as math;

import 'package:bmkg/design_system/charts.dart';
import 'package:bmkg/design_system/theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// SCR-07 regression: donut and trend bar tooltips must not be clipped by ancestor Stack/Card at 360dp width.
Rect _globalRect(RenderBox box) => MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);

/// Rect [f] must stay completely inside every clipping ancestor (Stack, ClipRect/RRect, Material) and inside the screen.
void expectNotClipped(WidgetTester tester, Finder f, {required Rect within}) {
  final el = tester.element(f);
  final pill = _globalRect(el.renderObject! as RenderBox);
  expect(within.inflate(0.5).contains(pill.topLeft) && within.inflate(0.5).contains(pill.bottomRight), isTrue, reason: 'tooltip $pill keluar dari $within');
  el.visitAncestorElements((a) {
    final r = a.renderObject;
    final clips =
        (r is RenderStack && r.clipBehavior != Clip.none) ||
        r is RenderClipRect ||
        r is RenderClipRRect ||
        r is RenderPhysicalShape ||
        r is RenderPhysicalModel;
    if (clips && r is RenderBox && r.hasSize) {
      final area = _globalRect(r).inflate(0.5);
      expect(area.contains(pill.topLeft) && area.contains(pill.bottomRight), isTrue, reason: 'tooltip $pill terpotong oleh ${r.runtimeType} $area');
    }
    return true;
  });
}

Widget _host(Widget child) => MaterialApp(
  theme: buildBmkgTheme(Brightness.light),
  home: Scaffold(
    body: Padding(
      // 360dp screen: 16dp list padding + 8dp + 8dp card padding (matching SCR-07 cards).
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Align(alignment: Alignment.topCenter, child: child),
    ),
  ),
);

void main() {
  const screen = Rect.fromLTWH(0, 0, 360, 800);
  const values = [34.0, 22.0, 16.0, 14.0, 9.0, 5.0];

  testWidgets('donut: tooltip tiap irisan (kiri/kanan/atas/bawah) tidak terpotong di 360dp', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    int? selected;
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (_, setState) => BmkgDonutChart(
            segments: [for (final (i, v) in values.indexed) BmkgDonutSegment(label: 'K$i', value: v, color: Colors.primaries[i])],
            selectedIndex: selected,
            onSelect: (i) => setState(() => selected = i),
            totalLabel: 'Pengeluaran',
            totalText: 'Rp 1.000.000',
            selectedText: 'Rp 1',
            selectedCountText: 'Lihat transaksi',
          ),
        ),
      ),
    );
    final donut = find.byType(BmkgDonutChart);
    final box = tester.getSize(donut).width;
    final pad = (box - 212) / 2;
    final total = values.reduce((a, b) => a + b);
    for (var i = 0; i < values.length; i++) {
      final angle = DonutGeometry.mid(values, i);
      final r = 212 / 2 - 26 / 2;
      final tap = tester.getTopLeft(donut) + Offset(pad + 106 + r * math.cos(angle), pad + 106 + r * math.sin(angle));
      await tester.tapAt(tap);
      await tester.pumpAndSettle();
      expect(selected, i, reason: 'irisan $i harus terpilih');
      expectNotClipped(tester, find.text('${(values[i] / total * 100).round()}%'), within: screen);
    }
  });

  testWidgets('bar tren: tooltip bar pertama dan terakhir tidak keluar dari lebar grafik', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    for (final active in [0, 2, 5]) {
      await tester.pumpWidget(
        _host(
          SizedBox(
            width: 296,
            child: BmkgStackedBarTrend(
              bars: [
                for (final (i, v) in const [900, 1200, 700, 1500, 1100, 1240].indexed)
                  BmkgStackedBar(
                    label: const ['Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'][i],
                    rangeLabel: const ['Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'][i],
                    totalText: 'Rp 1,24 jt',
                    segments: [BmkgStackedSegment(label: 'Makan', value: v.toDouble(), color: Colors.teal)],
                  ),
              ],
              activeIndex: active,
              onSelect: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      final chart = _globalRect(tester.renderObject(find.byType(BmkgStackedBarTrend)) as RenderBox);
      expectNotClipped(tester, find.textContaining('Rp 1,24 jt'), within: chart);
    }
  });
}
