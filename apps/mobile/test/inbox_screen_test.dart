import 'dart:async';

import 'package:bmkg/core/api.dart';
import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/design_system/buttons.dart';
import 'package:bmkg/design_system/inputs.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/inbox/inbox_repository.dart';
import 'package:bmkg/features/inbox/inbox_screen.dart';
import 'package:bmkg/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

InboxItem item(
  int id, {
  String source = 'notification',
  String? type = 'expense',
  String? amount = '25000.00',
  String? merchant = 'KOPI KENANGAN',
  int? accountId = 1,
  int? categoryId = 10,
  bool duplicate = false,
  bool hasReceipt = false,
  String? preview,
  String? note,
}) => InboxItem.fromJson(
  inboxJson(
    id,
    source: source,
    type: type,
    amount: amount,
    merchant: merchant,
    accountId: accountId,
    categoryId: categoryId,
    duplicate: duplicate,
    hasReceipt: hasReceipt,
    preview: preview,
    note: note,
  ),
);

/// Figma SCR-05 · Default: a notification, a receipt with missing fields, a recurring bill.
final figmaItems = [
  item(1, duplicate: true, preview: 'BCA · Pembayaran QRIS Rp 25.000 di KOPI KENANGAN berhasil.'),
  item(2, source: 'ocr', amount: '22500.00', merchant: 'INDOMARET', accountId: null, categoryId: 11, hasReceipt: true),
  item(3, source: 'recurring', amount: '1200000.00', merchant: null, note: 'Uang Kos', categoryId: 13),
];

// Type-based finder: bySemanticsLabel is unreliable for merged nodes (excludeSemantics).
final tolak = find.byWidgetPredicate((w) => w is BmkgIconButton && w.semanticLabel == 'Tolak');
Finder picker(String label) => find.byWidgetPredicate((w) => w is BmkgPickerField && w.label == label);

void main() {
  late FakeInboxRepo repo;

  Future<void> pump(WidgetTester tester, List<InboxItem> items, {bool hidden = false, void Function(FakeInboxRepo)? setup}) async {
    repo = FakeInboxRepo(items);
    setup?.call(repo);
    tester.view.physicalSize = const Size(1080, 3200);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyPrefsProvider.overrideWithValue(PrivacyPrefs(hideBalance: hidden)),
          authControllerProvider.overrideWith(FakeAuth.new),
          accountsProvider.overrideWith((ref) => AccountsData(testAccounts, '3450000.00')),
          categoriesProvider.overrideWith((ref) => [...testCategories, category(13, 'Kos/Tagihan', 'expense', icon: 'kos')]),
          dashboardProvider.overrideWith((ref) => dashboard()),
          inboxRepositoryProvider.overrideWithValue(repo),
        ],
        child: const MaterialApp(home: InboxScreen()),
      ),
    );
  }

  testWidgets('default: source tags, duplicate badge, amounts and the three actions', (tester) async {
    await pump(tester, figmaItems);
    await tester.pumpAndSettle();
    expect(find.text('3 transaksi menunggu ditinjau'), findsOneWidget);
    expect(find.text('Notif · BCA'), findsOneWidget);
    expect(find.text('OCR · Struk'), findsOneWidget);
    expect(find.text('Recurring'), findsOneWidget);
    expect(find.text('Duplikat?'), findsOneWidget);
    expect(find.text('KOPI KENANGAN'), findsOneWidget);
    expect(find.text('Makan & Minum · BCA'), findsOneWidget);
    expect(find.text('-Rp 25.000'), findsOneWidget);
    expect(find.text('“BCA · Pembayaran QRIS Rp 25.000 di KOPI KENANGAN berhasil.”'), findsOneWidget);
    expect(find.text('Belanja · Tanpa dompet'), findsOneWidget);
    expect(find.text('Lengkapi dompet sebelum disetujui'), findsOneWidget);
    expect(find.bySemanticsLabel('Lihat foto struk'), findsOneWidget);
    expect(find.text('Uang Kos'), findsOneWidget);
    expect(find.text('-Rp 1.200.000'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Setujui'), findsNWidgets(2)); // complete: Reject + Edit + Approve
    expect(find.widgetWithText(FilledButton, 'Lengkapi & Setujui'), findsOneWidget); // incomplete: Reject + single primary button
    expect(find.widgetWithText(FilledButton, 'Edit'), findsNWidgets(2));
    expect(tolak, findsNWidgets(3));
  });

  testWidgets('1-tap Setujui records a complete candidate without opening a form', (tester) async {
    await pump(tester, figmaItems);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Setujui').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400)); // the toast stays up until it auto-dismisses
    expect(repo.calls, ['approve 1']);
    expect(repo.approvals.single, isNull); // no edits sent
    expect(find.text('Edit Singkat'), findsNothing);
    expect(find.text('Transaksi dicatat. Saldo & laporan diperbarui.'), findsOneWidget);
    expect(find.text('Notif · BCA'), findsNothing); // gone from the queue
  });

  testWidgets('Setujui on a candidate without an account opens Edit Singkat with the receipt photo', (tester) async {
    await pump(tester, figmaItems);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Lengkapi & Setujui'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['receipt inbox 2']); // only the photo was fetched, nothing approved yet
    expect(find.text('Edit Singkat'), findsOneWidget);
    expect(find.text('22.500'), findsOneWidget);
    expect(find.text('Foto Struk'), findsOneWidget);

    final save = find.widgetWithText(FilledButton, 'Setujui & Catat');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Pilih dompet.'), findsOneWidget);
    expect(repo.calls.where((c) => c.startsWith('approve')), isEmpty);

    await tester.tap(picker('Dompet')); // Account
    await tester.pumpAndSettle();
    await tester.tap(find.text('GoPay').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(repo.calls.last, 'approve 2');
    expect(repo.approvals.single, {'type': 'expense', 'amount': '22500.00', 'accountId': 2, 'destinationAccountId': null, 'categoryId': 11, 'adminFee': '0', 'merchant': 'INDOMARET', 'note': null});
    expect(find.text('Edit Singkat'), findsNothing);
  });

  testWidgets('Edit can turn a candidate into a Transfer Internal with an admin fee', (tester) async {
    await pump(tester, [item(5, amount: '100000.00', merchant: 'Top Up GoPay', categoryId: null)]);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Lengkapi & Setujui')); // missing category = incomplete
    await tester.pumpAndSettle();
    await tester.tap(find.text('Transfer'));
    await tester.pumpAndSettle();
    expect(find.text('Dari dompet'), findsOneWidget);
    expect(find.text('Biaya admin (opsional)'), findsOneWidget);
    await tester.tap(picker('Ke dompet')); // To account
    await tester.pumpAndSettle();
    await tester.tap(find.text('GoPay').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(1), '1000');
    final save = find.widgetWithText(FilledButton, 'Setujui & Catat');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(repo.approvals.single, containsPair('type', 'transfer'));
    expect(repo.approvals.single, containsPair('accountId', 1));
    expect(repo.approvals.single, containsPair('destinationAccountId', 2));
    expect(repo.approvals.single, containsPair('categoryId', null));
    expect(repo.approvals.single, containsPair('adminFee', '1000'));
  });

  testWidgets('filter pills narrow the queue by source and keep the total in the header', (tester) async {
    await pump(tester, figmaItems);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nota'));
    await tester.pumpAndSettle();
    expect(find.text('3 transaksi menunggu ditinjau'), findsOneWidget);
    expect(find.text('INDOMARET'), findsOneWidget);
    expect(find.text('KOPI KENANGAN'), findsNothing);
    expect(find.text('Uang Kos'), findsNothing);
    await tester.tap(find.text('Semua'));
    await tester.pumpAndSettle();
    expect(find.text('KOPI KENANGAN'), findsOneWidget);
  });
  testWidgets('Tolak asks first, then rejects without touching balances', (tester) async {
    await pump(tester, figmaItems);
    await tester.pumpAndSettle();
    await tester.tap(tolak.first);
    await tester.pumpAndSettle();
    expect(find.text('Tolak kandidat ini?'), findsOneWidget);
    expect(find.text('Item dihapus dari antrean. Saldo dan laporan tidak berubah.'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Tolak'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400)); // the toast stays up until it auto-dismisses
    expect(repo.calls, ['reject 1']);
    expect(find.text('Kandidat ditolak. Saldo & laporan tidak berubah.'), findsOneWidget);
  });

  testWidgets('409 from another device: explains and refreshes the list', (tester) async {
    await pump(tester, figmaItems);
    await tester.pumpAndSettle();
    repo.failActionWith = const ApiException('Item ini sudah diproses, mungkin dari perangkat lain.', status: 409, code: 'ALREADY_PROCESSED');
    repo.items = figmaItems.skip(1).toList(); // what the server lists after the other device approved #1
    await tester.tap(find.widgetWithText(FilledButton, 'Setujui').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400)); // the toast stays up until it auto-dismisses
    expect(find.text('Item ini sudah diproses di perangkat lain. Daftar diperbarui.'), findsOneWidget);
    expect(find.text('2 transaksi menunggu ditinjau'), findsOneWidget);
  });

  testWidgets('network error on an action shows Gagal memproses aksi with Coba Lagi', (tester) async {
    await pump(tester, figmaItems);
    await tester.pumpAndSettle();
    repo.failActionWith = const ApiException('Server tidak terjangkau. Periksa koneksi lalu coba lagi.');
    await tester.tap(find.widgetWithText(FilledButton, 'Setujui').first);
    await tester.pumpAndSettle();
    expect(find.text('Gagal memproses aksi'), findsOneWidget);
    repo.failActionWith = null;
    await tester.tap(find.widgetWithText(FilledButton, 'Coba Lagi'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['approve 1']);
    expect(find.text('Gagal memproses aksi'), findsNothing);
  });

  testWidgets('Hide Balance masks amounts, including the ones inside the notification text', (tester) async {
    await pump(tester, figmaItems, hidden: true);
    await tester.pumpAndSettle();
    expect(find.textContaining('Rp'), findsNothing);
    expect(find.text(maskedAmount), findsNWidgets(3));
    expect(find.text('“BCA · Pembayaran QRIS $maskedAmount di KOPI KENANGAN berhasil.”'), findsOneWidget);
  });

  testWidgets('empty: Semua beres!', (tester) async {
    await pump(tester, []);
    await tester.pumpAndSettle();
    expect(find.text('Semua beres!'), findsOneWidget);
    expect(find.textContaining('Tidak ada transaksi yang perlu ditinjau'), findsOneWidget);
  });

  testWidgets('loading shows a skeleton', (tester) async {
    await pump(tester, [], setup: (r) => r.hold = Completer());
    await tester.pump();
    expect(find.bySemanticsLabel('Memuat'), findsOneWidget);
  });

  testWidgets('error shows Inbox belum bisa dimuat and Coba Lagi', (tester) async {
    await pump(tester, figmaItems, setup: (r) => r.failWith = const ApiException('Periksa koneksimu, lalu coba lagi.'));
    await tester.pumpAndSettle();
    expect(find.text('Inbox belum bisa dimuat'), findsOneWidget);
    repo.failWith = null;
    await tester.tap(find.widgetWithText(FilledButton, 'Coba Lagi'));
    await tester.pumpAndSettle();
    expect(find.text('Notif · BCA'), findsOneWidget);
  });
}
