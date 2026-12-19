import 'dart:math' as math;

import 'package:bmkg/design_system/buttons.dart';
import 'package:bmkg/design_system/cards.dart';
import 'package:bmkg/design_system/charts.dart';
import 'package:bmkg/design_system/controls.dart';
import 'package:bmkg/design_system/domain_cards.dart';
import 'package:bmkg/design_system/feedback.dart';
import 'package:bmkg/design_system/icons.dart';
import 'package:bmkg/design_system/inputs.dart';
import 'package:bmkg/design_system/navigation.dart';
import 'package:bmkg/design_system/sheets.dart';
import 'package:bmkg/design_system/theme.dart';
import 'package:bmkg/design_system/theme_transition.dart';
import 'package:bmkg/design_system/tokens.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:solar_iconkit/solar_iconkit.dart';

Widget host(Widget child, {Brightness brightness = Brightness.light}) => MaterialApp(
  theme: buildBmkgTheme(brightness),
  home: Scaffold(
    body: Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(child: child),
    ),
  ),
);

List<SolarIconStyle?> styles(WidgetTester t) => t.widgetList<SolarIcon>(find.byType(SolarIcon)).map((i) => i.style).toList();

List<BmkgIconRole> roles(WidgetTester t) => t.widgetList<BmkgIcon>(find.byType(BmkgIcon)).map((i) => i.role).toList();

void main() {
  setUp(() => TestWidgetsFlutterBinding.ensureInitialized());

  testWidgets('hover dan fokus tidak menggeser baris atau tombol; klik tetap bekerja', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      host(
        BmkgCard(
          child: Column(
            children: [
              BmkgListRow(key: const ValueKey('row'), title: 'Dompet & Rekening', onTap: () => taps++),
              BmkgTransactionTile(
                key: const ValueKey('txn'),
                categoryIcon: 'makan',
                title: 'Makan siang',
                subtitle: 'Tunai',
                amountText: 'Rp 15.000',
                kind: BmkgTxKind.expense,
                onTap: () => taps++,
              ),
              BmkgButton(key: const ValueKey('button'), label: 'Ubah', onPressed: () => taps++),
            ],
          ),
        ),
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    for (final key in ['row', 'txn', 'button']) {
      final item = find.byKey(ValueKey(key));
      final bounds = tester.getRect(item);
      await mouse.moveTo(bounds.center);
      await tester.pumpAndSettle();
      expect(tester.getRect(item), bounds);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(tester.getRect(item), bounds);
      await tester.tap(item);
      await tester.pumpAndSettle();
    }
    expect(taps, 3);
    expect(tester.takeException(), isNull);
    await mouse.removePointer();
  });

  testWidgets('button dan kontrol tidak menampilkan overlay saat hover atau fokus', (tester) async {
    await tester.pumpWidget(host(BmkgButton(label: 'Simpan', onPressed: () {})));
    final button = find.byType(FilledButton);
    final theme = Theme.of(tester.element(button));
    for (final overlay in [
      tester.widget<FilledButton>(button).style!.overlayColor,
      theme.filledButtonTheme.style!.overlayColor,
      theme.textButtonTheme.style!.overlayColor,
      theme.outlinedButtonTheme.style!.overlayColor,
      theme.iconButtonTheme.style!.overlayColor,
      theme.elevatedButtonTheme.style!.overlayColor,
      theme.checkboxTheme.overlayColor,
      theme.switchTheme.overlayColor,
    ]) {
      expect(overlay!.resolve({WidgetState.hovered}), Colors.transparent);
      expect(overlay.resolve({WidgetState.focused}), Colors.transparent);
    }
  });

  group('BmkgButton dan BmkgIconButton', () {
    testWidgets('primer memanggil onPressed; disabled dan loading tidak', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        host(
          Column(
            children: [
              BmkgButton(label: 'Simpan', onPressed: () => taps++),
              const BmkgButton(label: 'Mati', onPressed: null),
              BmkgButton(label: 'Memuat', onPressed: () => taps += 100, loading: true),
            ],
          ),
        ),
      );
      await tester.tap(find.text('Simpan'));
      await tester.tap(find.text('Mati'), warnIfMissed: false);
      expect(taps, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Memuat'), findsNothing); // label replaced by spinner, while button stays disabled
      await tester.tap(find.byType(CircularProgressIndicator), warnIfMissed: false);
      expect(taps, 1);
    });

    testWidgets('ukuran sm 40dp tetap punya area sentuh 48dp; md 48dp', (tester) async {
      await tester.pumpWidget(
        host(
          const Column(
            children: [
              BmkgButton(label: 'Besar', onPressed: _noop),
              BmkgButton(label: 'Kecil', onPressed: _noop, size: BmkgButtonSize.sm, expand: false),
            ],
          ),
        ),
      );
      expect(tester.getSize(find.widgetWithText(FilledButton, 'Besar')).height, 48);
      expect(tester.getSize(find.widgetWithText(FilledButton, 'Kecil')).height, greaterThanOrEqualTo(48));
    });

    testWidgets('primer memakai brand/cta dan destruktif memakai expense-text, bukan ungu', (tester) async {
      await tester.pumpWidget(
        host(
          const Column(
            children: [
              BmkgButton(label: 'Primer', onPressed: _noop),
              BmkgButton(label: 'Hapus', onPressed: _noop, variant: BmkgButtonVariant.destructive),
            ],
          ),
        ),
      );
      Color? bg(String label) => tester.widget<FilledButton>(find.widgetWithText(FilledButton, label)).style!.backgroundColor!.resolve({});
      Color? fg(String label) => tester.widget<FilledButton>(find.widgetWithText(FilledButton, label)).style!.foregroundColor!.resolve({});
      expect(bg('Primer'), BmkgColors.light.brandCta);
      expect(bg('Hapus'), BmkgColors.light.expenseBg);
      expect(fg('Hapus'), BmkgColors.light.expenseText);
    });

    testWidgets('mode gelap membalik tombol primer menjadi alabaster', (tester) async {
      await tester.pumpWidget(
        host(
          const BmkgButton(label: 'Primer', onPressed: _noop),
          brightness: Brightness.dark,
        ),
      );
      final b = tester.widget<FilledButton>(find.byType(FilledButton)).style!;
      expect(b.backgroundColor!.resolve({}), BmkgColors.dark.brandCta);
      expect(b.foregroundColor!.resolve({}), BmkgColors.dark.textOnCta);
    });

    testWidgets('BmkgIconButton 48x48, berlabel, dan titik penanda opsional', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        host(
          Row(
            children: [BmkgIconButton(icon: BmkgIcons.inbox, semanticLabel: 'Inbox', onPressed: () => taps++, showDot: true)],
          ),
        ),
      );
      expect(tester.getSize(find.byType(BmkgIconButton)), const Size(48, 48));
      expect(find.bySemanticsLabel('Inbox'), findsOneWidget);
      await tester.tap(find.byType(BmkgIconButton));
      expect(taps, 1);
      expect(roles(tester), [BmkgIconRole.chrome]);
    });
  });

  group('kontrol', () {
    testWidgets('segment control memilih segmen dan memberi warna tipe pada segmen aktif', (tester) async {
      var value = 'keluar';
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) => host(
            BmkgSegmentControl<String>(
              selected: value,
              onChanged: (v) => setState(() => value = v),
              segments: [
                BmkgSegment(value: 'keluar', label: 'Keluar', activeColor: BmkgColors.light.expenseFg, activeForeground: Colors.white),
                const BmkgSegment(value: 'masuk', label: 'Masuk'),
                const BmkgSegment(value: 'transfer', label: 'Transfer'),
              ],
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byType(BmkgSegmentControl<String>)).height, 48);
      await tester.tap(find.text('Masuk'));
      await tester.pump();
      expect(value, 'masuk');
    });

    testWidgets('pill chip: terpilih ungu brandPrimary, area sentuh 48dp aktif di tepi atas & bawah, hapus (×) pada rentang kustom', (tester) async {
      var taps = 0;
      var cleared = false;
      await tester.pumpWidget(
        host(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              BmkgPillChip(label: 'Bulan ini', selected: true, onTap: () => taps++),
              const SizedBox(width: 8),
              BmkgPillChip(label: '1–15 Des', selected: true, onTap: () {}, onClear: () => cleared = true),
            ],
          ),
        ),
      );
      final chipRect = tester.getRect(find.widgetWithText(BmkgPillChip, 'Bulan ini'));
      expect(chipRect.height, greaterThanOrEqualTo(48));
      // Taps on the top and bottom edges (outside the 16px text, still inside the 48dp hit box) must still register.
      await tester.tapAt(Offset(chipRect.center.dx, chipRect.top + 3));
      await tester.tapAt(Offset(chipRect.center.dx, chipRect.bottom - 3));
      expect(taps, 2);
      final pill = tester.widget<AnimatedContainer>(
        find.descendant(of: find.widgetWithText(BmkgPillChip, 'Bulan ini'), matching: find.byType(AnimatedContainer)),
      );
      expect((pill.decoration! as BoxDecoration).color, BmkgColors.light.brandPrimary);

      await tester.tap(find.bySemanticsLabel('Hapus 1–15 Des'));
      expect(cleared, isTrue);
    });

    testWidgets('badge dan switch', (tester) async {
      var on = false;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) => host(
            Column(
              children: [
                const BmkgBadge('Rutin', tone: BmkgBadgeTone.brand),
                BmkgSwitch(value: on, onChanged: (v) => setState(() => on = v), semanticLabel: 'Pengingat harian'),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.byType(Switch));
      await tester.pump();
      expect(on, isTrue);
      expect(find.text('Rutin'), findsOneWidget);
    });
  });

  group('input', () {
    testWidgets('BmkgPasswordField: mata menampilkan dan menyembunyikan kata sandi', (tester) async {
      final ctl = TextEditingController(text: 'rahasia123');
      await tester.pumpWidget(host(BmkgPasswordField(controller: ctl)));
      bool obscured() => tester.widget<EditableText>(find.byType(EditableText)).obscureText;
      expect(obscured(), isTrue);
      await tester.tap(find.bySemanticsLabel('Tampilkan kata sandi'));
      await tester.pump();
      expect(obscured(), isFalse);
      expect(find.bySemanticsLabel('Sembunyikan kata sandi'), findsOneWidget);
    });

    testWidgets('BmkgTextField menampilkan galat inline dari server', (tester) async {
      await tester.pumpWidget(host(BmkgTextField(label: 'Email', controller: TextEditingController(), errorText: 'Email belum diundang')));
      expect(find.text('Email belum diundang'), findsOneWidget);
    });

    testWidgets('BmkgAmountField: pemisah ribuan langsung, preset, dan hapus', (tester) async {
      final ctl = TextEditingController();
      await tester.pumpWidget(
        host(
          BmkgAmountField(
            controller: ctl,
            presets: [BmkgAmountPreset('+10rb', (cur) => '${(int.tryParse(cur) ?? 0) + 10000}'), BmkgAmountPreset('Maks', (_) => '350000')],
          ),
        ),
      );
      await tester.enterText(find.byType(EditableText), '1500000');
      await tester.pump();
      expect(ctl.text, '1.500.000');
      await tester.tap(find.text('+10rb'));
      await tester.pump();
      expect(ctl.text, '1.510.000');
      await tester.tap(find.text('Maks'));
      await tester.pump();
      expect(ctl.text, '350.000');
      await tester.tap(find.bySemanticsLabel('Hapus nominal'));
      await tester.pump();
      expect(ctl.text, '');
    });

    testWidgets('BmkgAmountField di iOS: bar Selesai muncul saat fokus dan hilang saat ditekan', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await tester.pumpWidget(host(BmkgAmountField(controller: TextEditingController())));
      expect(find.text('Selesai'), findsNothing);
      await tester.tap(find.byType(EditableText));
      await tester.pump();
      expect(find.text('Selesai'), findsOneWidget);
      await tester.tap(find.text('Selesai'));
      await tester.pump();
      expect(find.text('Selesai'), findsNothing);
    });

    testWidgets('Tanggal Target clear semantics follows editable and locked states', (tester) async {
      final semantics = tester.ensureSemantics();

      var cleared = 0;
      var opened = 0;
      for (final locked in [false, true]) {
        await tester.pumpWidget(
          host(
            BmkgPickerField(
              label: 'Tanggal Target',
              value: '31 Jan 2080',
              onTap: locked ? null : () => opened++,
              onClear: () => cleared++,
              clearLabel: 'Hapus tanggal',
            ),
          ),
        );
        if (locked) {
          expect(find.bySemanticsLabel('Hapus tanggal'), findsNothing);
          await tester.tap(find.text('31 Jan 2080'));
          expect(opened, 0);
        } else {
          final clear = find.bySemanticsLabel('Hapus tanggal');
          expect(clear, findsOneWidget);
          await tester.tap(clear);
          expect(cleared, 1);
          expect(opened, 0);
        }
      }
      semantics.dispose();
    });

    testWidgets('BmkgPickerField, BmkgSelectorCard, BmkgDatePill dapat diketuk', (tester) async {
      var taps = <String>[];
      await tester.pumpWidget(
        host(
          Column(
            children: [
              BmkgPickerField(label: 'Dompet', value: 'BCA', onTap: () => taps.add('picker')),
              SizedBox(
                width: 160,
                child: BmkgSelectorCard(label: 'Kategori', value: 'Makan & Minum', auto: true, onTap: () => taps.add('selector')),
              ),
              BmkgDatePill(label: 'Hari ini', onTap: () => taps.add('date')),
            ],
          ),
        ),
      );
      await tester.tap(find.text('BCA'));
      await tester.tap(find.text('Makan & Minum'));
      await tester.tap(find.text('Hari ini'));
      expect(taps, ['picker', 'selector', 'date']);
      expect(find.text('Kategori · Auto'), findsOneWidget);
      expect(tester.getSize(find.byType(BmkgSelectorCard)).height, 52);
      expect(tester.getSize(find.byType(BmkgDatePill)).height, 48);
    });
  });

  group('kartu dan grafik', () {
    testWidgets('BmkgSectionHeader tetap 24 tinggi, tapi area sentuh aksi >= 48x48 tanpa menggeser tata letak', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        host(
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                const SizedBox(height: 24),
                BmkgSectionHeader('Transaksi', actionLabel: 'X', onAction: () => taps++),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      );
      final header = tester.getRect(find.byType(BmkgSectionHeader));
      expect(header.height, 24);
      // Action 'X' (Ahem 14px) + 12dp padding = 38 -> widened to 48; header right edge = action right edge.
      for (final p in [
        Offset(header.right - 1, header.top - 15), // top expansion zone (16dp)
        Offset(header.right - 1, header.bottom + 7), // bottom expansion zone (8dp)
        Offset(header.right - 47, header.center.dy), // left edge of 48dp-wide action
      ]) {
        await tester.tapAt(p);
        await tester.pump();
      }
      expect(taps, 3);
      // Outside 48x48 does not capture taps.
      await tester.tapAt(Offset(header.right - 1, header.top - 17));
      await tester.tapAt(Offset(header.right - 1, header.bottom + 9));
      await tester.tapAt(Offset(header.right - 49, header.center.dy));
      expect(taps, 3);
    });

    testWidgets('BmkgActionBar menaruh tombol tanpa latar dengan jarak 12 ke bawah (keyboard menyusutkan body)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildBmkgTheme(Brightness.light),
          home: Scaffold(
            body: Column(
              children: [
                const Expanded(child: SizedBox.expand()),
                const BmkgActionBar(child: BmkgButton(label: 'Simpan', onPressed: null)),
              ],
            ),
          ),
        ),
      );
      final button = tester.getRect(find.byType(BmkgButton));
      expect(tester.view.physicalSize.height / tester.view.devicePixelRatio - button.bottom, 12);
    });

    testWidgets('BmkgHeroBalanceCard 184dp; Hide Balance tidak membocorkan nominal', (tester) async {
      var hidden = false;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) => host(
            BmkgHeroBalanceCard(
              freeLabel: 'Aman Dipakai',
              freeText: hidden ? '•••••' : 'Rp 2.450.000',
              totalText: hidden ? '•••••' : 'Rp 5.200.000',
              allocatedText: hidden ? '•••••' : 'Rp 2.750.000',
              hidden: hidden,
              onToggleHidden: () => setState(() => hidden = !hidden),
              badgeText: '47%',
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byType(BmkgHeroBalanceCard)).height, 184);
      expect(find.text('Rp 2.450.000'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Sembunyikan saldo'));
      await tester.pump();
      expect(find.textContaining('Rp '), findsNothing);
      expect(find.text('•••••'), findsNWidgets(3));
      expect(find.bySemanticsLabel('Tampilkan saldo'), findsOneWidget);
    });

    testWidgets('BmkgIconBadge.category memakai ikon duotone dan warna token kategori', (tester) async {
      await tester.pumpWidget(host(Builder(builder: (context) => BmkgIconBadge.category(context, 'makan'))));
      final icon = tester.widget<SolarIcon>(find.byType(SolarIcon));
      expect(icon.style, SolarIconStyle.boldDuotone);
      expect(icon.name, SolarIcons.cupHot);
      expect(icon.color, BmkgColors.light.category('food').fg);
    });

    test('geometri donut: irisan jumlahnya penuh lingkaran dan hit-test mengenai irisan yang benar', () {
      final b = DonutGeometry.boundaries([34, 20, 16, 12, 10, 8]);
      expect(b.length, 7);
      expect(b.first, closeTo(-1.5708, 1e-3));
      expect(b.last - b.first, closeTo(6.28318, 1e-3));
      const size = 212.0;
      const ring = 26.0;
      const values = [50.0, 50.0];
      // 3 o'clock (right) is in the first slice (0 to 180 degrees clockwise from 12 o'clock).
      expect(DonutGeometry.hit(const Offset(size - 10, size / 2), size, ring, values), 0);
      expect(DonutGeometry.hit(const Offset(10, size / 2), size, ring, values), 1);
      // Center hole and outside the ring select nothing.
      expect(DonutGeometry.hit(const Offset(size / 2, size / 2), size, ring, values), isNull);
      expect(DonutGeometry.hit(const Offset(0, 0), size, ring, values), isNull);
      expect(DonutGeometry.boundaries([0, 0]), hasLength(1));
    });

    test('geometri donut jomplang: irisan kecil tetap terbaca (min ~6%), irisan wajar tidak diubah', () {
      final balanced = DonutGeometry.displayWeights([50, 30, 20]);
      expect(balanced[0], closeTo(0.5, 1e-6));
      expect(balanced[1], closeTo(0.3, 1e-6));
      expect(balanced[2], closeTo(0.2, 1e-6));

      const skewed = [1800000.0, 650000.0, 280000.0, 120000.0, 45000.0, 25000.0, 18000.0, 12000.0];
      final w = DonutGeometry.displayWeights(skewed);
      expect(w.reduce((a, b) => a + b), closeTo(1.0, 1e-6));
      for (final share in w) {
        expect(share, greaterThanOrEqualTo(0.054));
      }
      final b = DonutGeometry.boundaries(skewed);
      expect(b.last - b.first, closeTo(6.28318, 1e-3));
      // Hit-test at the angular midpoint of the smallest slice (index 7) must hit index 7.
      final midAngle = (b[7] + b[8]) / 2;
      const size = 212.0;
      const ring = 26.0;
      final r = size / 2 - ring / 2;
      final pt = Offset(size / 2 + r * math.cos(midAngle), size / 2 + r * math.sin(midAngle));
      expect(DonutGeometry.hit(pt, size, ring, skewed), 7);
    });

    testWidgets('BmkgDonutChart menampilkan <1% pada tooltip irisan sangat kecil (<0,5%)', (tester) async {
      await tester.pumpWidget(
        host(
          BmkgDonutChart(
            segments: const [
              BmkgDonutSegment(label: 'Kos & Tagihan', value: 2988000, color: Color(0xFF5552D9)),
              BmkgDonutSegment(label: 'Biaya Admin', value: 12000, color: Color(0xFF14B8A6)),
            ],
            selectedIndex: 1,
            onSelect: (_) {},
            totalLabel: 'Total Pengeluaran',
            totalText: 'Rp 3.000.000',
            selectedText: 'Rp 12.000',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('<1%'), findsOneWidget);
      expect(find.text('0%'), findsNothing);
    });

    testWidgets('BmkgThemeTransition menerapkan pergantian tema tanpa timer menggantung', (tester) async {
      var mode = ThemeMode.light;
      late BuildContext innerCtx;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) => MaterialApp(
            themeMode: mode,
            themeAnimationDuration: Duration.zero,
            theme: buildBmkgTheme(Brightness.light),
            darkTheme: buildBmkgTheme(Brightness.dark),
            builder: (context, child) => BmkgThemeTransition(child: child ?? const SizedBox.shrink()),
            home: Scaffold(
              body: Builder(
                builder: (c) {
                  innerCtx = c;
                  return Text(mode == ThemeMode.dark ? 'Gelap' : 'Terang');
                },
              ),
            ),
          ),
        ),
      );
      expect(find.text('Terang'), findsOneWidget);
      await BmkgThemeTransition.run(innerCtx, () {
        mode = ThemeMode.dark;
        (innerCtx as Element).markNeedsBuild();
      }, origin: const Offset(100, 100));
      await tester.pumpAndSettle();
      expect(mode, ThemeMode.dark);
    });

    testWidgets('BmkgDonutChart: ketuk irisan memilih, tengah berubah, ketuk lagi/luar mereset', (tester) async {
      int? selected;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) => host(
            BmkgDonutChart(
              segments: const [
                BmkgDonutSegment(label: 'Makan & Minum', value: 60, color: Color(0xFFE5484D)),
                BmkgDonutSegment(label: 'Transportasi', value: 40, color: Color(0xFF5552D9)),
              ],
              selectedIndex: selected,
              onSelect: (i) => setState(() => selected = i),
              totalLabel: 'Total Pengeluaran',
              totalText: 'Rp 1.240.000',
              selectedText: 'Rp 744.000',
              selectedCountText: 'Lihat 8 transaksi',
              onShowTransactions: () {},
            ),
          ),
        ),
      );
      expect(find.text('Total Pengeluaran'), findsOneWidget);
      final box = tester.getRect(find.byType(BmkgDonutChart));
      // First slice spans 12 o'clock to roughly 7 o'clock: 3 o'clock point on the ring.
      await tester.tapAt(Offset(box.right - 14 - 12, box.center.dy));
      await tester.pumpAndSettle();
      expect(selected, 0);
      expect(find.text('Makan & Minum'), findsOneWidget);
      expect(find.text('Rp 744.000'), findsOneWidget);
      expect(find.text('Lihat 8 transaksi →'), findsOneWidget);
      expect(find.text('60%'), findsOneWidget);
      // Tap outside the ring = reset to total.
      await tester.tapAt(Offset(box.left + 2, box.top + 2));
      await tester.pumpAndSettle();
      expect(selected, isNull);
      expect(find.text('Total Pengeluaran'), findsOneWidget);
    });

    testWidgets('BmkgDonutChart: Hide Balance menyamarkan tengah dan menonaktifkan pemilihan', (tester) async {
      int? selected;
      await tester.pumpWidget(
        host(
          BmkgDonutChart(
            segments: const [BmkgDonutSegment(label: 'A', value: 1, color: Colors.red)],
            selectedIndex: null,
            onSelect: (i) => selected = i,
            totalLabel: 'Total Pengeluaran',
            totalText: '•••••',
            hidden: true,
          ),
        ),
      );
      expect(find.text('•••••'), findsOneWidget);
      await tester.tap(find.byType(BmkgDonutChart));
      expect(selected, isNull);
    });

    testWidgets('BmkgDonutChart kosong menampilkan teks kosong', (tester) async {
      await tester.pumpWidget(host(BmkgDonutChart(segments: const [], selectedIndex: null, onSelect: (_) {}, totalLabel: 'Total', totalText: 'Rp 0')));
      expect(find.text('Belum ada pengeluaran'), findsOneWidget);
    });

    testWidgets('ring, goal bar, dan bar tren punya label semantik', (tester) async {
      await tester.pumpWidget(
        host(
          Column(
            children: [
              const BmkgProgressRing(progress: 0.5),
              const BmkgProgressRing(progress: 1.4),
              const BmkgGoalProgressBar(progress: 0.25),
              BmkgStackedBarTrend(
                bars: [
                  for (var i = 0; i < 6; i++)
                    BmkgStackedBar(
                      label: 'ABCDEF'[i],
                      rangeLabel: 'Rentang ${'ABCDEF'[i]}',
                      totalText: 'Rp 1,2jt',
                      segments: [BmkgStackedSegment(label: 'Makan', value: i + 1.0, color: Colors.teal)],
                    ),
                ],
                activeIndex: 5,
                onSelect: (_) {},
              ),
            ],
          ),
        ),
      );
      expect(find.text('50%'), findsOneWidget);
      expect(find.text('100%'), findsOneWidget); // clamped above 100%
      expect(find.bySemanticsLabel('Progres 25 persen'), findsOneWidget);
      expect(find.text('Rentang F · Rp 1,2jt'), findsOneWidget);
    });
  });

  group('umpan balik 4-tier', () {
    testWidgets('BmkgCallout: ikon status bold dan border alpha-16, bukan garis pekat', (tester) async {
      await tester.pumpWidget(host(const BmkgCallout(tone: BmkgTone.warning, title: 'Melebihi Aman Dipakai', message: 'Goal mundur ke Okt 2027')));
      expect(styles(tester), [SolarIconStyle.bold]);
      final box = tester.widget<Container>(find.descendant(of: find.byType(BmkgCallout), matching: find.byType(Container)).first);
      final border = (box.decoration! as BoxDecoration).border! as Border;
      expect(border.top.color, BmkgColors.light.warningAlpha16);
      expect(border.top.width, 1);
    });

    testWidgets('BmkgStatusBanner: lingkaran ikon 36 bertint alpha-16, ikon bold berwarna *-text; Offline memakai wi-fi-off linear', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        host(
          Column(
            children: [
              BmkgStatusBanner(
                kind: BmkgBannerKind.deficit,
                title: 'Kantong melebihi saldo Rp 120.000',
                message: 'Tarik dana dari salah satu kantong.',
                actionLabel: 'Sesuaikan',
                onAction: () => taps++,
              ),
              const BmkgStatusBanner(kind: BmkgBannerKind.offline, title: 'Sedang offline', message: 'Menampilkan data terakhir.', actionLabel: 'Coba Lagi'),
            ],
          ),
        ),
      );
      final icons = tester.widgetList<BmkgIcon>(find.byType(BmkgIcon)).toList();
      expect(icons[0].role, BmkgIconRole.emphasis);
      expect(icons[0].color, BmkgColors.light.expenseText);
      expect(icons[1].role, BmkgIconRole.chrome);
      expect(icons[1].name, SolarIcons.wiFiOff);
      final circle = tester.widgetList<Container>(find.byType(Container)).firstWhere((c) => c.constraints?.maxWidth == 36 && c.decoration is BoxDecoration);
      expect((circle.decoration! as BoxDecoration).color, BmkgColors.light.expenseAlpha16);
      await tester.tap(find.text('Sesuaikan'));
      expect(taps, 1);
    });

    testWidgets('BmkgToast: melayang di atas, satu pada satu waktu, hilang sendiri tanpa Timer yang menggantung', (tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(
        host(
          Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox();
            },
          ),
        ),
      );
      showBmkgToast(ctx, message: 'Transaksi tersimpan');
      await tester.pump();
      expect(find.text('Transaksi tersimpan'), findsOneWidget);
      final top = tester.getTopLeft(find.text('Transaksi tersimpan')).dy;
      expect(top, lessThan(120)); // at the top of the screen, avoiding bottom nav/keyboard
      showBmkgToast(ctx, message: 'Pesan kedua', tone: BmkgTone.info);
      await tester.pump();
      expect(find.text('Transaksi tersimpan'), findsNothing);
      expect(find.text('Pesan kedua'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('Pesan kedua'), findsNothing);
    });

    testWidgets('BmkgToast saat Hide Balance aktif tidak menampilkan angka nominal', (tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(
        host(
          Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox();
            },
          ),
        ),
      );
      showBmkgToast(ctx, message: 'Transaksi Rp 28.000 tersimpan', safeMessage: 'Transaksi tersimpan', hideBalance: true);
      await tester.pump();
      expect(find.textContaining('Rp'), findsNothing);
      expect(find.text('Transaksi tersimpan'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      showBmkgToast(ctx, message: 'Saldo Rp 5.200.000', hideBalance: true); // without safeMessage: neutral text
      await tester.pump();
      expect(find.textContaining('Rp'), findsNothing);
      expect(find.text('Berhasil'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('BmkgToast: geser ke atas menutup, dan aksi memanggil callback', (tester) async {
      late BuildContext ctx;
      var undone = 0;
      await tester.pumpWidget(
        host(
          Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox();
            },
          ),
        ),
      );
      showBmkgToast(ctx, message: 'Item dihapus', actionLabel: 'Urungkan', onAction: () => undone++);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Urungkan'));
      await tester.pump();
      expect(undone, 1);
      expect(find.text('Item dihapus'), findsNothing);

      showBmkgToast(ctx, message: 'Geser aku');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.fling(find.text('Geser aku'), const Offset(0, -200), 800);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Geser aku'), findsNothing);
    });

    testWidgets('BmkgEmptyState dan BmkgSkeleton', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        host(
          Column(
            children: [
              SizedBox(
                height: 300,
                child: BmkgEmptyState(
                  icon: BmkgIcons.wallet,
                  title: 'Belum ada dompet',
                  message: 'Tambahkan dompet pertamamu.',
                  actionLabel: 'Tambah Dompet',
                  onAction: () => taps++,
                ),
              ),
              const BmkgSkeleton(height: 20, width: 100),
            ],
          ),
        ),
      );
      await tester.tap(find.text('Tambah Dompet'));
      expect(taps, 1);
      expect(styles(tester), [SolarIconStyle.boldDuotone]);
      await tester.pumpAndSettle(); // shimmer stops automatically after a few cycles
    });

    testWidgets('BmkgLoadError memakai badge tint merah expense/bg dan tombol Coba Lagi', (tester) async {
      var retried = 0;
      await tester.pumpWidget(host(BmkgLoadError(compact: true, title: 'Data belum bisa dimuat', message: 'Coba lagi sebentar.', onRetry: () => retried++)));
      final badge = tester.widget<Container>(find.descendant(of: find.byType(BmkgLoadError), matching: find.byType(Container)).first);
      expect((badge.decoration! as ShapeDecoration).color, BmkgColors.light.expenseBg);
      await tester.tap(find.widgetWithText(FilledButton, 'Coba Lagi'));
      expect(retried, 1);
    });
  });

  group('sheet, navigasi, kartu domain', () {
    testWidgets('showBmkgConfirmSheet: Hapus = true, Batal = false', (tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(
        host(
          Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox();
            },
          ),
        ),
      );
      Future<bool> ask() => showBmkgConfirmSheet(ctx, title: 'Hapus transaksi?', message: 'Tidak bisa dibatalkan.', confirmLabel: 'Hapus', destructive: true);
      var f = ask();
      await tester.pumpAndSettle();
      expect(find.text('Hapus transaksi?'), findsOneWidget);
      expect(styles(tester), contains(SolarIconStyle.boldDuotone));
      await tester.tap(find.text('Hapus'));
      await tester.pumpAndSettle();
      expect(await f, isTrue);
      f = ask();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Batal'));
      await tester.pumpAndSettle();
      expect(await f, isFalse);
    });

    testWidgets('BmkgBottomNav di Scaffold.bottomNavigationBar tidak memakan layar (body tetap punya tinggi)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: const SizedBox.expand(key: Key('body')),
            bottomNavigationBar: BmkgBottomNav(index: 0, onSelect: (_) {}, onAdd: () {}),
          ),
        ),
      );
      expect(tester.getSize(find.byType(BmkgBottomNav)).height, lessThan(100));
      expect(tester.getSize(find.byKey(const Key('body'))).height, greaterThan(450)); // 600dp test surface
    });

    testWidgets('BmkgBottomNav: tab aktif = bold, lainnya = linear, tanpa titik; FAB tap, bagian atas FAB, dan tahan', (tester) async {
      var selected = -1;
      var added = 0;
      var longPressed = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildBmkgTheme(Brightness.light),
          home: Scaffold(
            body: const SizedBox.expand(),
            bottomNavigationBar: BmkgBottomNav(index: 0, onSelect: (i) => selected = i, onAdd: () => added++, onAddLongPress: () => longPressed++),
          ),
        ),
      );
      expect(roles(tester), [BmkgIconRole.emphasis, BmkgIconRole.chrome, BmkgIconRole.chrome, BmkgIconRole.chrome, BmkgIconRole.chrome]); // 4 tab + FAB (+)
      // No small 4dp circular indicator below the label (indicator dot removed in v2.1.1).
      final dots = tester.widgetList<Container>(find.byType(Container)).where((c) => c.constraints?.maxWidth == 4 && c.constraints?.maxHeight == 4);
      expect(dots, isEmpty);
      await tester.tap(find.text('Kantong'));
      expect(selected, 2);
      await tester.tap(find.bySemanticsLabel('Catat transaksi'));
      expect(added, 1);
      // Top part of the FAB protruding above the notch remains tappable.
      final navRect = tester.getRect(find.byType(BmkgBottomNav));
      await tester.tapAt(Offset(navRect.center.dx, navRect.top - 14));
      expect(added, 2);
      await tester.longPress(find.bySemanticsLabel('Catat transaksi'));
      expect(longPressed, 1);
    });

    testWidgets('BmkgTopBar: Detail = arrow-left, Modal = close, aksi memakai gaya ghost konsisten', (tester) async {
      await tester.pumpWidget(
        host(
          const Column(
            children: [
              BmkgTopBar(
                title: 'Dompet & Rekening',
                actions: [BmkgTopBarAction(icon: BmkgIcons.questionCircle, label: 'Bantuan', onPressed: _noop)],
              ),
              BmkgTopBar(
                title: 'Catat Transaksi',
                type: BmkgTopBarType.modal,
                actions: [BmkgTopBarAction(icon: BmkgIcons.camera, label: 'Scan Nota', onPressed: _noop)],
              ),
            ],
          ),
        ),
      );
      final names = tester.widgetList<BmkgIcon>(find.byType(BmkgIcon)).map((i) => i.name).toList();
      expect(names, [SolarIcons.arrowLeft, SolarIcons.questionCircle, SolarIcons.close, SolarIcons.camera]);
      expect(roles(tester).toSet(), {BmkgIconRole.chrome});
      expect(find.bySemanticsLabel('Kembali'), findsOneWidget);
      expect(find.bySemanticsLabel('Tutup'), findsOneWidget);
      expect(tester.getSize(find.byType(BmkgTopBar).first).height, 52);
      // Intentionally changed right actions to ghost style (no surface circle); expectation matches that design.
      final actionButtons = tester
          .widgetList<BmkgIconButton>(find.byType(BmkgIconButton))
          .where((b) => b.semanticLabel == 'Bantuan' || b.semanticLabel == 'Scan Nota')
          .toList();
      expect(actionButtons, hasLength(2));
      for (final b in actionButtons) {
        expect(b.style, BmkgIconButtonStyle.ghost);
      }
    });

    testWidgets('BmkgTransactionTile: judul 1 baris dan nominal berwarna menurut jenis', (tester) async {
      await tester.pumpWidget(
        host(
          const Column(
            children: [
              BmkgTransactionTile(
                categoryIcon: 'makan',
                title: 'Nasi Padang Sederhana Pak Haji di Kantin Belakang Kampus',
                subtitle: 'Makan & Minum · GoPay',
                amountText: '-Rp 28.000',
                kind: BmkgTxKind.expense,
              ),
              BmkgTransactionTile(
                categoryIcon: 'uang-saku',
                title: 'Uang saku',
                subtitle: 'Uang Saku · BCA',
                amountText: '+Rp 2.300.000',
                kind: BmkgTxKind.income,
              ),
            ],
          ),
        ),
      );
      final title = tester.widget<Text>(find.textContaining('Nasi Padang'));
      expect(title.maxLines, 1);
      expect(title.overflow, TextOverflow.ellipsis);
      expect(tester.widget<Text>(find.text('-Rp 28.000')).style!.color, BmkgColors.light.expenseText);
      expect(tester.widget<Text>(find.text('+Rp 2.300.000')).style!.color, BmkgColors.light.incomeText);
    });

    testWidgets('BmkgInboxCard: kartu lengkap = Tolak + Edit + Setujui; belum lengkap = Tolak + Lengkapi & Setujui', (tester) async {
      await tester.pumpWidget(
        host(
          Column(
            children: [
              BmkgInboxCard(
                sourceLabel: 'BCA',
                timeText: '12.30',
                title: 'Kopi Kenangan',
                amountText: 'Rp 25.000',
                complete: true,
                onReject: () {},
                onApprove: () {},
                onEdit: () {},
              ),
              BmkgInboxCard(
                sourceLabel: 'Nota',
                timeText: '09.10',
                title: 'Transfer masuk',
                amountText: 'Rp 99.000',
                complete: false,
                duplicate: true,
                onReject: () {},
                onApprove: () {},
              ),
            ],
          ),
        ),
      );
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Setujui'), findsOneWidget);
      expect(find.text('Lengkapi & Setujui'), findsOneWidget);
      expect(find.text('Duplikat?'), findsOneWidget);
      expect(find.bySemanticsLabel('Tolak'), findsNWidgets(2));
    });

    testWidgets('BmkgGoalCard: judul lapang dan satu bar progres pada setiap kartu', (tester) async {
      await tester.pumpWidget(
        host(
          const Column(
            children: [
              BmkgGoalCard(
                name: 'Laptop Kuliah',
                progress: 0.5,
                amountText: 'Rp 1.500.000',
                targetText: 'Rp 3.000.000',
                isPriority: true,
                insightText: 'On track · Estimasi Mei 2027',
              ),
              BmkgGoalCard(
                name: 'Dana Darurat',
                progress: 0.25,
                amountText: 'Rp 750.000',
                targetText: 'Rp 3.000.000',
                compact: true,
                estimateText: '~Agu 2027',
              ),
            ],
          ),
        ),
      );
      expect(find.byType(BmkgGoalProgressBar), findsNWidgets(2));
      expect(find.byType(BmkgProgressRing), findsNothing);
      expect(find.bySemanticsLabel('Prioritas'), findsOneWidget);
      expect(find.byType(BmkgInsightStrip), findsNothing);
      expect(find.text('50%'), findsOneWidget);
    });
  });
  group('Gelombang B: quick action, kartu kantong/dompet, tren stacked, pill, badge tab', () {
    testWidgets('BmkgQuickAction memakai ikon outline chrome', (tester) async {
      await tester.pumpWidget(host(BmkgQuickAction(icon: BmkgIcons.scanner, label: 'Scan Nota', onTap: () {})));
      expect(roles(tester), [BmkgIconRole.chrome]);
      expect(find.text('Scan Nota'), findsOneWidget);
    });

    test('pocketAccountBadgeText: 0/1/2/>2 dompet dan nama panjang', () {
      expect(pocketAccountBadgeText(const []), isNull);
      expect(pocketAccountBadgeText(const ['BCA']), 'BCA');
      expect(pocketAccountBadgeText(const ['BCA', 'GoPay']), 'BCA · GoPay');
      expect(pocketAccountBadgeText(const ['BCA', 'GoPay', 'Tunai']), '3 Dompet');
      expect(pocketAccountBadgeText(const ['Bank Central Asia', 'GoPay Indonesia']), '2 Dompet');
      // A single very long name uses the same threshold.
      expect(pocketAccountBadgeText(const ['Bank Central Asia Kantor Cabang Utama']), '1 Dompet');
      expect(pocketAccountBadgeText(const ['Bank Central Asia']), 'Bank Central Asia');
    });

    testWidgets('B5 sweep: tooltip tren sangat panjang 360dp text scale 2x tanpa overflow; bar kecil >= stub kosong', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildBmkgTheme(Brightness.light),
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(size: Size(360, 800), textScaler: TextScaler.linear(2)),
              child: SizedBox(
                width: 360,
                child: BmkgStackedBarTrend(
                  bars: [
                    BmkgStackedBar(
                      label: 'Jan',
                      rangeLabel: 'Rentang yang sangat panjang sekali untuk tooltip tren ini',
                      totalText: 'Rp 1.000.000',
                      segments: const [BmkgStackedSegment(label: 'Makan', value: 1000000, color: Colors.teal)],
                    ),
                    BmkgStackedBar(
                      label: 'Feb',
                      rangeLabel: 'Feb',
                      totalText: 'Rp 1',
                      segments: const [BmkgStackedSegment(label: 'Makan', value: 1, color: Colors.teal)],
                    ),
                    const BmkgStackedBar(label: 'Mar', rangeLabel: 'Mar', totalText: 'Rp 0', segments: []),
                  ],
                  activeIndex: 0,
                  onSelect: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      final tooltip = tester.widget<Text>(find.textContaining('Rentang yang sangat panjang'));
      expect(tooltip.overflow, TextOverflow.ellipsis);
      // Very small bar (Feb) is as tall as the empty stub (Mar) = 6dp, not shorter.
      final segments = find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == Colors.teal);
      expect(segments, findsNWidgets(2));
      final tall = tester.getSize(segments.at(0)).height;
      final tiny = tester.getSize(segments.at(1)).height;
      expect(tiny, closeTo(6, 0.01));
      expect(tall, greaterThan(tiny * 10));
      final stub = find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.constraints?.maxHeight == 6 &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).borderRadius == BorderRadius.circular(3),
      );
      expect(stub, findsOneWidget);
      expect(tiny, greaterThanOrEqualTo(tester.getSize(stub).height));
    });

    testWidgets('BmkgPocketCard: label persis, tanpa titik tiga, hanya aksi ber-callback yang tampil', (tester) async {
      var used = 0;
      await tester.pumpWidget(
        host(
          BmkgPocketCard(
            name: 'Dana Makan & Kos',
            amountText: 'Rp 1.250.000',
            accountBadgeText: pocketAccountBadgeText(const ['BCA', 'GoPay']),
            onTap: () {},
            onTopUp: () {},
            onUse: () => used++,
          ),
        ),
      );
      expect(find.text('Saldo Kantong'), findsOneWidget);
      expect(find.text('Rp 1.250.000'), findsOneWidget);
      expect(find.text('BCA · GoPay'), findsOneWidget);
      expect(find.widgetWithText(BmkgButton, 'Isi'), findsOneWidget);
      expect(find.widgetWithText(BmkgBadge, 'BCA · GoPay'), findsOneWidget);
      expect(tester.widgetList<BmkgIcon>(find.byType(BmkgIcon)).any((icon) => icon.name == BmkgIcons.altArrowRight), isFalse);
      expect(find.text('Tarik'), findsNothing); // null callback = not rendered
      expect(find.bySemanticsLabel('Menu Dana Makan & Kos'), findsNothing);
      await tester.tap(find.text('Pakai'));
      expect(used, 1);
    });

    testWidgets('BmkgAccountCard: bar Bebas/Disisihkan, defisit ter-clamp, arsip dan lama tanpa bar', (tester) async {
      await tester.pumpWidget(
        host(
          const Column(
            children: [
              BmkgAccountCard(
                name: 'BCA',
                type: 'bank',
                balanceText: 'Rp 3.100.000',
                freeText: 'Rp 1.100.000',
                allocatedText: 'Rp 2.000.000',
                allocatedFraction: 0.645,
              ),
              BmkgAccountCard(
                name: 'GoPay',
                type: 'ewallet',
                balanceText: 'Rp 100.000',
                freeText: '-Rp 50.000',
                allocatedText: 'Rp 150.000',
                allocatedFraction: 1.5,
              ),
              BmkgAccountCard(name: 'Lama', type: 'cash', balanceText: 'Rp 0', archived: true, freeText: 'Rp 0', allocatedText: 'Rp 0', allocatedFraction: 0),
              BmkgAccountCard(name: 'Tunai', type: 'cash', balanceText: 'Rp 50.000'),
            ],
          ),
        ),
      );
      expect(find.text('Bebas: Rp 1.100.000 · Disisihkan: Rp 2.000.000'), findsOneWidget);
      expect(find.text('Bebas: -Rp 50.000 · Disisihkan: Rp 150.000'), findsOneWidget);
      expect(find.textContaining('Bebas:'), findsNWidgets(2)); // archived + missing params omit the bar
      expect(find.text('Diarsipkan'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Bebas Rp 1.100.000, Disisihkan Rp 2.000.000')), findsOneWidget);
    });

    testWidgets('BmkgStackedBarTrend 3/7/12 bar di 360dp tanpa overflow, tap memindah aktif, mask hidden', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      for (final count in [3, 7, 12]) {
        var active = count - 1;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildBmkgTheme(Brightness.light),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: StatefulBuilder(
                  builder: (_, setState) => BmkgStackedBarTrend(
                    bars: [
                      for (var i = 0; i < count; i++)
                        BmkgStackedBar(
                          label: 'B${i + 1}',
                          rangeLabel: 'Bulan ${i + 1}',
                          totalText: 'Rp ${i + 1}00 rb',
                          segments: [
                            BmkgStackedSegment(label: 'Makan', value: (i + 1) * 100.0, color: Colors.teal),
                            const BmkgStackedSegment(label: 'Kos', value: 50, color: Colors.orange),
                            const BmkgStackedSegment(label: 'Nol', value: 0, color: Colors.red),
                          ],
                        ),
                    ],
                    activeIndex: active,
                    onSelect: (i) => setState(() => active = i),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '$count bar');
        expect(find.text('Bulan $count · Rp ${count}00 rb'), findsOneWidget);
        await tester.tap(find.bySemanticsLabel('Bulan 1, Rp 100 rb'));
        await tester.pump();
        expect(active, 0);
        final tooltip = find.text('Bulan 1 · Rp 100 rb');
        expect(tooltip, findsOneWidget);
        final bars = find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == Colors.orange);
        expect(tester.getBottomLeft(tooltip).dy, lessThanOrEqualTo(tester.getTopLeft(bars.last).dy));
        expect(tester.getTopLeft(tooltip).dx, greaterThanOrEqualTo(32));
      }
      // All zero + hidden: stub, tooltip shows only mask, semantics omit amounts.
      await tester.pumpWidget(
        host(
          BmkgStackedBarTrend(
            bars: [for (var i = 0; i < 3; i++) BmkgStackedBar(label: 'B${i + 1}', rangeLabel: 'Bulan ${i + 1}', totalText: 'Rp 0', segments: const [])],
            activeIndex: 2,
            onSelect: (_) {},
            hidden: true,
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('•••••'), findsOneWidget);
      expect(find.textContaining('Rp'), findsNothing);
    });

    testWidgets('pill TopBar Export: loading tidak bisa diketuk, label semantik berubah; aksi ikon lama utuh', (tester) async {
      var taps = 0;
      Widget bar({required bool loading, VoidCallback? onPressed}) => host(
        BmkgTopBar(
          title: 'Laporan',
          type: BmkgTopBarType.root,
          actions: [
            BmkgTopBarAction(icon: BmkgIcons.send, label: 'Export CSV', pillLabel: 'Export', loading: loading, onPressed: onPressed),
            const BmkgTopBarAction(icon: BmkgIcons.calendar, label: 'Pilih rentang tanggal', onPressed: _noop),
          ],
        ),
      );
      await tester.pumpWidget(bar(loading: false, onPressed: () => taps++));
      expect(find.text('Export'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Export CSV'));
      expect(taps, 1);
      expect(find.bySemanticsLabel('Pilih rentang tanggal'), findsOneWidget);
      await tester.pumpWidget(bar(loading: true, onPressed: () => taps++));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Export CSV, sedang diproses'), warnIfMissed: false);
      expect(taps, 1);
    });

    testWidgets('badge segment 0/3/100 dan label semantik', (tester) async {
      await tester.pumpWidget(
        host(
          BmkgSegmentControl<String>(
            selected: 'aktif',
            onChanged: (_) {},
            segments: const [
              BmkgSegment(value: 'aktif', label: 'Aktif'),
              BmkgSegment(value: 'arsip', label: 'Arsip', badgeCount: 3),
              BmkgSegment(value: 'selesai', label: 'Selesai', badgeCount: 100),
            ],
          ),
        ),
      );
      expect(find.text('3'), findsOneWidget);
      expect(find.text('99+'), findsOneWidget);
      expect(find.bySemanticsLabel('Arsip, 3 item'), findsOneWidget);
      expect(find.bySemanticsLabel('Aktif'), findsOneWidget);
    });

    testWidgets('BmkgGoalCard compact berikon prioritas hanya bila isPriority', (tester) async {
      await tester.pumpWidget(
        host(
          const Column(
            children: [
              BmkgGoalCard(name: 'Prioritas Saya', progress: 0.5, amountText: 'Rp 1', targetText: 'Rp 2', compact: true, isPriority: true),
              BmkgGoalCard(name: 'Fallback', progress: 0.5, amountText: 'Rp 1', targetText: 'Rp 2', compact: true),
            ],
          ),
        ),
      );
      expect(find.bySemanticsLabel('Prioritas'), findsOneWidget);
    });
  });
}

void _noop() {}
