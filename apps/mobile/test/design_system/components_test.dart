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

void main() {
  setUp(() => TestWidgetsFlutterBinding.ensureInitialized());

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
      expect(find.text('Memuat'), findsNothing); // label diganti spinner, tapi tombol tidak aktif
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
      expect(styles(tester), [SolarIconStyle.linear]);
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
      // Ketukan di tepi atas dan bawah (di luar teks 16px, masih di dalam hit box 48dp) harus tetap masuk.
      await tester.tapAt(Offset(chipRect.center.dx, chipRect.top + 3));
      await tester.tapAt(Offset(chipRect.center.dx, chipRect.bottom - 3));
      expect(taps, 2);
      final pill = tester.widget<AnimatedContainer>(find.descendant(of: find.widgetWithText(BmkgPillChip, 'Bulan ini'), matching: find.byType(AnimatedContainer)));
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
      await tester.pumpWidget(host(BmkgAmountField(controller: ctl, presets: [BmkgAmountPreset('+10rb', (cur) => '${(int.tryParse(cur) ?? 0) + 10000}'), BmkgAmountPreset('Maks', (_) => '350000')])));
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
      // Aksi 'X' (Ahem 14px) + padding 12 = 38 -> dilebarkan ke 48; tepi kanan header = tepi kanan aksi.
      for (final p in [
        Offset(header.right - 1, header.top - 15), // zona perluasan atas (16)
        Offset(header.right - 1, header.bottom + 7), // zona perluasan bawah (8)
        Offset(header.right - 47, header.center.dy), // tepi kiri aksi 48 lebar
      ]) {
        await tester.tapAt(p);
        await tester.pump();
      }
      expect(taps, 3);
      // Di luar 48x48 tidak menangkap ketukan.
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
      // Jam 3 (kanan) ada di irisan pertama (0 sampai 180 derajat searah jarum jam dari jam 12).
      expect(DonutGeometry.hit(const Offset(size - 10, size / 2), size, ring, values), 0);
      expect(DonutGeometry.hit(const Offset(10, size / 2), size, ring, values), 1);
      // Lubang tengah dan di luar cincin tidak memilih apa pun.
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
      // Hit-test pada titik tengah sudut irisan terkecil (indeks 7) harus tepat mengenai indeks 7.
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
      // Irisan pertama mencakup jam 12 sampai kira-kira jam 7: titik jam 3 di cincin.
      await tester.tapAt(Offset(box.right - 14 - 12, box.center.dy));
      await tester.pumpAndSettle();
      expect(selected, 0);
      expect(find.text('Makan & Minum'), findsOneWidget);
      expect(find.text('Rp 744.000'), findsOneWidget);
      expect(find.text('Lihat 8 transaksi →'), findsOneWidget);
      expect(find.text('60%'), findsOneWidget);
      // Ketuk di luar cincin = reset ke total.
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
              BmkgBarTrend(values: const [1, 2, 3, 4, 5, 6], labels: const ['A', 'B', 'C', 'D', 'E', 'F'], activeIndex: 5, onSelect: (_) {}, valueText: 'Rp 1,2jt'),
            ],
          ),
        ),
      );
      expect(find.text('50%'), findsOneWidget);
      expect(find.text('100%'), findsOneWidget); // di atas 100% dipotong
      expect(find.bySemanticsLabel('Progres 25 persen'), findsOneWidget);
      expect(find.text('Rp 1,2jt'), findsOneWidget);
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
      final icons = tester.widgetList<SolarIcon>(find.byType(SolarIcon)).toList();
      expect(icons[0].style, SolarIconStyle.bold);
      expect(icons[0].color, BmkgColors.light.expenseText);
      expect(icons[1].style, SolarIconStyle.linear);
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
      expect(top, lessThan(120)); // di bagian atas layar, tidak menabrak bottom nav/keyboard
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
      showBmkgToast(ctx, message: 'Saldo Rp 5.200.000', hideBalance: true); // tanpa safeMessage: teks netral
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
                child: BmkgEmptyState(icon: BmkgIcons.wallet, title: 'Belum ada dompet', message: 'Tambahkan dompet pertamamu.', actionLabel: 'Tambah Dompet', onAction: () => taps++),
              ),
              const BmkgSkeleton(height: 20, width: 100),
            ],
          ),
        ),
      );
      await tester.tap(find.text('Tambah Dompet'));
      expect(taps, 1);
      expect(styles(tester), [SolarIconStyle.boldDuotone]);
      await tester.pumpAndSettle(); // shimmer berhenti sendiri setelah beberapa putaran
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
      expect(tester.getSize(find.byKey(const Key('body'))).height, greaterThan(450)); // permukaan test 600dp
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
      expect(styles(tester), [SolarIconStyle.bold, SolarIconStyle.linear, SolarIconStyle.linear, SolarIconStyle.linear, SolarIconStyle.linear]); // 4 tab + FAB (+)
      // Tidak ada elemen bulat kecil 4dp di bawah label (titik indikator dihapus di v2.1.1).
      final dots = tester.widgetList<Container>(find.byType(Container)).where((c) => c.constraints?.maxWidth == 4 && c.constraints?.maxHeight == 4);
      expect(dots, isEmpty);
      await tester.tap(find.text('Kantong'));
      expect(selected, 2);
      await tester.tap(find.bySemanticsLabel('Catat transaksi'));
      expect(added, 1);
      // Bagian atas FAB yang menonjol di atas lengkungan tetap bisa diketuk.
      final navRect = tester.getRect(find.byType(BmkgBottomNav));
      await tester.tapAt(Offset(navRect.center.dx, navRect.top - 14));
      expect(added, 2);
      await tester.longPress(find.bySemanticsLabel('Catat transaksi'));
      expect(longPressed, 1);
    });

    testWidgets('BmkgTopBar: Detail = arrow-left, Modal = close, aksi memakai gaya lingkaran surface konsisten', (tester) async {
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
      final names = tester.widgetList<SolarIcon>(find.byType(SolarIcon)).map((i) => i.name).toList();
      expect(names, [SolarIcons.arrowLeft, SolarIcons.questionCircle, SolarIcons.close, SolarIcons.camera]);
      expect(styles(tester).toSet(), {SolarIconStyle.linear});
      expect(find.bySemanticsLabel('Kembali'), findsOneWidget);
      expect(find.bySemanticsLabel('Tutup'), findsOneWidget);
      expect(tester.getSize(find.byType(BmkgTopBar).first).height, 52);
      // Tombol aksi kanan memakai style surface (lingkaran bgSurface) konsisten dengan Inbox Beranda.
      final actionButtons = tester.widgetList<BmkgIconButton>(find.byType(BmkgIconButton)).where((b) => b.semanticLabel == 'Bantuan' || b.semanticLabel == 'Scan Nota').toList();
      expect(actionButtons, hasLength(2));
      for (final b in actionButtons) {
        expect(b.style, BmkgIconButtonStyle.surface);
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
              BmkgTransactionTile(categoryIcon: 'uang-saku', title: 'Uang saku', subtitle: 'Uang Saku · BCA', amountText: '+Rp 2.300.000', kind: BmkgTxKind.income),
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
              BmkgInboxCard(sourceLabel: 'BCA', timeText: '12.30', title: 'Kopi Kenangan', amountText: 'Rp 25.000', complete: true, onReject: () {}, onApprove: () {}, onEdit: () {}),
              BmkgInboxCard(sourceLabel: 'Nota', timeText: '09.10', title: 'Transfer masuk', amountText: 'Rp 99.000', complete: false, duplicate: true, onReject: () {}, onApprove: () {}),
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

    testWidgets('BmkgGoalCard: ring di kartu compact, bar ber-thumb + insight di kartu prioritas', (tester) async {
      await tester.pumpWidget(
        host(
          const Column(
            children: [
              BmkgGoalCard(name: 'Laptop Kuliah', progress: 0.5, amountText: 'Rp 1.500.000', targetText: 'Rp 3.000.000', isPriority: true, insightText: 'On track · Estimasi Mei 2027'),
              BmkgGoalCard(name: 'Dana Darurat', progress: 0.25, amountText: 'Rp 750.000', targetText: 'Rp 3.000.000', compact: true, estimateText: '~Agu 2027'),
            ],
          ),
        ),
      );
      expect(find.byType(BmkgGoalProgressBar), findsOneWidget);
      expect(find.byType(BmkgProgressRing), findsOneWidget);
      expect(find.text('Prioritas'), findsOneWidget);
      expect(find.byType(BmkgInsightStrip), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
    });
  });
}

void _noop() {}
