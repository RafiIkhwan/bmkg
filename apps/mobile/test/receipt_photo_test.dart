import 'package:bmkg/core/api.dart';
import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/inbox/inbox_repository.dart';
import 'package:bmkg/features/transactions/transaction_detail_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

void main() {
  late FakeInboxRepo repo;

  Future<void> pump(WidgetTester tester, {bool hasReceipt = true, bool hidden = false, Object? failWith}) async {
    repo = FakeInboxRepo()..failReceiptWith = failWith;
    tester.view.physicalSize = const Size(1080, 3600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyPrefsProvider.overrideWithValue(PrivacyPrefs(hideBalance: hidden)),
          authControllerProvider.overrideWith(FakeAuth.new),
          accountsProvider.overrideWith((ref) => AccountsData(testAccounts, '3450000.00')),
          categoriesProvider.overrideWith((ref) => testCategories),
          inboxRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          home: TransactionDetailScreen(
            txn: txn(7, 'expense', '22500.00', 1, categoryId: 11, merchant: 'INDOMARET', source: 'ocr', hasReceipt: hasReceipt),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (hasReceipt) {
      await tester.ensureVisible(find.text('Foto Struk'));
      await tester.pumpAndSettle();
    }
  }

  testWidgets('SCR-07 loads the photo through the authorised endpoint and enlarges it on tap', (tester) async {
    await pump(tester);
    // Only the transaction's own receipt endpoint (the test's fake session may resolve once more).
    expect(repo.calls.toSet(), {'receipt tx 7'});
    expect(find.text('Foto Struk'), findsOneWidget);
    expect(find.text('Hanya kamu'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Foto struk, ketuk untuk memperbesar'));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Tutup'));
    await tester.pumpAndSettle();
    expect(find.text('Detail Transaksi'), findsOneWidget);
  });

  testWidgets('no receipt: nothing is fetched', (tester) async {
    await pump(tester, hasReceipt: false);
    expect(repo.calls, isEmpty);
    expect(find.text('Foto Struk'), findsNothing);
  });

  testWidgets('network error: fallback with Coba Lagi refetches', (tester) async {
    await pump(tester, failWith: const ApiException('Server tidak terjangkau.'));
    expect(find.text('Foto struk gagal dimuat. Periksa koneksi lalu coba lagi.'), findsOneWidget);
    repo.failReceiptWith = null;
    final before = repo.calls.length;
    await tester.tap(find.widgetWithText(TextButton, 'Coba Lagi'));
    await tester.pumpAndSettle();
    expect(repo.calls.length, before + 1);
    expect(find.bySemanticsLabel('Foto struk, ketuk untuk memperbesar'), findsOneWidget);
  });

  testWidgets('photo gone on the server (404): says so without a retry', (tester) async {
    await pump(tester, failWith: const ApiException('Foto struk tidak tersedia.', status: 404, code: 'NO_RECEIPT'));
    expect(find.text('Foto struk sudah tidak tersedia di server.'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Coba Lagi'), findsNothing);
  });

  testWidgets('Hide Balance blurs the receipt, which shows amounts', (tester) async {
    await pump(tester, hidden: true);
    expect(find.text('Disamarkan · ketuk untuk melihat'), findsOneWidget);
    expect(tester.widget<ImageFiltered>(find.byType(ImageFiltered)).enabled, isTrue);
  });
}
