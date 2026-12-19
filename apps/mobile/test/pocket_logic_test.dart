import 'dart:convert';
import 'dart:typed_data';

import 'package:bmkg/features/pockets/pocket_logic.dart';
import 'package:bmkg/features/pockets/pockets_repository.dart';
import 'package:bmkg/features/transactions/transactions_repository.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

class CaptureAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  Object Function(RequestOptions) respond = (_) => <String, dynamic>{};

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode(respond(options)),
      options.method == 'POST' && options.path == '/pockets' ? 201 : 200,
      headers: {
        'content-type': ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('categoryForPocket', () {
    final categories = [
      ...testCategories,
      category(30, 'Transportasi', 'expense', icon: 'transportasi'),
      category(31, 'Hobi Saya', 'expense', icon: 'lainnya'),
      category(32, 'Lainnya', 'expense', icon: 'lainnya'),
      category(33, 'Kesehatan', 'expense', icon: 'kesehatan', archived: true),
    ];

    test('nama, petunjuk, dan singkatan kategori dipilih tanpa peka kapital', () {
      expect(categoryForPocket('Uang Makan Bulanan', categories)?.id, 10);
      expect(categoryForPocket('TRANSPORT', categories)?.id, 30);
      expect(categoryForPocket('Anggaran Hobi Saya', categories)?.id, 31);
    });

    test('kategori arsip, pemasukan, dan biaya admin tidak dipakai', () {
      expect(categoryForPocket('Kesehatan', categories)?.id, isNot(33));
      expect(categoryForPocket('Uang Saku', categories)?.id, isNot(20));
      expect(categoryForPocket('Biaya Admin', categories)?.id, isNot(12));
      expect(categoryForPocket('Belanja', const []), isNull);
    });
  });

  group('splitAllocation', () {
    test('sequential fill, cap 0 skipped, total over caps capped', () {
      expect(splitAllocation(100000, [30000, 0, 50000, 90000]), [30000, 0, 50000, 20000]);
      expect(splitAllocation(999999, [100, 200]), [100, 200]);
      expect(splitAllocation(0, [100]), [0]);
      expect(splitAllocation(500, [-100, 300]), [0, 300]);
    });
  });

  group('autoTargetDate', () {
    test('remaining zero is today, ceil in cents', () {
      final today = DateTime(2026, 12, 19);
      expect(autoTargetDate(targetCents: 100, allocatedCents: 100, monthlyCents: 50, today: today).months, 0);
      expect(autoTargetDate(targetCents: 100, allocatedCents: 100, monthlyCents: 50, today: today).date, today);
      expect(autoTargetDate(targetCents: 101, allocatedCents: 0, monthlyCents: 50, today: today).months, 3);
    });

    test('clamp 31 Jan to Feb leap and non-leap without drift', () {
      expect(addMonthsClamped(DateTime(2028, 1, 31), 1), DateTime(2028, 2, 29));
      expect(addMonthsClamped(DateTime(2027, 1, 31), 1), DateTime(2027, 2, 28));
      expect(addMonthsClamped(DateTime(2027, 1, 31), 2), DateTime(2027, 3, 31));
      expect(addMonthsClamped(DateTime(2026, 12, 19), 12), DateTime(2027, 12, 19));
    });

    test('over 1200 months is tooSmall', () {
      final r = autoTargetDate(targetCents: 120100, allocatedCents: 0, monthlyCents: 100, today: DateTime(2026, 12, 19));
      expect(r.tooSmall, isTrue);
      expect(r.date, isNull);
      expect(autoTargetDate(targetCents: 120000, allocatedCents: 0, monthlyCents: 100, today: DateTime(2026, 12, 19)).tooSmall, isFalse);
    });
  });

  group('requiredMonthlyCents', () {
    final today = DateTime(2026, 12, 19);
    test('monthlyTarget wins', () {
      expect(requiredMonthlyCents(remainingCents: 90000000, monthlyTargetCents: 50000000, today: today), 50000000);
    });
    test('manual date divides and rounds up to whole Rupiah', () {
      // Rp 1.000.001 over 2 months -> Rp 500.001/bln.
      expect(requiredMonthlyCents(remainingCents: 100000100, targetDate: DateTime(2027, 2, 1), today: today), 50000100);
    });
    test('past date needs it all in one month; no date or no remaining is null', () {
      expect(requiredMonthlyCents(remainingCents: 50000000, targetDate: DateTime(2026, 1, 1), today: today), 50000000);
      expect(requiredMonthlyCents(remainingCents: 50000000, today: today), isNull);
      expect(requiredMonthlyCents(remainingCents: 0, targetDate: DateTime(2027, 1, 1), today: today), isNull);
    });
  });

  group('estimateText 3 conditions', () {
    GoalEstimate est(Map<String, dynamic> j) => GoalEstimate.fromJson(j);
    test('monthlyTarget estimated', () {
      expect(estimateText(est(estimate('estimated', months: 8, reachMonth: '2027-08', basis: 'monthlyTarget'))), 'Estimasi tercapai Agu 2027');
    });
    test('targetDate months 0 and >=1', () {
      expect(estimateText(est(estimate('estimated', months: 0, reachMonth: '2026-12', basis: 'targetDate'))), 'Target tercapai bulan ini');
      expect(estimateText(est(estimate('estimated', months: 5, reachMonth: '2027-05', basis: 'targetDate'))), 'Target tercapai 5 bulan lagi');
    });
    test('reached, noData and null show nothing; insufficient warns', () {
      expect(estimateText(null), isNull);
      expect(estimateText(est(estimate('reached', months: 0, basis: 'monthlyTarget'))), isNull);
      expect(estimateText(est(estimate('no_data'))), isNull);
      expect(
        estimateText(est(estimate('insufficient', basis: 'monthlyTarget'))),
        'Target per Bulan terlalu kecil untuk memperkirakan tanggal tercapai. Naikkan Target per Bulan.',
      );
    });
  });

  group('grouping', () {
    test('legacy completed pocket stays in Kantong Aktif; badges count sub-tabs', () {
      final all = [
        Pocket.fromJson(pocketJson(1, 'A', kind: 'pocket')),
        Pocket.fromJson(pocketJson(2, 'B', kind: 'pocket', status: 'completed')),
        Pocket.fromJson(pocketJson(3, 'C', kind: 'pocket', status: 'archived')),
        Pocket.fromJson(pocketJson(4, 'D', status: 'completed')),
        Pocket.fromJson(pocketJson(5, 'E', status: 'archived')),
        Pocket.fromJson(pocketJson(6, 'F')),
      ];
      expect(pocketsFor(all, PocketTab.pocket, PocketSubTab.active).map((p) => p.id), [1, 2]);
      expect(badgeCountFor(all, PocketTab.pocket, PocketSubTab.archived), 1);
      expect(badgeCountFor(all, PocketTab.goal, PocketSubTab.completed), 1);
      expect(badgeCountFor(all, PocketTab.goal, PocketSubTab.archived), 1);
      expect(pocketsFor(all, PocketTab.goal, PocketSubTab.active).map((p) => p.id), [6]);
    });
  });

  group('models', () {
    test('summary reads surplus and tolerates absence', () {
      final withSurplus = pocketsData(monthlySurplus: '860000.00', surplusSource: 'average').summary;
      expect(withSurplus.monthlySurplus, '860000.00');
      expect(withSurplus.surplusSource, 'average');
      final legacy = PocketsSummary.fromJson({'totalBalance': '1.00', 'allocated': '0.00', 'freeBalance': '1.00'});
      expect(legacy.monthlySurplus, isNull);
      expect(legacy.surplusSource, isNull);
    });

    test('allocation history reads id/note and tolerates absence', () {
      final a = PocketAllocation.fromJson({'id': 9, 'direction': 'withdraw', 'amount': '10.00', 'note': 'Buat kopi', 'createdAt': '2026-12-01T00:00:00Z'});
      expect((a.id, a.note), (9, 'Buat kopi'));
      final legacy = PocketAllocation.fromJson({'direction': 'allocate', 'amount': '10.00', 'createdAt': '2026-12-01T00:00:00Z'});
      expect((legacy.id, legacy.note), (0, null));
    });

    test('pocket getters: locked, ownAccounts, allocationFor', () {
      final p = Pocket.fromJson(
        pocketJson(
          1,
          'Liburan',
          lockedAt: '2026-12-19T00:00:00Z',
          accounts: [
            {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '100.00'},
            {'accountId': -1, 'accountName': 'Dompet tidak tersedia', 'allocatedAmount': '50.00'},
          ],
        ),
      );
      expect(p.isLocked, isTrue);
      expect(p.ownAccounts.map((a) => a.accountId), [1]);
      expect(p.allocationFor(1), '100.00');
      expect(p.allocationFor(99), '0.00');
    });

    test('txn reads pocket fields and tolerates absence', () {
      final t = txn(1, 'expense', '100.00', 1, pocketId: 7, pocketDeductionAmount: '40.00');
      expect((t.pocketId, t.pocketDeductionAmount), (7, '40.00'));
      final legacy = Txn.fromJson({'id': 2, 'type': 'expense', 'amount': '100.00', 'adminFee': '0.00', 'accountId': 1, 'transactedAt': '2026-12-01T00:00:00Z'});
      expect((legacy.pocketId, legacy.pocketDeductionAmount), (null, '0.00'));
    });

    test('TxnDraft pocketId three states', () {
      TxnDraft draft({int? pocketId, bool include = true}) =>
          TxnDraft(type: TxType.expense, amount: '100', accountId: 1, transactedAt: DateTime(2026), pocketId: pocketId, includePocketId: include);
      expect(draft(pocketId: 7).toJson()['pocketId'], 7);
      expect(draft().toJson().containsKey('pocketId'), isTrue);
      expect(draft().toJson()['pocketId'], isNull);
      expect(draft(pocketId: 7, include: false).toJson().containsKey('pocketId'), isFalse);
    });
  });

  group('repository bodies', () {
    late CaptureAdapter adapter;
    late PocketsRepository repo;
    setUp(() {
      adapter = CaptureAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'http://test'))..httpClientAdapter = adapter;
      repo = PocketsRepository(dio);
      adapter.respond = (o) => switch (o.path) {
        '/pockets/1/allocations' => {
          'allocatedAmount': '500000.00',
          'accounts': [
            {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '500000.00'},
          ],
        },
        '/pockets/1/cash-out' => {
          'pocket': pocketJson(1, 'Liburan', status: 'completed', lockedAt: '2026-12-19T00:00:00Z'),
          'createdTransactionIds': [11, 12],
        },
        _ => {'pocket': pocketJson(1, 'Liburan', target: '8000000.00')},
      };
    });

    test('create sends exact body with allocations', () async {
      await repo.create(
        name: 'Liburan',
        kind: PocketKind.goal,
        targetAmount: '8000000',
        monthlyTarget: '500000',
        targetDate: DateTime(2027, 12, 19),
        isPriority: true,
        allocations: [(accountId: 1, amount: '300000'), (accountId: 2, amount: '200000')],
      );
      final req = adapter.requests.single;
      expect(req.method, 'POST');
      expect(req.data, {
        'name': 'Liburan',
        'kind': 'goal',
        'targetAmount': '8000000',
        'monthlyTarget': '500000',
        'targetDate': '2027-12-19',
        'isPriority': true,
        'allocations': [
          {'accountId': 1, 'amount': '300000'},
          {'accountId': 2, 'amount': '200000'},
        ],
      });
    });

    test('create pocket without allocation omits allocations and nulls goal fields', () async {
      await repo.create(name: 'Makan', kind: PocketKind.pocket);
      expect(adapter.requests.single.data, {
        'name': 'Makan',
        'kind': 'pocket',
        'targetAmount': null,
        'monthlyTarget': null,
        'targetDate': null,
        'isPriority': false,
      });
    });

    test('update never sends kind, sends explicit nulls and changed rows only', () async {
      await repo.update(
        1,
        name: 'Liburan Keluarga',
        kind: PocketKind.goal,
        targetAmount: '8000000',
        monthlyTarget: null,
        targetDate: DateTime(2027, 12, 19),
        allocations: [(accountId: 2, amount: '0')],
      );
      final data = adapter.requests.single.data as Map;
      expect(data.containsKey('kind'), isFalse);
      expect(data['monthlyTarget'], isNull);
      expect(data['allocations'], [
        {'accountId': 2, 'amount': '0'},
      ]);
    });

    test('move sends explicit allocations + note and returns rows', () async {
      final result = await repo.move(1, allocate: true, allocations: [(accountId: 1, amount: '100000')], note: 'Gajian');
      expect(adapter.requests.single.data, {
        'direction': 'allocate',
        'allocations': [
          {'accountId': 1, 'amount': '100000'},
        ],
        'note': 'Gajian',
      });
      expect(result.allocatedAmount, '500000.00');
      expect(result.accounts.single.accountName, 'BCA');
    });

    test('cashOut sends category/note and returns transaction ids', () async {
      final result = await repo.cashOut(1, categoryId: 11, note: 'Pencairan Goal: Liburan');
      expect(adapter.requests.single.data, {'categoryId': 11, 'note': 'Pencairan Goal: Liburan'});
      expect(result.createdTransactionIds, [11, 12]);
      expect(result.pocket.isLocked, isTrue);
    });

    test('setStatus sends status only and returns pocket', () async {
      final pocket = await repo.setStatus(1, PocketStatus.archived);
      expect(adapter.requests.single.data, {'status': 'archived'});
      expect(pocket.id, 1);
    });
  });
}
