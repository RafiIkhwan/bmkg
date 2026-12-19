import 'dart:async';
import 'dart:typed_data';

import 'package:bmkg/core/api.dart';
import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/design_system/buttons.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/inbox/inbox_repository.dart';
import 'package:bmkg/features/scan/compression.dart';
import 'package:bmkg/features/scan/scan_screen.dart';
import 'package:bmkg/features/scan/scan_services.dart';
import 'package:bmkg/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

void main() {
  late FakeScanServices scan;
  late FakeInboxRepo repo;
  ScanResult? result;

  Future<void> pump(WidgetTester tester, {FakeScanServices? services}) async {
    scan = services ?? FakeScanServices();
    repo = FakeInboxRepo();
    result = null;
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyPrefsProvider.overrideWithValue(PrivacyPrefs()),
          authControllerProvider.overrideWith(FakeAuth.new),
          accountsProvider.overrideWith((ref) => AccountsData(testAccounts, '3450000.00')),
          categoriesProvider.overrideWith((ref) => testCategories),
          dashboardProvider.overrideWith((ref) => dashboard()),
          inboxRepositoryProvider.overrideWithValue(repo),
          scanServicesProvider.overrideWithValue(scan),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(onPressed: () async => result = await openScanScreen(context), child: const Text('Buka')),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Buka'));
    await tester.pumpAndSettle();
  }

  Future<void> shoot(WidgetTester tester) async {
    await tester.tap(find.bySemanticsLabel('Ambil foto struk'));
    await tester.pumpAndSettle();
  }

  Finder torchButton(String label) => find.byWidgetPredicate((w) => w is BmkgIconButton && w.semanticLabel == label);

  testWidgets('senter: toggles the torch, and stays off when the device has none', (tester) async {
    await pump(tester);
    await tester.tap(torchButton('Nyalakan senter'));
    await tester.pumpAndSettle();
    expect(scan.calls.last, 'torch on');
    expect(torchButton('Matikan senter'), findsOneWidget);
    await tester.tap(torchButton('Matikan senter'));
    await tester.pumpAndSettle();
    expect(scan.calls.last, 'torch off');

    scan.torchWorks = false;
    await tester.tap(torchButton('Nyalakan senter'));
    await tester.pumpAndSettle();
    expect(torchButton('Nyalakan senter'), findsOneWidget); // still off: no lamp, no crash
  });

  testWidgets('Kosong: viewfinder with the receipt guide, shutter, Galeri and Manual', (tester) async {
    await pump(tester);
    expect(scan.calls, ['camera']);
    expect(find.text('Scan Nota'), findsOneWidget);
    expect(find.text('Posisikan struk di dalam bingkai'), findsOneWidget);
    expect(find.bySemanticsLabel('Ambil foto struk'), findsOneWidget);
    expect(find.bySemanticsLabel('Galeri'), findsOneWidget);
    expect(find.bySemanticsLabel('Manual'), findsOneWidget);
  });

  testWidgets('capture: on-device OCR, compression preview under 500 KB, upload, then Inbox Review', (tester) async {
    await pump(tester);
    await shoot(tester);
    expect(scan.calls, ['camera', 'shutter', 'ocr /tmp/capture.jpg', 'compress /tmp/capture.jpg']);
    expect(find.bySemanticsLabel('Pratinjau foto struk terkompresi'), findsOneWidget);
    expect(find.text('Dikompres 320 KB · JPEG · batas 500 KB'), findsOneWidget);
    expect(find.text('Teks nota terbaca'), findsOneWidget);
    // Instant Local Preview: what the phone itself read, before anything is sent.
    expect(find.text('Terbaca di HP-mu'), findsOneWidget);
    expect(find.text('INDOMARET'), findsOneWidget);
    expect(find.text('Rp 22.500'), findsOneWidget);
    expect(find.text('Belanja'), findsOneWidget);
    expect(find.text('Tidak terbaca'), findsOneWidget); // no date printed
    expect(find.textContaining('Simpan Langsung'), findsNothing); // the only way forward is Inbox Review

    await tester.tap(find.text('Kirim ke Inbox Review'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400)); // the toast stays up until it auto-dismisses
    expect(repo.uploads.single, (text: 'INDOMARET\nTOTAL 22.500', imageBytes: 320 * 1024));
    expect(find.text('Inbox Review'), findsOneWidget);
    expect(find.text('Struk masuk Inbox Review. Cek nominalnya, lalu setujui.'), findsOneWidget);
    expect(find.text('OCR · Struk'), findsOneWidget);
  });

  testWidgets('empty OCR text never reaches preview or compression', (tester) async {
    await pump(tester, services: FakeScanServices(ocrText: '   \n  '));
    await shoot(tester);
    expect(find.text('Teks struk tidak terbaca'), findsOneWidget);
    expect(find.text('Foto Ulang'), findsOneWidget);
    expect(find.text('Input Manual'), findsOneWidget);
    expect(scan.calls.any((c) => c.startsWith('compress')), isFalse);
    expect(repo.uploads, isEmpty);
  });

  testWidgets('loading is staged: Membaca teks nota -> Menyimpan & menganalisis', (tester) async {
    final services = FakeScanServices()..ocrHold = Completer<void>();
    await pump(tester, services: services);
    await tester.tap(find.bySemanticsLabel('Ambil foto struk'));
    await tester.pump();
    for (final step in ['Membaca teks nota…', 'Menyimpan & menganalisis…']) {
      expect(find.text(step), findsOneWidget);
    }
    expect(find.bySemanticsLabel('Membaca teks nota…'), findsOneWidget); // the current step is announced
    services.ocrHold!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Kirim ke Inbox Review'), findsOneWidget);
  });

  testWidgets('gallery photo goes through the same pipeline', (tester) async {
    await pump(tester);
    await tester.tap(find.bySemanticsLabel('Galeri'));
    await tester.pumpAndSettle();
    expect(scan.calls, containsAllInOrder(['gallery', 'ocr /tmp/gallery.jpg', 'compress /tmp/gallery.jpg']));
    expect(find.text('Kirim ke Inbox Review'), findsOneWidget);
  });

  testWidgets('Tanpa Izin kamera: explains, opens OS settings, offers Galeri and Catat Manual', (tester) async {
    await pump(tester, services: FakeScanServices(cameraError: const ScanPermissionDenied(camera: true, permanent: true)));
    expect(find.text('Izinkan akses kamera'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Buka Pengaturan'));
    await tester.pump();
    expect(scan.calls.last, 'appSettings');
    expect(find.widgetWithText(FilledButton, 'Pilih dari Galeri'), findsOneWidget);
    await tester.tap(find.text('Catat Manual'));
    await tester.pumpAndSettle();
    expect(result, ScanResult.manual);
  });

  testWidgets('Tanpa Izin galeri: explains and offers the camera instead', (tester) async {
    final services = FakeScanServices()..galleryError = const ScanPermissionDenied(camera: false, permanent: true);
    await pump(tester, services: services);
    await tester.tap(find.bySemanticsLabel('Galeri'));
    await tester.pumpAndSettle();
    expect(find.text('Izinkan akses galeri'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Foto dengan Kamera'), findsOneWidget);
  });

  testWidgets('Error: OCR failure offers Foto Ulang and Input Manual', (tester) async {
    final services = FakeScanServices()..ocrError = Exception('ml kit');
    await pump(tester, services: services);
    await shoot(tester);
    expect(find.text('Gagal membaca nota'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Foto Ulang'));
    await tester.pumpAndSettle();
    expect(find.text('Posisikan struk di dalam bingkai'), findsOneWidget);
    await shoot(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Input Manual'));
    await tester.pumpAndSettle();
    expect(result, ScanResult.manual);
  });

  testWidgets('offline upload keeps the photo and retries with Coba Lagi', (tester) async {
    await pump(tester);
    await shoot(tester);
    repo.failUploadWith = const ApiException('Server tidak terjangkau. Periksa koneksi lalu coba lagi.');
    await tester.tap(find.text('Kirim ke Inbox Review'));
    await tester.pumpAndSettle();
    expect(find.text('Gagal mengunggah struk'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Coba Lagi'));
    await tester.pumpAndSettle();
    expect(repo.uploads, hasLength(2));
    expect(repo.uploads.last.imageBytes, 320 * 1024);
    expect(find.text('Inbox Review'), findsOneWidget);
  });

  testWidgets('HTTP 507: friendly message and Kirim tanpa Foto sends the text only', (tester) async {
    await pump(tester);
    await shoot(tester);
    repo.failUploadWith = const ApiException('Penyimpanan struk di server sedang penuh. Kamu tetap bisa mencatat tanpa lampiran foto.', status: 507, code: 'STORAGE_FULL');
    await tester.tap(find.text('Kirim ke Inbox Review'));
    await tester.pumpAndSettle();
    expect(find.text('Penyimpanan struk penuh'), findsOneWidget);
    expect(find.text('Penyimpanan struk di server sedang penuh. Kamu tetap bisa mencatat tanpa lampiran foto.'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Kirim tanpa Foto'));
    await tester.pumpAndSettle();
    expect(repo.uploads.last, (text: 'INDOMARET\nTOTAL 22.500', imageBytes: null));
    expect(find.text('Inbox Review'), findsOneWidget);
  });

  group('compression (<= 500 KB)', () {
    test('returns the sharpest step that fits', () async {
      final tried = <(int, int)>[];
      final out = await compressUnderLimit((side, quality) async {
        tried.add((side, quality));
        return Uint8List(side >= 1600 ? 700 * 1024 : 480 * 1024);
      });
      expect(out.length, 480 * 1024);
      expect(tried, [(1600, 82), (1600, 70), (1280, 70)]);
    });

    test('a 10+ MB original still ends below the limit or fails clearly', () async {
      final ok = await compressUnderLimit((side, quality) async => Uint8List(side * quality * 3));
      expect(ok.length, lessThanOrEqualTo(maxReceiptBytes));
      await expectLater(compressUnderLimit((_, _) async => Uint8List(maxReceiptBytes + 1)), throwsA(isA<CompressionFailed>()));
      await expectLater(compressUnderLimit((_, _) async => null), throwsA(isA<CompressionFailed>()));
    });

    test('formats sizes in KB', () => expect(formatKb(320 * 1024), '320 KB'));
  });
}
