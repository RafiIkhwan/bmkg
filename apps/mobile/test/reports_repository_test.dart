import 'dart:convert';
import 'dart:typed_data';

import 'package:bmkg/core/calendar.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/pockets/pockets_repository.dart';
import 'package:bmkg/features/reports/reports_repository.dart';
import 'package:bmkg/features/transactions/transactions_repository.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class CaptureAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    if (options.path.endsWith('export.csv')) {
      return ResponseBody.fromBytes(
        utf8.encode('tanggal,tipe\n'),
        200,
        headers: {
          'content-type': ['text/csv'],
        },
      );
    }
    final body = options.path.endsWith('/trend')
        ? {
            'period': {'from': '2026-01-01', 'to': '2026-12-31'},
            'granularity': 'month',
            'total': '100000.00',
            'topCategories': [
              {'categoryId': -1, 'name': 'Lainnya', 'icon': 'lainnya', 'amount': '100000.00'},
            ],
            'buckets': [
              {
                'key': '2026-01',
                'label': 'Jan',
                'rangeLabel': 'Jan 2026',
                'total': '100000.00',
                'segments': [
                  {'categoryId': -1, 'name': 'Lainnya', 'icon': 'lainnya', 'amount': '100000.00'},
                ],
              },
            ],
          }
        : {
            'period': {'from': '2026-01-01', 'to': '2026-12-31'},
            'income': '0.00',
            'expense': '100000.00',
            'netSurplus': '-100000.00',
            'categories': <Object>[],
          };
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        'content-type': ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late CaptureAdapter adapter;
  late ReportsRepository repo;

  setUp(() {
    adapter = CaptureAdapter();
    repo = ReportsRepository(Dio()..httpClientAdapter = adapter);
  });

  test('trend non-custom mengirim period saja tanpa from/to; custom membawa from/to', () async {
    final year = await repo.fetchTrend(const ReportRange(ReportPeriod.year));
    expect(adapter.requests.last.path, '/reports/trend');
    expect(adapter.requests.last.queryParameters, {'period': 'year'});
    expect(year.buckets.single.label, 'Jan');
    expect(year.topCategories.single.categoryId, -1);
    expect(year.requested, const ReportRange(ReportPeriod.year));

    await repo.fetchTrend(ReportRange(ReportPeriod.custom, from: DateTime(2026, 3, 1), to: DateTime(2026, 3, 31)));
    expect(adapter.requests.last.queryParameters, {'period': 'custom', 'from': '2026-03-01', 'to': '2026-03-31'});
  });

  test('cashflow year memakai period=year', () async {
    await repo.fetchCashflow(const ReportRange(ReportPeriod.year));
    expect(adapter.requests.last.queryParameters, {'period': 'year'});
  });

  test('export meneruskan filter aktif lengkap dengan q ter-trim', () async {
    final bytes = await repo.exportCsv(
      const ReportRange(ReportPeriod.year),
      filter: const HistoryFilter(q: '  kopi  ', type: TxType.expense, categoryId: 10, accountId: 2),
    );
    expect(utf8.decode(bytes), contains('tanggal'));
    final q = adapter.requests.last.queryParameters;
    expect(q['type'], 'expense');
    expect(q['category_id'], 10);
    expect(q['account_id'], 2);
    expect(q['q'], 'kopi');
    expect(q['start_date'], endsWith('-01-01'));
    expect(q['end_date'], endsWith('-12-31'));
  });

  group('model backend A', () {
    test('Pocket membaca monthlyTarget/lockedAt/accounts/estimate basis', () {
      final p = Pocket.fromJson({
        'id': 7,
        'name': 'Dana Makan & Kos',
        'kind': 'pocket',
        'allocatedAmount': '1250000.00',
        'targetAmount': null,
        'monthlyTarget': '500000.00',
        'targetDate': null,
        'isPriority': false,
        'status': 'archived',
        'lockedAt': '2026-12-01T00:00:00.000Z',
        'accounts': [
          {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '1000000.00'},
          {'accountId': 2, 'accountName': 'GoPay', 'allocatedAmount': '250000.00'},
        ],
        'estimate': {'status': 'estimated', 'basis': 'monthlyTarget', 'months': 3, 'reachMonth': '2027-03', 'requiredMonthly': null, 'exceedsSurplus': true},
      });
      expect(p.monthlyTarget, '500000.00');
      expect(p.lockedAt, isNotNull);
      expect(p.accounts.map((a) => a.accountName), ['BCA', 'GoPay']);
      expect(p.estimate!.basis, 'monthlyTarget');
      expect(p.estimate!.exceedsSurplus, isTrue);
      expect(p.status, PocketStatus.archived);
    });

    test('Pocket fixture lama tanpa field baru tetap terparse', () {
      final p = Pocket.fromJson({
        'id': 1,
        'name': 'Lama',
        'kind': 'goal',
        'allocatedAmount': '0.00',
        'targetAmount': '100.00',
        'targetDate': null,
        'isPriority': true,
        'status': 'active',
        'estimate': null,
      });
      expect(p.monthlyTarget, isNull);
      expect(p.lockedAt, isNull);
      expect(p.accounts, isEmpty);
    });

    test('Account membaca alokasi dan pockets; fixture lama default 0.00/[]', () {
      final a = Account.fromJson({
        'id': 1,
        'name': 'BCA',
        'type': 'bank',
        'balance': '3100000.00',
        'allocatedAmount': '2000000.00',
        'unallocatedAmount': '1100000.00',
        'pockets': [
          {'id': 7, 'name': 'Dana Makan & Kos', 'kind': 'pocket', 'allocatedAmount': '1250000.00'},
        ],
        'isArchived': false,
      });
      expect(a.allocatedAmount, '2000000.00');
      expect(a.unallocatedAmount, '1100000.00');
      expect(a.pockets.single.name, 'Dana Makan & Kos');

      final old = Account.fromJson({'id': 2, 'name': 'Tunai', 'type': 'cash', 'balance': '0.00', 'isArchived': false});
      expect(old.allocatedAmount, '0.00');
      expect(old.unallocatedAmount, '0.00');
      expect(old.pockets, isEmpty);
    });
  });
}
