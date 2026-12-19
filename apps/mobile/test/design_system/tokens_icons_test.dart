import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';
import 'dart:math' as math;

import 'package:bmkg/design_system/icons.dart';
import 'package:bmkg/design_system/tokens.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:solar_iconkit/solar_iconkit.dart';

double _lin(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
double _lum(Color c) => 0.2126 * _lin(c.r) + 0.7152 * _lin(c.g) + 0.0722 * _lin(c.b);

/// WCAG contrast ratio; transparent colors are alpha-blended onto [over] first.
double contrast(Color fg, Color bg, {Color? over}) {
  final base = over == null ? bg : Color.alphaBlend(bg, over);
  final top = Color.alphaBlend(fg, base);
  final a = _lum(top), b = _lum(base);
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

void main() {
  group('token warna v2.1', () {
    for (final (name, c) in [('Light', BmkgColors.light), ('Dark', BmkgColors.dark)]) {
      test('$name: teks lolos WCAG AA 4.5:1 di atas permukaan pasangannya', () {
        final pairs = <String, (Color, Color)>{
          'text/primary di canvas': (c.textPrimary, c.bgCanvas),
          'text/primary di surface': (c.textPrimary, c.bgSurface),
          'text/secondary di surface': (c.textSecondary, c.bgSurface),
          'text/muted di surface': (c.textMuted, c.bgSurface),
          'text/muted di canvas': (c.textMuted, c.bgCanvas),
          'on-cta di brand/cta': (c.textOnCta, c.brandCta),
          'on-brand di brand/primary': (c.textOnBrand, c.brandPrimary),
          'brand/text di surface': (c.brandText, c.bgSurface),
          'brand/text di brand/soft': (c.brandText, c.brandSoft),
          'income-text di income-bg': (c.incomeText, c.incomeBg),
          'expense-text di expense-bg': (c.expenseText, c.expenseBg),
          'warning-text di warning-bg': (c.warningText, c.warningBg),
          'transfer-text di transfer-bg': (c.transferText, c.transferBg),
          'on-hero di hero start': (c.textOnHero, c.brandHeroStart),
          'on-hero di hero end': (c.textOnHero, c.brandHeroEnd),
          'on-hero-muted di hero start': (c.textOnHeroMuted, c.brandHeroStart),
          'tooltip/text di tooltip/bg': (c.tooltipText, c.tooltipBg),
        };
        for (final e in pairs.entries) {
          expect(contrast(e.value.$1, e.value.$2), greaterThanOrEqualTo(4.5), reason: '$name ${e.key}');
        }
      });

      test('$name: batas kontrol >= 3:1 (WCAG 1.4.11)', () {
        expect(contrast(c.borderControl, c.bgSurface), greaterThanOrEqualTo(3.0));
        expect(contrast(c.borderControl, c.bgCanvas), greaterThanOrEqualTo(3.0));
      });

      test('$name: ikon status di lingkaran tint 16% tetap >= 4:1 (perbaikan kontras BmkgStatusBanner)', () {
        // Circle = alpha-16 over card background; icon = *-text token. Previously 100% solid (1.43:1 to 1.78:1).
        final cases = <String, (Color, Color, Color)>{
          'expense': (c.expenseText, c.expenseAlpha16, c.expenseBg),
          'warning': (c.warningText, c.warningAlpha16, c.warningBg),
          'brand': (c.brandText, c.brandAlpha16, c.brandSoft),
          'income': (c.incomeText, c.incomeAlpha16, c.incomeBg),
          'transfer': (c.transferText, c.transferAlpha16, c.transferBg),
        };
        for (final e in cases.entries) {
          final (icon, tint, card) = e.value;
          expect(contrast(icon, tint, over: card), greaterThanOrEqualTo(4.0), reason: '$name ${e.key}');
        }
      });

      test('$name: alpha-16 benar-benar 16% (0x29) dan 13 kategori lengkap', () {
        for (final a in [c.expenseAlpha16, c.warningAlpha16, c.incomeAlpha16, c.transferAlpha16, c.brandAlpha16, c.neutralAlpha16]) {
          expect((a.a * 255).round(), 0x29);
        }
        expect(c.categories.keys.toSet(), {
          'food',
          'transport',
          'housing',
          'shopping',
          'entertainment',
          'education',
          'health',
          'admin',
          'allowance',
          'salary',
          'gift',
          'cashback',
          'other',
        });
        expect(c.category('tidak-dikenal'), c.category('other'));
      });
    }

    test('nilai kunci sama dengan variabel Figma', () {
      expect(BmkgColors.light.brandCta, const Color(0xFF161826));
      expect(BmkgColors.light.brandPrimary, const Color(0xFF5552D9));
      expect(BmkgColors.dark.brandCta, const Color(0xFFF3F4FA));
      expect(BmkgColors.dark.brandPrimary, const Color(0xFF9395FF));
      expect(BmkgColors.light.expenseAlpha16, const Color(0x29E5484D));
      expect(BmkgColors.dark.expenseAlpha16, const Color(0x29FB7175));
      expect(BmkgColors.light.neutralAlpha16, const Color(0x29636A80));
      expect(BmkgColors.dark.brandAlpha16, const Color(0x299395FF));
    });
  });

  group('registry ikon: satu keluarga Solar, tiga peran', () {
    test('peran memetakan ke gaya yang benar', () {
      expect(BmkgIconRole.content.style, SolarIconStyle.boldDuotone);
      expect(BmkgIconRole.chrome.style, SolarIconStyle.linear);
      expect(BmkgIconRole.emphasis.style, SolarIconStyle.bold);
    });

    test('13 kategori sistem + kategori kustom lama jatuh ke Lainnya', () {
      expect(BmkgIcons.categoryKeys.length, 13);
      expect(BmkgIcons.category('makan'), (icon: SolarIcons.cupHot, slug: 'food'));
      expect(BmkgIcons.category('cashback').slug, 'cashback');
      expect(BmkgIcons.category('apa-saja').slug, 'other');
      expect(BmkgIcons.category(null).slug, 'other');
      expect(BmkgIcons.accountType('bank'), BmkgIcons.bank);
      expect(BmkgIcons.accountType('ewallet'), BmkgIcons.smartphone);
      expect(BmkgIcons.accountType('cash'), BmkgIcons.cash);
    });

    testWidgets('BmkgIcon meneruskan gaya dari peran', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Row(
            children: [
              BmkgIcon(BmkgIcons.home, role: BmkgIconRole.content),
              BmkgIcon(BmkgIcons.home),
              BmkgIcon(BmkgIcons.home, role: BmkgIconRole.emphasis),
            ],
          ),
        ),
      );
      // content/emphasis still render through SolarIcon; chrome uses the cached 1.85 loader.
      expect(tester.widgetList<SolarIcon>(find.byType(SolarIcon)).map((i) => i.style).toList(), [SolarIconStyle.boldDuotone, SolarIconStyle.bold]);
      expect(tester.widgetList<BmkgIcon>(find.byType(BmkgIcon)).map((i) => i.role).toList(), [
        BmkgIconRole.content,
        BmkgIconRole.chrome,
        BmkgIconRole.emphasis,
      ]);
    });

    test('setiap nama di registry punya aset SVG untuk ketiga gaya yang dipakai', () async {
      // Reads assets from the package in pub cache to ensure no icon name has a typo.
      TestWidgetsFlutterBinding.ensureInitialized();
      final names = <String>{
        BmkgIcons.home,
        BmkgIcons.pieChart,
        BmkgIcons.moneyBag,
        BmkgIcons.settings,
        BmkgIcons.add,
        BmkgIcons.close,
        BmkgIcons.closeCircle,
        BmkgIcons.arrowLeft, //
        BmkgIcons.altArrowRight,
        BmkgIcons.altArrowDown,
        BmkgIcons.questionCircle,
        BmkgIcons.camera,
        BmkgIcons.calendar,
        BmkgIcons.inbox,
        BmkgIcons.eye,
        BmkgIcons.eyeClosed,
        BmkgIcons.backspace,
        BmkgIcons.magnifier,
        BmkgIcons.filter,
        BmkgIcons.chart2,
        BmkgIcons.pen,
        BmkgIcons.trash,
        BmkgIcons.copy,
        BmkgIcons.refresh,
        BmkgIcons.archive,
        BmkgIcons.logout,
        BmkgIcons.menuDots,
        BmkgIcons.gallery,
        BmkgIcons.bolt,
        BmkgIcons.wifiOff,
        BmkgIcons.arrowRightUp,
        BmkgIcons.arrowLeftDown,
        BmkgIcons.dangerTriangle,
        BmkgIcons.checkCircle,
        BmkgIcons.infoCircle,
        BmkgIcons.addCircle,
        BmkgIcons.scanner,
        BmkgIcons.transfer,
        BmkgIcons.wallet,
        BmkgIcons.bank,
        BmkgIcons.cash,
        BmkgIcons.smartphone,
        BmkgIcons.bell,
        BmkgIcons.bellRing,
        BmkgIcons.lock,
        BmkgIcons.lockKeyhole,
        BmkgIcons.key,
        BmkgIcons.letter,
        BmkgIcons.letterOpened,
        BmkgIcons.send,
        BmkgIcons.fileDownload,
        BmkgIcons.target,
        BmkgIcons.userPlus,
        BmkgIcons.users,
        BmkgIcons.user,
        BmkgIcons.palette,
        BmkgIcons.moon,
        BmkgIcons.sun,
        BmkgIcons.repeat,
        BmkgIcons.calendarMark,
        BmkgIcons.clock,
        BmkgIcons.shield,
        BmkgIcons.unlink,
        BmkgIcons.sparkles,
        BmkgIcons.star,
        for (final k in BmkgIcons.categoryKeys) BmkgIcons.category(k).icon,
      };
      final folder = {SolarIconStyle.linear: 'linear', SolarIconStyle.bold: 'bold', SolarIconStyle.boldDuotone: 'bold_duotone'};
      // The exact resolved version, cross-platform: pub's own package config, not a cache guess.
      final config = jsonDecode(File('.dart_tool/package_config.json').readAsStringSync()) as Map<String, dynamic>;
      final entry = (config['packages'] as List).cast<Map<String, dynamic>>().firstWhere((p) => p['name'] == 'solar_iconkit');
      final pkg = Directory(Uri.parse(entry['rootUri'] as String).toFilePath());
      for (final style in folder.entries) {
        for (final n in names) {
          expect(File('${pkg.path}/assets/icons/${style.value}/$n.svg').existsSync(), isTrue, reason: '$n (${style.value})');
        }
      }
    });
  });

  group('loader linear stroke 1.85 (Gelombang B)', () {
    test('transformasi hanya mengganti stroke-width 1.5 persis, semua kemunculan', () {
      expect(linearSvgWithStroke('<path stroke-width="1.5"/><path stroke-width="1.5"/>'), '<path stroke-width="1.85"/><path stroke-width="1.85"/>');
      expect(linearSvgWithStroke('<path stroke-width="3"/>'), '<path stroke-width="3"/>');
      expect(linearSvgWithStroke('<svg><path d="M0 0"/></svg>'), '<svg><path d="M0 0"/></svg>');
      expect(linearSvgWithStroke('<path stroke-width="1.50"/>'), '<path stroke-width="1.50"/>');
    });

    testWidgets('ikon chrome dimuat lewat loader ter-cache; ikon sama tidak dimuat ulang', (tester) async {
      clearLinearIconCache();
      await tester.pumpWidget(const MaterialApp(home: Row(children: [BmkgIcon(BmkgIcons.wallet), BmkgIcon(BmkgIcons.wallet)])));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(linearIconCached(BmkgIcons.wallet), isTrue);
      expect(linearIconCacheSize, 1);
    });

    testWidgets('aset tidak ada jatuh ke fallback linear default, tidak melempar ke layar', (tester) async {
      clearLinearIconCache();
      await tester.pumpWidget(const MaterialApp(home: BmkgIcon('ikon-yang-tidak-ada-xyz')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      expect(find.byType(SizedBox), findsWidgets); // empty box matching icon size, not an error
      expect(linearIconCached('ikon-yang-tidak-ada-xyz'), isFalse); // failures are not cached
    });
  });

  group('sweep B3: race ikon chrome berganti nama', () {
    Uint8List svg(String fill) =>
        Uint8List.fromList(utf8.encode('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><rect width="24" height="24" fill="$fill"/></svg>'));

    testWidgets('muat A lambat lalu ganti B: hasil A yang datang terakhir tidak menimpa B', (tester) async {
      clearLinearIconCache();
      final pending = <String, Completer<Uint8List>>{};
      linearIconLoaderOverride = (name) => (pending[name] = Completer<Uint8List>()).future;
      addTearDown(() {
        linearIconLoaderOverride = null;
        clearLinearIconCache();
      });
      Widget app(String name) => MaterialApp(home: Center(child: BmkgIcon(name, size: 24)));
      await tester.pumpWidget(app('ikon-a'));
      await tester.pumpWidget(app('ikon-b'));
      pending['ikon-b']!.complete(svg('#00ff00'));
      await tester.pump();
      pending['ikon-a']!.complete(svg('#ff0000'));
      await tester.pump();
      final picture = tester.widget<SvgPicture>(find.byType(SvgPicture));
      expect((picture.bytesLoader as dynamic).bytes as Uint8List, svg('#00ff00'));
    });

    testWidgets('kegagalan A sesudah ganti ke B tidak menandai B sebagai gagal', (tester) async {
      clearLinearIconCache();
      final pending = <String, Completer<Uint8List>>{};
      linearIconLoaderOverride = (name) => (pending[name] = Completer<Uint8List>()).future;
      addTearDown(() {
        linearIconLoaderOverride = null;
        clearLinearIconCache();
      });
      Widget app(String name) => MaterialApp(home: Center(child: BmkgIcon(name, size: 24)));
      await tester.pumpWidget(app('ikon-a'));
      await tester.pumpWidget(app('ikon-b'));
      pending['ikon-b']!.complete(svg('#00ff00'));
      await tester.pump();
      pending['ikon-a']!.completeError(StateError('gagal muat A'));
      await tester.pump();
      final picture = tester.widget<SvgPicture>(find.byType(SvgPicture));
      expect((picture.bytesLoader as dynamic).bytes as Uint8List, svg('#00ff00'));
    });
  });

  group('aturan registry: layar tidak boleh memakai Icons.* langsung', () {
    test('lib/features dan lib/design_system bebas dari Icons.* Material', () {
      final offenders = <String>[];
      for (final dir in ['lib/features', 'lib/design_system']) {
        for (final f in Directory(dir).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
          final lines = f.readAsLinesSync();
          for (var i = 0; i < lines.length; i++) {
            if (RegExp(r'\bIcons\.\w+').hasMatch(lines[i]) && !lines[i].trimLeft().startsWith('//')) offenders.add('${f.path}:${i + 1}');
          }
        }
      }
      // This list shrinks to empty as screens migrate (Phases 4-6); must be empty by Phase 7.
      expect(offenders, isEmpty, reason: 'Pakai BmkgIcon/BmkgIcons. Sisa: ${offenders.length}');
    }, skip: 'Diaktifkan di akhir migrasi layar (Fase 7)');
  });
}
