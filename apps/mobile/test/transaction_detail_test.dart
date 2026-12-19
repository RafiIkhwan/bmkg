import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/pockets/pockets_repository.dart';
import 'package:bmkg/features/transactions/transaction_detail_screen.dart';
import 'package:bmkg/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

void main() {
  Future<void> pump(WidgetTester tester, Txn txn, {List<Pocket> pockets = const [], bool hidden = false}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyPrefsProvider.overrideWithValue(PrivacyPrefs(hideBalance: hidden)),
          accountsProvider.overrideWith((ref) => AccountsData(testAccounts, '3450000.00')),
          categoriesProvider.overrideWith((ref) => testCategories),
          pocketsProvider.overrideWith((ref) => pocketsData(pockets: pockets, allocated: '0.00')),
        ],
        child: MaterialApp(home: TransactionDetailScreen(txn: txn)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('baris Sumber Alokasi dengan nama kantong dan potongan', (tester) async {
    final makan = Pocket.fromJson(pocketJson(2, 'Uang Makan', kind: 'pocket', allocated: '100000.00'));
    await pump(tester, txn(7, 'expense', '400000.00', 1, categoryId: 11, pocketId: 2, pocketDeductionAmount: '400000.00'), pockets: [makan]);
    expect(find.text('Sumber Alokasi'), findsOneWidget);
    expect(find.text('Uang Makan'), findsOneWidget);
    expect(find.text('Terpotong dari kantong Rp 400.000'), findsOneWidget);
  });

  testWidgets('fallback nama dan Hide Balance memask potongan', (tester) async {
    await pump(tester, txn(7, 'expense', '400000.00', 1, categoryId: 11, pocketId: 99, pocketDeductionAmount: '400000.00'), hidden: true);
    expect(find.text('Kantong terkait'), findsOneWidget);
    expect(find.text('Terpotong dari kantong $maskedAmount'), findsOneWidget);
    expect(find.textContaining('Rp 400.000'), findsNothing);
  });

  testWidgets('tanpa pocketId tidak ada baris Sumber Alokasi', (tester) async {
    await pump(tester, txn(7, 'expense', '400000.00', 1, categoryId: 11));
    expect(find.text('Sumber Alokasi'), findsNothing);
  });
}
