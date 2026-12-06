import 'package:bmkg/core/api.dart';
import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/design_system/controls.dart';
import 'package:bmkg/design_system/inputs.dart';
import 'package:bmkg/design_system/sheets.dart';
import 'package:bmkg/design_system/tokens.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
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
  Object? failWith;

  @override
  Future<void> create(TxnDraft draft) async {
    if (failWith != null) throw failWith!;
    created.add(draft);
  }

  @override
  Future<void> update(int id, TxnDraft draft) async => updated.add((id, draft));
}

void main() {
  late FakeRepo repo;

  // Figma SCR-03: Aman Dipakai Rp 2.350.000, Laptop Baru reached Agu 2027 at Rp 860.000/bln.
  final figmaSummary = dashboard(total: '4850000.00', allocated: '2500000.00', free: '2350000.00', priorityGoal: laptopJson, monthlySurplus: '860000.00');
  final amountField = find.byKey(const ValueKey('amount-field'));
  final feeField = find.byKey(const ValueKey('fee-field'));
  String fieldText(WidgetTester tester, Finder f) => tester.widget<TextField>(f).controller!.text;
  // Chip cepat tampil hanya saat keyboard angka terbuka (nominal / biaya admin fokus).
  final presetChip = find.text('+50rb');

  Future<void> pump(WidgetTester tester, {Txn? editing, int? lastAccountId, bool hidden = false, DashboardData? summary, List<Category>? categories, TxType? initialType}) async {
    repo = FakeRepo();
    // 360 x 800 dp: SCR-03 harus muat tanpa scroll paksa.
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyPrefsProvider.overrideWithValue(PrivacyPrefs(hideBalance: hidden)),
          transactionsRepositoryProvider.overrideWithValue(repo),
          dashboardProvider.overrideWith((ref) => summary ?? dashboard()),
          accountsProvider.overrideWith((ref) => AccountsData(testAccounts, '3450000.00')),
          categoriesProvider.overrideWith((ref) => categories ?? testCategories),
        ],
        child: MaterialApp(
          home: TransactionFormScreen(editing: editing, lastAccountId: lastAccountId, initialType: initialType),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Mengetik di keyboard bawaan: tiap token menambah digit ke field yang sedang fokus (biaya admin bila fokus, selain itu nominal);
  /// `⌫` menghapus satu digit.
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
      expect(tester.widget<TextField>(find.byKey(const ValueKey('note-field'))).keyboardType, TextInputType.text); // Catatan: keyboard teks
      expect(presetChip, findsOneWidget);
      expect(find.textContaining('Mengisi'), findsNothing);
    });

    testWidgets('the whole form fits 360x800 without scrolling and Simpan has no background', (tester) async {
      await pump(tester, lastAccountId: 2);
      final scroll = tester.getRect(find.byType(SingleChildScrollView));
      final lastChild = tester.getRect(find.byType(BmkgDatePill));
      expect(lastChild.bottom, lessThanOrEqualTo(scroll.bottom));
      for (final i in [0, 1]) {
        expect(tester.getSize(selector(i)).height, 52);
      }
      // Tombol Simpan berada langsung di bawah area scroll tanpa Container berlatar.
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
    testWidgets('Catatan keeps presets visible below Nominal, Transfer switches to fee presets', (tester) async {
      await pump(tester, lastAccountId: 2);
      expect(presetChip, findsOneWidget);
      await tester.tap(noteField);
      await tester.pumpAndSettle();
      expect(presetChip, findsOneWidget);
      expect(find.text('Simpan'), findsOneWidget); // CTA stays
      await tester.tap(find.text('Transfer'));
      await tester.pumpAndSettle();
      expect(presetChip, findsNothing);
      expect(find.widgetWithText(BmkgPillChip, '2.500'), findsOneWidget);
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

    testWidgets('Transfer: Biaya admin is a number field with Gratis / 2.500 / 6.500 chips', (tester) async {
      await pump(tester, lastAccountId: 1, summary: figmaSummary);
      await tester.tap(find.text('Transfer'));
      await tester.pumpAndSettle();
      await type(tester, '2 0 0 000');
      await tester.tap(feeField);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(feeField).keyboardType, TextInputType.number);
      for (final chip in ['Gratis', '2.500', '6.500']) {
        expect(find.text(chip), findsWidgets);
      }
      await tester.tap(find.widgetWithText(BmkgPillChip, '2.500'));
      await tester.pump();
      expect(fieldText(tester, feeField), '2.500');
      expect(find.text('Sisa Aman Dipakai Rp 2.347.500'), findsOneWidget);
      await tester.tap(find.widgetWithText(BmkgPillChip, 'Gratis'));
      await tester.pump();
      expect(fieldText(tester, feeField), isEmpty);
      expect(presetChip, findsNothing); // chip biaya admin, bukan chip nominal
      expect(find.widgetWithText(BmkgPillChip, '2.500'), findsOneWidget);
    });
  });

  group('auto-category', () {
    final withLainnya = [...testCategories, category(13, 'Lainnya', 'expense', icon: 'lainnya'), category(21, 'Lainnya', 'income', icon: 'lainnya')];

    testWidgets('typing Catatan picks the category automatically and saves it', (tester) async {
      await pump(tester, lastAccountId: 2, categories: withLainnya);
      expect(find.text('Kategori · Auto'), findsOneWidget);
      expect(find.text('Lainnya'), findsOneWidget); // fallback sebelum ada catatan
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

    testWidgets('transfer counts only the admin fee; income shows nothing', (tester) async {
      await pump(tester, lastAccountId: 1, summary: figmaSummary);
      await tester.tap(find.text('Transfer'));
      await tester.pumpAndSettle();
      await type(tester, '2 0 0 000');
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

  group('transfer', () {
    testWidgets('needs a different destination and sends the admin fee', (tester) async {
      await pump(tester, lastAccountId: 1);
      await tester.tap(find.text('Transfer'));
      await tester.pumpAndSettle();
      expect(find.text('Simpan Transfer'), findsOneWidget);
      await type(tester, '2 0 0 000');
      await tester.tap(feeField);
      await tester.pumpAndSettle();
      await type(tester, '1 000');
      expect(fieldText(tester, feeField), '1.000');

      await choose(tester, selector(1), 'BCA'); // tujuan sama dengan asal
      await tester.tap(find.text('Simpan Transfer'));
      await tester.pumpAndSettle();
      expect(find.text('Harus beda dari dompet asal.'), findsOneWidget);
      expect(repo.created, isEmpty);

      await choose(tester, selector(1), 'GoPay');
      await tester.tap(find.text('Simpan Transfer'));
      await tester.pumpAndSettle();
      final json = repo.created.single.toJson();
      expect(json, containsPair('type', 'transfer'));
      expect(json, containsPair('accountId', 1));
      expect(json, containsPair('destinationAccountId', 2));
      expect(json, containsPair('adminFee', '1000'));
      expect(json['categoryId'], isNull);
    });

    testWidgets('Quick Action can open straight on Transfer', (tester) async {
      await pump(tester, lastAccountId: 1, initialType: TxType.transfer);
      expect(find.text('Simpan Transfer'), findsOneWidget);
      expect(find.text('Ke'), findsOneWidget);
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
      expect(find.text('Kategori · Auto'), findsNothing); // pilihan lama tidak ditimpa mesin otomatis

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

  testWidgets('warna fokus field nominal & catatan seragam ungu brandPrimary untuk Keluar, Masuk, dan Transfer', (tester) async {
    await pump(tester, lastAccountId: 1);
    for (final label in ['Keluar', 'Masuk', 'Transfer']) {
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
}
