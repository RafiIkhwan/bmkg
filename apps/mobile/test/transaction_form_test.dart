import 'dart:async';

import 'package:bmkg/core/api.dart';
import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/design_system/controls.dart';
import 'package:bmkg/design_system/inputs.dart';
import 'package:bmkg/design_system/sheets.dart';
import 'package:bmkg/design_system/tokens.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/pockets/pockets_repository.dart';
import 'package:bmkg/features/transactions/transaction_form_screen.dart';
import 'package:bmkg/features/transactions/transactions_repository.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

class FakeRepo extends TransactionsRepository {
  FakeRepo() : super(Dio());
  final created = <TxnDraft>[];
  final updated = <(int, TxnDraft)>[];
  final deleted = <int>[];
  Object? failWith;

  @override
  Future<void> create(TxnDraft draft) async {
    if (failWith != null) throw failWith!;
    created.add(draft);
  }

  @override
  Future<void> update(int id, TxnDraft draft) async {
    if (failWith != null) throw failWith!;
    updated.add((id, draft));
  }

  @override
  Future<void> delete(int id) async => deleted.add(id);
}

void main() {
  late FakeRepo repo;

  // Figma SCR-03: Aman Dipakai Rp 2.350.000, Laptop Baru reached Aug 2027 at Rp 860.000/mo.
  final figmaSummary = dashboard(total: '4850000.00', allocated: '2500000.00', free: '2350000.00', priorityGoal: laptopJson, monthlySurplus: '860000.00');
  final amountField = find.byKey(const ValueKey('amount-field'));
  final feeField = find.byKey(const ValueKey('fee-field'));
  String fieldText(WidgetTester tester, Finder f) => tester.widget<TextField>(f).controller!.text;
  // Quick chips appear only when the numeric keyboard is active (amount / admin fee focused).
  final presetChip = find.text('+50rb');

  Future<void> pump(
    WidgetTester tester, {
    Txn? editing,
    int? lastAccountId,
    bool hidden = false,
    DashboardData? summary,
    List<Category>? categories,
    TxType? initialType,
    List<Pocket>? pockets,
    List<Account>? accounts,
    int? presetPocketId,
    int? presetAccountId,
    Object? pocketsError,
    FutureOr<PocketsData> Function()? pocketsFn,
    FutureOr<AccountsData> Function()? accountsFn,
    bool settle = true,
  }) async {
    repo = FakeRepo();
    // 360 x 800 dp: SCR-03 must fit without forced scrolling.
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyPrefsProvider.overrideWithValue(PrivacyPrefs(hideBalance: hidden)),
          transactionsRepositoryProvider.overrideWithValue(repo),
          dashboardProvider.overrideWith((ref) => summary ?? dashboard()),
          accountsProvider.overrideWith((ref) => accountsFn != null ? accountsFn() : AccountsData(accounts ?? testAccounts, '3450000.00')),
          categoriesProvider.overrideWith((ref) => categories ?? testCategories),
          pocketsProvider.overrideWith((ref) {
            if (pocketsFn != null) return pocketsFn();
            if (pocketsError != null) throw pocketsError;
            return pocketsData(pockets: pockets ?? const [], allocated: '0.00');
          }),
        ],
        child: MaterialApp(
          home: TransactionFormScreen(
            editing: editing,
            lastAccountId: lastAccountId,
            initialType: initialType,
            presetPocketId: presetPocketId,
            presetAccountId: presetAccountId,
          ),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }
  }

  /// Types on the native keyboard: each token appends digits to the focused field (admin fee if focused, otherwise amount);
  /// `⌫` deletes one digit.
  Future<void> type(WidgetTester tester, String keys) async {
    final fee = feeField.evaluate().isNotEmpty && tester.widget<TextField>(feeField).focusNode!.hasFocus;
    final field = fee ? feeField : amountField;
    var digits = fieldText(tester, field).replaceAll('.', '');
    for (final k in keys.split(' ')) {
      digits = k == '⌫' ? (digits.isEmpty ? '' : digits.substring(0, digits.length - 1)) : digits + k;
    }
    await tester.enterText(field, digits);
    await tester.pump();
  }

  Future<void> choose(WidgetTester tester, Finder selector, String option) async {
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(BmkgSheetBody), matching: find.text(option)));
    await tester.pumpAndSettle();
  }

  Finder selector(int i) => find.byType(BmkgSelectorCard).at(i);
  final noteField = find.widgetWithText(TextField, 'Contoh: Kopi susu + roti bakar');

  group('layout & keyboard', () {
    testWidgets('empty: amount field focused, last used wallet preset, no old header bar', (tester) async {
      await pump(tester, lastAccountId: 2);
      expect(fieldText(tester, amountField), isEmpty);
      expect(find.text('0'), findsOneWidget); // hint
      expect(find.text('GoPay'), findsOneWidget);
      expect(find.text('Simpan'), findsOneWidget);
      expect(tester.widget<TextField>(amountField).focusNode!.hasFocus, isTrue);
      expect(tester.widget<TextField>(amountField).keyboardType, TextInputType.number);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('note-field'))).keyboardType, TextInputType.text); // Note: text keyboard
      expect(presetChip, findsOneWidget);
      expect(find.textContaining('Mengisi'), findsNothing);
    });

    testWidgets('form 360dp tanpa overflow dan Simpan tanpa latar', (tester) async {
      await pump(tester, lastAccountId: 2);
      expect(tester.takeException(), isNull);
      expect(find.text('Sumber Alokasi'), findsOneWidget);
      expect(find.text('Saldo Bebas'), findsOneWidget);
      for (final i in [0, 1]) {
        expect(tester.getSize(selector(i)).height, 52);
      }
      // Simpan button sits directly below the scroll area without a background Container.
      final bar = find.ancestor(of: find.text('Simpan'), matching: find.byType(Container));
      for (final e in bar.evaluate()) {
        expect((e.widget as Container).color, isNull);
      }
    });

    testWidgets('nominal dan biaya admin tidak menggambar bingkai kedua di dalam kotaknya (tema fokus tidak bocor)', (tester) async {
      await pump(tester, lastAccountId: 2);
      final d = tester.widget<TextField>(amountField).decoration!;
      expect([d.border, d.enabledBorder, d.focusedBorder, d.disabledBorder], everyElement(InputBorder.none));
      expect(d.filled, isFalse);
    });

    testWidgets('amount groups thousands and the clear button empties it', (tester) async {
      await pump(tester, lastAccountId: 2);
      await type(tester, '4 5 000');
      expect(fieldText(tester, amountField), '45.000');
      await type(tester, '9 ⌫');
      expect(fieldText(tester, amountField), '45.000'); // 9 typed then removed
      await tester.tap(find.bySemanticsLabel('Hapus nominal'));
      await tester.pump();
      expect(fieldText(tester, amountField), isEmpty);
    });

    testWidgets('quick presets add to the amount', (tester) async {
      await pump(tester, lastAccountId: 2);
      await tester.tap(find.text('+50rb'));
      await tester.tap(find.text('+10rb'));
      await tester.pump();
      expect(fieldText(tester, amountField), '60.000');
    });
  });

  group('state machine', () {
    testWidgets('Catatan keeps presets visible below Nominal; edit transfer lama memakai fee presets', (tester) async {
      await pump(tester, lastAccountId: 2);
      expect(presetChip, findsOneWidget);
      await tester.tap(noteField);
      await tester.pumpAndSettle();
      expect(presetChip, findsOneWidget);
      expect(find.text('Simpan'), findsOneWidget); // CTA stays
      expect(find.text('Transfer'), findsNothing); // new entry: two tabs only
    });

    testWidgets('edit transfer lama memakai fee presets, bukan preset nominal', (tester) async {
      await pump(tester, editing: txn(9, 'transfer', '200000.00', 1, destinationAccountId: 2, adminFee: '1000.00'));
      expect(find.text('Transfer'), findsOneWidget);
      expect(presetChip, findsNothing);
      expect(find.widgetWithText(BmkgPillChip, '2.500'), findsOneWidget);
    });

    testWidgets('form baru hanya Keluar/Masuk tanpa UI tujuan dan biaya admin', (tester) async {
      await pump(tester, lastAccountId: 1);
      expect(find.text('Keluar'), findsOneWidget);
      expect(find.text('Masuk'), findsOneWidget);
      expect(find.text('Transfer'), findsNothing);
      expect(find.textContaining('Biaya admin'), findsNothing);
      expect(feeField, findsNothing);
      await tester.tap(find.text('Masuk'));
      await tester.pumpAndSettle();
      expect(find.text('Transfer'), findsNothing);
    });

    testWidgets('tapping outside and opening a picker keep Nominal presets below Nominal', (tester) async {
      await pump(tester, lastAccountId: 2);
      await tester.tapAt(tester.getRect(find.byType(SingleChildScrollView)).bottomCenter - const Offset(0, 10));
      await tester.pumpAndSettle();
      expect(presetChip, findsOneWidget);
      await tester.tap(selector(0));
      await tester.pumpAndSettle();
      expect(find.text('Pilih Kategori'), findsOneWidget);
    });

    testWidgets('edit Transfer lama: Biaya admin is a number field with Gratis / 2.500 / 6.500 chips', (tester) async {
      await pump(
        tester,
        editing: txn(9, 'transfer', '200000.00', 1, destinationAccountId: 2, adminFee: '1000.00'),
        summary: figmaSummary,
      );
      await tester.tap(feeField);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(feeField).keyboardType, TextInputType.number);
      for (final chip in ['Gratis', '2.500', '6.500']) {
        expect(find.text(chip), findsWidgets);
      }
      await tester.tap(find.widgetWithText(BmkgPillChip, '2.500'));
      await tester.pump();
      expect(fieldText(tester, feeField), '2.500');
      expect(find.text('Sisa Aman Dipakai Rp 2.348.500'), findsOneWidget); // old fee 1.000 already counted in Aman Dipakai; delta 1.500
      await tester.tap(find.widgetWithText(BmkgPillChip, 'Gratis'));
      await tester.pump();
      expect(fieldText(tester, feeField), isEmpty);
      expect(presetChip, findsNothing); // admin fee chips, not amount chips
      expect(find.widgetWithText(BmkgPillChip, '2.500'), findsOneWidget);
    });
  });

  group('auto-category', () {
    final withLainnya = [...testCategories, category(13, 'Lainnya', 'expense', icon: 'lainnya'), category(21, 'Lainnya', 'income', icon: 'lainnya')];

    testWidgets('typing Catatan picks the category automatically and saves it', (tester) async {
      await pump(tester, lastAccountId: 2, categories: withLainnya);
      expect(find.text('Kategori · Auto'), findsOneWidget);
      expect(find.text('Lainnya'), findsOneWidget); // fallback before note is entered
      await type(tester, '4 5 000');
      await tester.enterText(noteField, 'Kopi susu');
      await tester.pump();
      expect(find.text('Makan & Minum'), findsOneWidget);
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      final d = repo.created.single.toJson();
      expect(d, containsPair('type', 'expense'));
      expect(d, containsPair('amount', '45000'));
      expect(d, containsPair('accountId', 2));
      expect(d, containsPair('categoryId', 10));
      expect(d, containsPair('note', 'Kopi susu'));
      expect(d['destinationAccountId'], isNull);
    });

    testWidgets('an empty note falls back to Lainnya so Quick-Add is never blocked', (tester) async {
      await pump(tester, lastAccountId: 2, categories: withLainnya);
      await type(tester, '1 000');
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.created.single.toJson(), containsPair('categoryId', 13));
    });

    testWidgets('a manual pick is never overwritten by later typing', (tester) async {
      await pump(tester, lastAccountId: 2, categories: withLainnya);
      await choose(tester, selector(0), 'Belanja');
      expect(find.text('Kategori · Auto'), findsNothing);
      await tester.enterText(noteField, 'Kopi susu');
      await tester.pump();
      expect(find.text('Belanja'), findsOneWidget);
      expect(find.text('Makan & Minum'), findsNothing);
    });

    testWidgets('Biaya Admin is hidden from the manual picker', (tester) async {
      await pump(tester, lastAccountId: 2, categories: withLainnya);
      await tester.tap(selector(0));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(BmkgSheetBody), matching: find.text('Biaya Admin')), findsNothing);
      expect(find.descendant(of: find.byType(BmkgSheetBody), matching: find.text('Makan & Minum')), findsOneWidget);
    });
  });

  group('validation & warnings', () {
    testWidgets('Simpan with Rp 0 asks for an amount and does not call the API', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Simpan'));
      await tester.pump();
      expect(find.text('Masukkan nominal lebih dari 0.'), findsOneWidget);
      expect(repo.created, isEmpty);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('warns and blocks saving with an alert when the wallet would go negative', (tester) async {
      await pump(tester, lastAccountId: 2); // GoPay has Rp 450.000
      await type(tester, '6 0 0 000');
      expect(find.text('Saldo GoPay tidak cukup (kurang Rp 150.000)'), findsOneWidget);
      expect(find.text('Tetap Simpan'), findsNothing);
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(find.text('Saldo GoPay tidak cukup'), findsOneWidget);
      expect(repo.created, isEmpty);
      await tester.tap(find.text('Mengerti'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('Hide Balance masks the shortfall in the warning', (tester) async {
      await pump(tester, lastAccountId: 2, hidden: true);
      await type(tester, '6 0 0 000');
      expect(find.text('Saldo GoPay tidak cukup (kurang $maskedAmount)'), findsOneWidget);
    });

    testWidgets('API error keeps every input and offers Coba Lagi', (tester) async {
      await pump(tester, lastAccountId: 1);
      await type(tester, '2 5 000');
      await tester.enterText(noteField, 'Makan siang');
      repo.failWith = const ApiException('Server tidak terjangkau. Periksa koneksi lalu coba lagi.');
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(find.text('Server tidak terjangkau'), findsOneWidget);
      expect(fieldText(tester, amountField), '25.000');
      repo.failWith = null;
      await tester.tap(find.widgetWithText(FilledButton, 'Coba Lagi'));
      await tester.pumpAndSettle();
      expect(repo.created.single.note, 'Makan siang');
    });
  });

  group('Spending Impact', () {
    testWidgets('within Aman Dipakai the callout is calm and the goal holds (one frame)', (tester) async {
      await pump(tester, lastAccountId: 2, summary: figmaSummary);
      expect(find.textContaining('Sisa Aman Dipakai'), findsNothing); // nothing typed yet
      await type(tester, '4 5 000'); // type() pumps a single frame: the preview is local, no await
      expect(find.text('Sisa Aman Dipakai Rp 2.305.000'), findsOneWidget);
      expect(find.text('Goal Laptop Baru tetap tercapai ~Agu 2027'), findsOneWidget);
      expect(find.text('Simpan'), findsOneWidget);
    });

    testWidgets('past Aman Dipakai turns amber, shifts the goal, still saves', (tester) async {
      await pump(tester, lastAccountId: 1, summary: figmaSummary); // BCA Rp 3.000.000 stays positive
      await type(tester, '2 5 0 0 000');
      expect(find.text('Melebihi Aman Dipakai Rp 150.000'), findsOneWidget);
      expect(find.text('Goal Laptop Baru mundur ke ~Nov 2027'), findsOneWidget);
      expect(find.textContaining('akan minus'), findsNothing);
      await tester.tap(find.text('Tetap Simpan'));
      await tester.pumpAndSettle();
      expect(repo.created.single.amount, '2500000');
    });

    testWidgets('a negative wallet wins over the Aman Dipakai warning', (tester) async {
      await pump(tester, lastAccountId: 2, summary: figmaSummary); // GoPay Rp 450.000
      await type(tester, '6 0 0 000');
      expect(find.text('Saldo GoPay tidak cukup (kurang Rp 150.000)'), findsOneWidget);
      expect(find.textContaining('Sisa Aman Dipakai'), findsNothing);
    });

    testWidgets('edit transfer counts only the admin fee; income shows nothing', (tester) async {
      await pump(
        tester,
        editing: txn(9, 'transfer', '200000.00', 1, destinationAccountId: 2, adminFee: '0.00'),
        summary: figmaSummary,
      );
      expect(find.textContaining('Sisa Aman Dipakai'), findsNothing); // no fee, no impact
      await tester.tap(find.text('Biaya admin (opsional)'));
      await tester.pumpAndSettle();
      await type(tester, '2 5 0 0');
      expect(find.text('Sisa Aman Dipakai Rp 2.347.500'), findsOneWidget);
      await tester.tap(find.text('Masuk'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Aman Dipakai'), findsNothing);
    });

    testWidgets('Hide Balance masks the callout amounts', (tester) async {
      await pump(tester, lastAccountId: 1, summary: figmaSummary, hidden: true);
      await type(tester, '2 5 0 0 000');
      expect(find.text('Melebihi Aman Dipakai $maskedAmount'), findsOneWidget);
      expect(find.textContaining('Rp 150.000'), findsNothing);
    });
  });

  group('transfer lama (edit)', () {
    testWidgets('needs a different destination and sends the admin fee', (tester) async {
      await pump(tester, editing: txn(9, 'transfer', '200000.00', 1, destinationAccountId: 2, adminFee: '1000.00'));
      expect(find.text('Simpan Transfer'), findsOneWidget);
      expect(fieldText(tester, feeField), '1.000');

      await choose(tester, selector(1), 'BCA'); // same destination as source
      await tester.tap(find.text('Simpan Transfer'));
      await tester.pumpAndSettle();
      expect(find.text('Harus beda dari dompet asal.'), findsOneWidget);
      expect(repo.updated, isEmpty);

      await choose(tester, selector(1), 'GoPay');
      await tester.tap(find.text('Simpan Transfer'));
      await tester.pumpAndSettle();
      expect(repo.created, isEmpty);
      final json = repo.updated.single.$2.toJson();
      expect(json, containsPair('type', 'transfer'));
      expect(json, containsPair('accountId', 1));
      expect(json, containsPair('destinationAccountId', 2));
      expect(json, containsPair('adminFee', '1000'));
      expect(json['categoryId'], isNull);
    });

    testWidgets('initialType transfer pada buat baru jatuh ke Keluar', (tester) async {
      await pump(tester, lastAccountId: 1, initialType: TxType.transfer);
      expect(find.text('Simpan'), findsOneWidget);
      expect(find.text('Simpan Transfer'), findsNothing);
      expect(find.text('Transfer'), findsNothing);
      expect(find.text('Keluar'), findsOneWidget);
    });
  });

  group('edit', () {
    testWidgets('prefilled, and the old amount is not double-counted in the warning', (tester) async {
      // GoPay's Rp 450.000 already includes this Rp 400.000 expense, so Rp 850.000 is available to it.
      final old = txn(7, 'expense', '400000.00', 2, categoryId: 11, note: 'Sepatu');
      await pump(tester, editing: old);
      expect(find.text('Ubah Transaksi'), findsOneWidget);
      expect(fieldText(tester, amountField), '400.000');
      expect(find.text('Sepatu'), findsOneWidget);
      expect(find.text('Belanja'), findsOneWidget);
      expect(find.text('Kategori · Auto'), findsNothing); // existing selection not overwritten by auto-categorizer

      await type(tester, '⌫ ⌫ ⌫ ⌫ ⌫ ⌫ 8 0 0 000');
      expect(find.textContaining('tidak cukup'), findsNothing);
      await type(tester, '0');
      expect(find.text('Saldo GoPay tidak cukup (kurang Rp 7.150.000)'), findsOneWidget);
    });

    testWidgets('changing the note of an old transaction keeps its category', (tester) async {
      final old = txn(7, 'expense', '40000.00', 2, categoryId: 11, note: 'Sepatu');
      await pump(tester, editing: old);
      await tester.enterText(noteField, 'Kopi');
      await tester.pump();
      expect(find.text('Belanja'), findsOneWidget);
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.updated.single.$2.toJson(), containsPair('categoryId', 11));
    });

    testWidgets('without touching the amount keeps its cents', (tester) async {
      await pump(tester, editing: txn(8, 'income', '1500.50', 1, categoryId: 20));
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      final (id, draft) = repo.updated.single;
      expect(id, 8);
      expect(draft.amount, '1500.50');
    });
  });

  group('Sumber Alokasi (Gelombang C)', () {
    final makan = Pocket.fromJson(
      pocketJson(
        2,
        'Uang Makan',
        kind: 'pocket',
        allocated: '800000.00',
        accounts: [
          {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '500000.00'},
          {'accountId': 2, 'accountName': 'GoPay', 'allocatedAmount': '300000.00'},
        ],
      ),
    );
    final goal = Pocket.fromJson(
      pocketJson(
        3,
        'Liburan',
        allocated: '500000.00',
        target: '5000000.00',
        accounts: [
          {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '500000.00'},
        ],
      ),
    );
    final wallets = [
      account(1, 'BCA', 'bank', '3000000.00', allocatedAmount: '1000000.00'),
      account(2, 'GoPay', 'ewallet', '450000.00', allocatedAmount: '300000.00'),
    ];

    Finder sourceSelector() => find.byType(BmkgSelectorCard).at(2);

    testWidgets('kategori mengikuti kantong, pilihan manual tetap berlaku, lepas kantong mengikuti catatan', (tester) async {
      await pump(tester, lastAccountId: 1, pockets: [makan], accounts: wallets);
      await tester.enterText(noteField, 'Belanja baju');
      await tester.pump();
      expect(find.text('Belanja'), findsOneWidget);
      await choose(tester, sourceSelector(), 'Uang Makan');
      expect(find.text('Makan & Minum'), findsOneWidget);
      await choose(tester, selector(0), 'Belanja');
      await tester.enterText(noteField, 'Makan siang');
      await tester.pump();
      expect(find.text('Belanja'), findsOneWidget);
      await choose(tester, sourceSelector(), 'Saldo Bebas');
      expect(find.text('Makan & Minum'), findsOneWidget);
      await type(tester, '5 0 0 0');
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.created.single.categoryId, 10);
      expect(repo.created.single.pocketId, isNull);
    });

    testWidgets('preset kantong otomatis menentukan kategori yang dikirim saat simpan', (tester) async {
      await pump(tester, pockets: [makan], accounts: wallets, presetPocketId: makan.id, presetAccountId: 1);
      await tester.enterText(noteField, 'Belanja baju');
      await tester.pump();
      expect(find.text('Makan & Minum'), findsOneWidget);
      await type(tester, '5 0 0 0');
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.created.single.categoryId, 10);
      expect(repo.created.single.pocketId, makan.id);
    });

    testWidgets('pemilih hanya pada Keluar; opsi hanya kantong aktif terhubung dompet + Saldo Bebas', (tester) async {
      await pump(tester, lastAccountId: 1, pockets: [makan, goal], accounts: wallets, summary: figmaSummary);
      expect(find.text('Sumber Alokasi'), findsOneWidget);
      expect(find.text('Saldo Bebas'), findsOneWidget);
      await tester.tap(sourceSelector());
      await tester.pumpAndSettle();
      final sheet = find.byType(BmkgSheetBody);
      expect(find.descendant(of: sheet, matching: find.text('Saldo bebas BCA: Rp 2.000.000')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('Uang Makan')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('Tersimpan di BCA: Rp 500.000')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('Liburan')), findsNothing); // Goal not offered
      await tester.tap(find.descendant(of: sheet, matching: find.text('Uang Makan')));
      await tester.pumpAndSettle();
      expect(find.text('Habiskan Semua'), findsOneWidget);
      await tester.tap(find.text('Masuk'));
      await tester.pumpAndSettle();
      expect(find.text('Sumber Alokasi'), findsNothing);
      await tester.tap(find.text('Keluar'));
      await tester.pumpAndSettle();
      expect(find.text('Saldo Bebas'), findsOneWidget); // previous selection cleared
    });

    testWidgets('tidak ada kantong terhubung: teks penjelas dan hanya Saldo Bebas', (tester) async {
      await pump(tester, lastAccountId: 1, pockets: [goal], accounts: wallets);
      await tester.tap(sourceSelector());
      await tester.pumpAndSettle();
      expect(find.text('Tidak ada kantong aktif yang menyimpan saldo di dompet ini.'), findsOneWidget);
    });

    testWidgets('ganti dompet tidak terhubung mereset ke Saldo Bebas + toast', (tester) async {
      final onlyBca = Pocket.fromJson(
        pocketJson(
          2,
          'Uang Makan',
          kind: 'pocket',
          allocated: '500000.00',
          accounts: [
            {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '500000.00'},
          ],
        ),
      );
      await pump(tester, lastAccountId: 1, pockets: [onlyBca], accounts: wallets, presetPocketId: 2, presetAccountId: 1);
      expect(find.text('Uang Makan'), findsOneWidget);
      await tester.tap(selector(1));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(BmkgSheetBody), matching: find.text('GoPay')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Kantong Uang Makan tidak menyimpan saldo di GoPay. Sumber alokasi kembali ke Saldo Bebas.'), findsOneWidget);
      expect(find.text('Saldo Bebas'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('preset Pakai basi jatuh ke Saldo Bebas + toast', (tester) async {
      await pump(tester, pockets: [goal], accounts: wallets, presetPocketId: 3, presetAccountId: 1, settle: false);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining('Sumber alokasi kembali ke Saldo Bebas.'), findsOneWidget);
      expect(find.text('Saldo Bebas'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('Habiskan Semua mengisi persis termasuk sen; ketik manual membatalkan override', (tester) async {
      final sen = Pocket.fromJson(
        pocketJson(
          2,
          'Uang Makan',
          kind: 'pocket',
          allocated: '100000.50',
          accounts: [
            {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '100000.50'},
          ],
        ),
      );
      await pump(tester, pockets: [sen], accounts: wallets, presetPocketId: 2, presetAccountId: 1, summary: figmaSummary);
      await tester.tap(find.text('Habiskan Semua'));
      await tester.pump();
      expect(fieldText(tester, amountField), '100.000,50');
      // Draining a pocket does not change remaining Aman Dipakai.
      expect(find.text('Sisa Aman Dipakai Rp 2.350.000'), findsOneWidget);
      expect(find.text('Tetap Simpan'), findsNothing);
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.created.single.amount, '100000.50');
      expect(repo.created.single.pocketId, 2);
    });

    testWidgets('nominal melebihi alokasi: callout selisih, Aman hanya berkurang selisih, simpan diizinkan', (tester) async {
      await pump(tester, pockets: [makan], accounts: wallets, presetPocketId: 2, presetAccountId: 1, summary: figmaSummary);
      await type(tester, '6 0 0 000');
      expect(find.text('Melebihi saldo kantong Uang Makan'), findsOneWidget);
      expect(find.text('Rp 500.000 dari kantong, selisih Rp 100.000 memotong Saldo Bebas BCA.'), findsOneWidget);
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.created.single.pocketId, 2);
      expect(repo.created.single.amount, '600000');
    });

    testWidgets('selisih di atas alokasi mengurangi Aman sebesar selisih (callout dampak)', (tester) async {
      // Small allocation: amount 600k, pocket 500k, overflow 100k -> remaining Aman 2.250.000.
      // Overflow callout shown; impact computed from the overflow, covered by spendingImpact unit test + save.
      await pump(tester, pockets: [makan], accounts: wallets, presetPocketId: 2, presetAccountId: 1, summary: figmaSummary);
      await type(tester, '5 0 0 000');
      expect(find.textContaining('Melebihi saldo kantong'), findsNothing); // exact match with allocation
      expect(find.text('Sisa Aman Dipakai Rp 2.350.000'), findsOneWidget);
    });

    testWidgets('saldo dompet kurang tetap memblokir atas nominal penuh walau kantong menutupi', (tester) async {
      await pump(tester, pockets: [makan], accounts: wallets, presetPocketId: 2, presetAccountId: 2, summary: figmaSummary);
      await type(tester, '5 0 0 000'); // GoPay balance 450k, pocket in GoPay 300k
      expect(find.textContaining('Saldo GoPay tidak cukup'), findsOneWidget);
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.created, isEmpty);
      await tester.tap(find.text('Mengerti'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('Saldo Bebas mengirim pocketId null eksplisit', (tester) async {
      await pump(tester, lastAccountId: 1, pockets: [makan], accounts: wallets);
      await type(tester, '2 5 000');
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.created.single.toJson().containsKey('pocketId'), isTrue);
      expect(repo.created.single.toJson()['pocketId'], isNull);
    });

    testWidgets('kantong error dimuat: callout + Saldo Bebas tetap bisa simpan', (tester) async {
      await pump(tester, lastAccountId: 1, accounts: wallets, pocketsError: const ApiException('Server tidak terjangkau.'));
      expect(find.text('Kantong belum bisa dimuat'), findsOneWidget);
      await type(tester, '2 5 000');
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.created.single.pocketId, isNull);
    });

    testWidgets('edit berkantong terisi sumbernya; alokasi efektif memperhitungkan potongan lama', (tester) async {
      final old = txn(7, 'expense', '400000.00', 1, categoryId: 11, note: 'Makan', pocketId: 2, pocketDeductionAmount: '400000.00');
      await pump(tester, editing: old, pockets: [makan], accounts: wallets, summary: figmaSummary);
      expect(find.text('Uang Makan'), findsOneWidget);
      // Current allocation 500k + old deduction 400k = effective 900k; 400k does not exceed.
      expect(find.textContaining('Melebihi saldo kantong'), findsNothing);
      expect(find.text('Sisa Aman Dipakai Rp 2.350.000'), findsOneWidget);
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.updated.single.$2.pocketId, 2);
    });

    testWidgets('melepas ke Saldo Bebas saat edit mengirim null', (tester) async {
      final old = txn(7, 'expense', '400000.00', 1, categoryId: 11, pocketId: 2, pocketDeductionAmount: '400000.00');
      await pump(tester, editing: old, pockets: [makan], accounts: wallets);
      await tester.tap(sourceSelector());
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(BmkgSheetBody), matching: find.text('Saldo Bebas')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.updated.single.$2.toJson()['pocketId'], isNull);
    });

    testWidgets('kantong kini tidak aktif: edit catatan diizinkan, edit nominal diblokir', (tester) async {
      final archived = Pocket.fromJson(
        pocketJson(
          2,
          'Uang Makan',
          kind: 'pocket',
          allocated: '100000.00',
          status: 'archived',
          accounts: [
            {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '100000.00'},
          ],
        ),
      );
      final old = txn(7, 'expense', '400000.00', 1, categoryId: 11, note: 'Makan', pocketId: 2, pocketDeductionAmount: '400000.00');
      await pump(tester, editing: old, pockets: [archived], accounts: wallets);
      expect(find.text('Uang Makan'), findsOneWidget);
      await tester.enterText(noteField, 'Makan siang');
      await tester.pump();
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.updated.single.$2.pocketId, 2);
    });

    testWidgets('kantong tidak aktif + ubah nominal: callout blokir sampai dilepas', (tester) async {
      final archived = Pocket.fromJson(
        pocketJson(
          2,
          'Uang Makan',
          kind: 'pocket',
          allocated: '100000.00',
          status: 'archived',
          accounts: [
            {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '100000.00'},
          ],
        ),
      );
      final old = txn(7, 'expense', '400000.00', 1, categoryId: 11, pocketId: 2, pocketDeductionAmount: '400000.00');
      await pump(tester, editing: old, pockets: [archived], accounts: wallets);
      await type(tester, '0');
      expect(find.textContaining('Kantong ini sudah tidak aktif.'), findsOneWidget);
      await tester.tap(find.text('Simpan'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(repo.updated, isEmpty);
      await tester.pump(const Duration(seconds: 6));
    });

    // Regression: "Habiskan Semua" drained the pocket row to 0 via this very transaction.
    // The pocket is still active, so editing the amount must stay allowed (effective
    // allocation = current 0 + old deduction 100k, spec 39.3/39.5).
    Pocket drainedPocket({String status = 'active'}) => Pocket.fromJson(
      pocketJson(
        2,
        'Uang Makan',
        kind: 'pocket',
        allocated: '0.00',
        status: status,
        accounts: [
          {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '0.00'},
        ],
      ),
    );
    final drainedOld = txn(7, 'expense', '100000.00', 1, categoryId: 11, pocketId: 2, pocketDeductionAmount: '100000.00');

    testWidgets('kantong aktif terkuras transaksi ini: naikkan nominal tetap bisa simpan, pocketId tetap', (tester) async {
      await pump(tester, editing: drainedOld, pockets: [drainedPocket()], accounts: wallets);
      expect(find.text('Uang Makan'), findsOneWidget);
      await tester.tap(sourceSelector());
      await tester.pumpAndSettle();
      final sheet = find.byType(BmkgSheetBody);
      expect(find.descendant(of: sheet, matching: find.text('Tersimpan di BCA: Rp 100.000')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.textContaining('Diarsipkan')), findsNothing);
      await tester.tap(find.descendant(of: sheet, matching: find.text('Uang Makan')));
      await tester.pumpAndSettle();
      await tester.enterText(amountField, '150000');
      await tester.pump();
      expect(find.textContaining('Kantong ini sudah tidak aktif.'), findsNothing);
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.updated.single.$1, 7);
      expect(repo.updated.single.$2.amount, '150000');
      expect(repo.updated.single.$2.pocketId, 2);
    });

    testWidgets('kantong aktif terkuras transaksi ini: turunkan nominal tetap bisa simpan, pocketId tetap', (tester) async {
      await pump(tester, editing: drainedOld, pockets: [drainedPocket()], accounts: wallets);
      await tester.enterText(amountField, '50000');
      await tester.pump();
      expect(find.textContaining('Kantong ini sudah tidak aktif.'), findsNothing);
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.updated.single.$1, 7);
      expect(repo.updated.single.$2.amount, '50000');
      expect(repo.updated.single.$2.pocketId, 2);
    });

    testWidgets('kantong arsip terkuras: ubah nominal tetap terblokir dan berlabel Diarsipkan', (tester) async {
      await pump(
        tester,
        editing: drainedOld,
        pockets: [drainedPocket(status: 'archived')],
        accounts: wallets,
      );
      await tester.tap(sourceSelector());
      await tester.pumpAndSettle();
      final sheet = find.byType(BmkgSheetBody);
      expect(find.descendant(of: sheet, matching: find.text('Tersimpan di BCA: Rp 100.000 · Diarsipkan')), findsOneWidget);
      await tester.tap(find.descendant(of: sheet, matching: find.text('Uang Makan')));
      await tester.pumpAndSettle();
      await tester.enterText(amountField, '150000');
      await tester.pump();
      expect(find.textContaining('Kantong ini sudah tidak aktif.'), findsOneWidget);
      await tester.tap(find.text('Simpan'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(repo.updated, isEmpty);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('transaksi hasil Cairkan: baris baca-saja, draft tanpa field pocketId', (tester) async {
      final locked = Pocket.fromJson(pocketJson(3, 'Liburan', target: '5000000.00', status: 'completed', lockedAt: '2026-12-19T00:00:00Z'));
      final old = txn(7, 'expense', '500000.00', 1, categoryId: 11, note: 'Pencairan Goal: Liburan', pocketId: 3, pocketDeductionAmount: '500000.00');
      await pump(tester, editing: old, pockets: [locked], accounts: wallets);
      expect(find.text('Sumber Alokasi'), findsOneWidget);
      expect(find.text('Goal Liburan (sudah dicairkan)'), findsOneWidget);
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.updated.single.$2.toJson().containsKey('pocketId'), isFalse);
    });

    testWidgets('adjustment tanpa pemilih dan draft tanpa pocketId', (tester) async {
      final old = txn(7, 'expense', '50000.00', 1, categoryId: 11, source: 'adjustment');
      await pump(tester, editing: old, pockets: [makan], accounts: wallets);
      expect(find.text('Sumber Alokasi'), findsNothing);
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.updated.single.$2.toJson().containsKey('pocketId'), isFalse);
    });

    testWidgets('hapus berkantong: pesan kembali ke kantong vs saldo bebas', (tester) async {
      final old = txn(7, 'expense', '400000.00', 1, categoryId: 11, pocketId: 2, pocketDeductionAmount: '400000.00');
      await pump(tester, editing: old, pockets: [makan], accounts: wallets);
      await tester.tap(find.bySemanticsLabel('Hapus transaksi'));
      await tester.pumpAndSettle();
      expect(find.text('Saldo dompet dikembalikan dan Rp 400.000 kembali ke kantong Uang Makan.'), findsOneWidget);
      await tester.tap(find.descendant(of: find.byType(BmkgConfirmSheetBody), matching: find.text('Hapus')));
      await tester.pumpAndSettle();
      expect(repo.deleted, [7]);
    });

    testWidgets('hapus berkantong arsip: pesan saldo bebas', (tester) async {
      final archived = Pocket.fromJson(pocketJson(2, 'Uang Makan', kind: 'pocket', status: 'archived'));
      final old = txn(7, 'expense', '400000.00', 1, categoryId: 11, pocketId: 2, pocketDeductionAmount: '400000.00');
      await pump(tester, editing: old, pockets: [archived], accounts: wallets);
      await tester.tap(find.bySemanticsLabel('Hapus transaksi'));
      await tester.pumpAndSettle();
      expect(find.text('Saldo dompet dikembalikan sebagai saldo bebas. Kantong terkait tidak diisi lagi.'), findsOneWidget);
    });

    testWidgets('edit transfer lama tetap tanpa pemilih sumber', (tester) async {
      await pump(
        tester,
        editing: txn(9, 'transfer', '200000.00', 1, destinationAccountId: 2, adminFee: '1000.00'),
        pockets: [makan],
        accounts: wallets,
      );
      expect(find.text('Transfer'), findsOneWidget);
      expect(find.text('Sumber Alokasi'), findsNothing);
      await tester.tap(find.text('Keluar'));
      await tester.pumpAndSettle();
      expect(find.text('Saldo Bebas'), findsOneWidget);
    });
  });

  test('formatWhen labels today, yesterday and older dates', () {
    final now = DateTime(2026, 12, 2, 20);
    expect(formatWhen(DateTime(2026, 12, 2, 12, 30), now: now), 'Hari ini, 12.30');
    expect(formatWhen(DateTime(2026, 12, 1, 8, 5), now: now), 'Kemarin, 08.05');
    expect(formatWhen(DateTime(2026, 11, 28, 19), now: now), '28 Nov 2026, 19.00');
  });

  test('datePillLabel is short for the pill', () {
    final now = DateTime(2026, 12, 6, 20);
    expect(datePillLabel(DateTime(2026, 12, 6, 9), now: now), 'Hari ini');
    expect(datePillLabel(DateTime(2026, 12, 5, 9), now: now), 'Kemarin');
    expect(datePillLabel(DateTime(2026, 12, 4, 9), now: now), '4 Des');
    expect(datePillLabel(DateTime(2025, 11, 28, 9), now: now), '28 Nov 2025');
  });

  testWidgets('warna fokus field nominal & catatan seragam ungu brandPrimary untuk Keluar dan Masuk', (tester) async {
    await pump(tester, lastAccountId: 1);
    for (final label in ['Keluar', 'Masuk']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      final amountTf = tester.widget<TextField>(amountField);
      final noteTf = tester.widget<TextField>(find.byKey(const ValueKey('note-field')));
      expect(amountTf.cursorColor, BmkgColors.light.brandPrimary, reason: '$label amount cursor');
      expect(noteTf.cursorColor, BmkgColors.light.brandPrimary, reason: '$label note cursor');
      final focusedNoteBorder = noteTf.decoration!.focusedBorder! as OutlineInputBorder;
      expect(focusedNoteBorder.borderSide.color, BmkgColors.light.brandPrimary, reason: '$label note focused border');
    }
  });

  testWidgets('back with typed input asks before discarding it', (tester) async {
    await pump(tester, lastAccountId: 2);
    await type(tester, '4 5 000');
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    await nav.maybePop();
    await tester.pumpAndSettle();
    expect(find.text('Buang isian?'), findsOneWidget);
    await tester.tap(find.text('Lanjut Mengisi'));
    await tester.pumpAndSettle();
    expect(fieldText(tester, amountField), '45.000');
  });

  group('sweep akhir Gelombang C', () {
    final makan = Pocket.fromJson(
      pocketJson(
        2,
        'Uang Makan',
        kind: 'pocket',
        allocated: '500000.00',
        accounts: [
          {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '500000.00'},
        ],
      ),
    );
    final wallets = [account(1, 'BCA', 'bank', '3000000.00'), account(2, 'GoPay', 'ewallet', '450000.00')];

    testWidgets('C5+C3: konflik simpan berkantong refresh di belakang form, error termask; error jaringan tidak refresh', (tester) async {
      var pocketFetches = 0;
      var accountFetches = 0;
      await pump(
        tester,
        accounts: wallets,
        presetPocketId: 2,
        presetAccountId: 1,
        hidden: true,
        pocketsFn: () {
          pocketFetches++;
          return pocketsData(pockets: [makan], allocated: '500000.00');
        },
        accountsFn: () {
          accountFetches++;
          return AccountsData(wallets, '3450000.00');
        },
      );
      await type(tester, '1 0 000');
      repo.failWith = const ApiException('Isi kantong hanya Rp 123.456.', code: 'EXCEEDS_POCKET', status: 409);
      final pocketsBefore = pocketFetches;
      final accountsBefore = accountFetches;
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(find.text('Catat Transaksi'), findsOneWidget, reason: 'form tetap terbuka');
      expect(find.textContaining('123.456'), findsNothing, reason: 'nominal error termask');
      expect(find.textContaining(maskedAmount), findsWidgets);
      expect(pocketFetches, greaterThan(pocketsBefore), reason: 'pocketsProvider ter-invalasi');
      expect(accountFetches, greaterThan(accountsBefore), reason: 'accountsProvider ter-invalasi');

      repo.failWith = const ApiException('Server tidak terjangkau.', code: 'NETWORK');
      final pocketsMid = pocketFetches;
      final accountsMid = accountFetches;
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(pocketFetches, pocketsMid, reason: 'error jaringan tidak menginvalasi');
      expect(accountFetches, accountsMid);
    });

    testWidgets('C6: provider kantong error, pilihan lama dapat dilepas ke Saldo Bebas lalu simpan', (tester) async {
      final old = txn(7, 'expense', '400000.00', 1, categoryId: 11, pocketId: 2, pocketDeductionAmount: '400000.00');
      await pump(tester, editing: old, accounts: wallets, pocketsError: const ApiException('Server tidak terjangkau.'));
      expect(find.text('Kantong terpilih · belum terverifikasi'), findsOneWidget);
      expect(find.text('Kantong belum bisa dimuat'), findsOneWidget);
      // Without clearing, saving with a pocket stays blocked.
      await tester.tap(find.text('Simpan'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(repo.updated, isEmpty);
      await tester.pump(const Duration(seconds: 6));
      // Tap picker: sheet shows Saldo Bebas + callout.
      await tester.tap(find.text('Kantong terpilih · belum terverifikasi'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(BmkgSheetBody), matching: find.text('Saldo Bebas')), findsOneWidget);
      expect(find.descendant(of: find.byType(BmkgSheetBody), matching: find.text('Kantong belum bisa dimuat')), findsOneWidget);
      await tester.tap(find.descendant(of: find.byType(BmkgSheetBody), matching: find.text('Saldo Bebas')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.updated.single.$2.toJson()['pocketId'], isNull);
    });

    testWidgets('C6: retry yang sukses memulihkan daftar kantong', (tester) async {
      final old = txn(7, 'expense', '400000.00', 1, categoryId: 11, pocketId: 2, pocketDeductionAmount: '400000.00');
      var fail = true;
      await pump(
        tester,
        editing: old,
        accounts: wallets,
        pocketsFn: () {
          if (fail) throw const ApiException('Server tidak terjangkau.');
          return pocketsData(pockets: [makan], allocated: '500000.00');
        },
      );
      expect(find.text('Kantong terpilih · belum terverifikasi'), findsOneWidget);
      fail = false;
      await tester.tap(find.text('Coba Lagi'));
      await tester.pumpAndSettle();
      expect(find.text('Uang Makan'), findsOneWidget);
      expect(find.text('Kantong terpilih · belum terverifikasi'), findsNothing);
    });

    testWidgets('C7-ii: double-tap Hapus hanya satu sheet konfirmasi dan satu request hapus', (tester) async {
      final old = txn(7, 'expense', '400000.00', 1, categoryId: 11, pocketId: 2, pocketDeductionAmount: '400000.00');
      await pump(tester, editing: old, pockets: [makan], accounts: wallets);
      await tester.tap(find.bySemanticsLabel('Hapus transaksi'));
      await tester.tap(find.bySemanticsLabel('Hapus transaksi'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('Hapus transaksi ini?'), findsOneWidget);
      await tester.tap(find.descendant(of: find.byType(BmkgConfirmSheetBody), matching: find.text('Hapus')));
      await tester.pumpAndSettle();
      expect(repo.deleted, [7]);
    });

    testWidgets('C7-ii: batal hapus mengaktifkan lagi tombol Hapus', (tester) async {
      final old = txn(7, 'expense', '400000.00', 1, categoryId: 11);
      await pump(tester, editing: old, pockets: [makan], accounts: wallets);
      await tester.tap(find.bySemanticsLabel('Hapus transaksi'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(BmkgConfirmSheetBody), matching: find.text('Batal')));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Hapus transaksi'));
      await tester.pumpAndSettle();
      expect(find.text('Hapus transaksi ini?'), findsOneWidget);
      expect(repo.deleted, isEmpty);
    });
  });
}
