import 'dart:async';

import 'package:bmkg/core/auto_category.dart';
import 'package:bmkg/core/deep_links.dart';
import 'package:bmkg/core/error_mapper.dart';
import 'package:bmkg/core/theme_mode.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

const token = 'AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-aBcDe'; // 43 karakter base64url
final req = RequestOptions(path: '/x');

DioException http(int status, {Object? data, Map<String, List<String>>? headers}) => DioException(
  requestOptions: req,
  response: Response(requestOptions: req, statusCode: status, data: data, headers: Headers.fromMap(headers ?? {})),
);

void main() {
  group('error mapper: [apa yang terjadi] + [penyebab] + [langkah solusi]', () {
    test('kontrak API dibawa utuh: kode, judul, field, actionHint, details', () {
      final e = ApiException.from(
        http(
          400,
          data: {
            'error': {
              'code': 'EXCEEDS_FREE_BALANCE',
              'title': 'Saldo Aman Dipakai tidak cukup',
              'message': 'Sisa Aman Dipakai hanya Rp 350.000.',
              'field': 'amount',
              'actionHint': 'Maks',
              'details': [
                {'field': 'amount', 'message': 'Maksimal Rp 350.000 dari saldo Aman Dipakai.'},
              ],
            },
          },
        ),
      );
      expect((e.status, e.code, e.displayTitle, e.field, e.actionHint), (400, 'EXCEEDS_FREE_BALANCE', 'Saldo Aman Dipakai tidak cukup', 'amount', 'Maks'));
      expect(e.messageFor('amount'), 'Maksimal Rp 350.000 dari saldo Aman Dipakai.');
      expect(e.messageFor('note'), isNull);
      expect(e.isNetwork, isFalse);
    });

    test('galat lama tanpa judul tetap terbaca (kompatibel mundur)', () {
      final e = ApiException.from(
        http(
          409,
          data: {
            'error': {'code': 'IN_USE', 'message': 'Dipakai'},
          },
        ),
      );
      expect((e.status, e.code, e.message, e.title, e.displayTitle), (409, 'IN_USE', 'Dipakai', null, 'Ada yang perlu diperbaiki'));
    });

    test('offline, timeout, 502/503/504, 429, dan jawaban non-JSON punya judul dan langkah solusi', () {
      final offline = ApiException.from(DioException.connectionError(requestOptions: req, reason: 'x'));
      expect((offline.code, offline.displayTitle, offline.actionHint, offline.isNetwork, offline.isRetryable), ('OFFLINE', 'Tidak ada koneksi internet', 'Coba Lagi', true, true));
      expect(offline.message, contains('Isianmu tetap aman'));

      for (final type in [DioExceptionType.connectionTimeout, DioExceptionType.sendTimeout, DioExceptionType.receiveTimeout]) {
        final t = ApiException.from(DioException(requestOptions: req, type: type));
        expect((t.code, t.displayTitle, t.actionHint), ('TIMEOUT', 'Koneksi terlalu lambat', 'Kirim Ulang'));
        expect(t.message, contains('15 detik'));
      }

      for (final s in [502, 503, 504]) {
        final b = ApiException.from(http(s, data: '<html>Bad Gateway</html>'));
        expect((b.code, b.displayTitle, b.status, b.isRetryable), ('SERVER_BUSY', 'Server sedang sibuk', s, true));
      }

      final limited = ApiException.from(
        http(
          429,
          data: 'Too Many Requests',
          headers: {
            'retry-after': ['90'],
          },
        ),
      );
      expect((limited.code, limited.displayTitle, limited.retryAfter), ('RATE_LIMITED', 'Terlalu banyak percobaan', const Duration(seconds: 90)));
      expect(ApiException.from(http(429, data: '')).retryAfter, const Duration(minutes: 1));

      final odd = ApiException.from(http(500, data: 'oops'));
      expect((odd.code, odd.displayTitle), ('HTTP', 'Server bermasalah'));
      expect(odd.message, contains('kode 500'));
      expect(odd.message, isNot('Terjadi kesalahan pada server.'));
    });

    test('429 dari server memakai pesan server dan membawa Retry-After', () {
      final e = ApiException.from(
        http(
          429,
          headers: {
            'retry-after': ['45'],
          },
          data: {
            'error': {'code': 'RATE_LIMITED', 'title': 'Terlalu banyak percobaan', 'message': 'Tunggu 1 menit.'},
          },
        ),
      );
      expect((e.code, e.retryAfter), ('RATE_LIMITED', const Duration(seconds: 45)));
    });

    test('ApiException yang sudah matang dilewatkan, kesalahan lain jadi jaringan', () {
      const original = ApiException('x', code: 'A');
      expect(identical(ApiException.from(original), original), isTrue);
      final other = ApiException.from(StateError('boom'));
      expect((other.code, other.isNetwork), ('NETWORK', true));
    });
  });

  group('deep link Magic Link', () {
    test('mengenali App Link https dan skema bmkg://', () {
      expect(parseDeepLink(Uri.parse('https://bmkg.example.com/invite/$token')), isA<InviteLink>().having((l) => l.token, 'token', token));
      expect(parseDeepLink(Uri.parse('https://bmkg.example.com/reset-password/$token')), isA<ResetPasswordLink>());
      expect(parseDeepLink(Uri.parse('bmkg://invite/$token')), isA<InviteLink>());
      expect(parseDeepLink(Uri.parse('bmkg://reset-password/$token')), isA<ResetPasswordLink>());
    });

    test('menolak yang bukan milik kita tanpa melempar', () {
      for (final s in [
        'https://bmkg.example.com/invite/pendek',
        'https://bmkg.example.com/invite/$token/ekstra',
        'https://bmkg.example.com/lain/$token',
        'ftp://bmkg.example.com/invite/$token',
        'bmkg://invite',
        'bmkg://login/$token',
        'bmkg://invite/<script>alert(1)</script>',
        'mailto:a@b.c',
      ]) {
        expect(parseDeepLink(Uri.parse(s)), isNull, reason: s);
      }
    });

    test('PendingDeepLink menyimpan link awal dan link berikutnya sampai dikonsumsi', () async {
      final source = _FakeSource(first: Uri.parse('bmkg://invite/$token'));
      final container = ProviderContainer(overrides: [deepLinkSourceProvider.overrideWithValue(source)]);
      addTearDown(container.dispose);
      container.listen(pendingDeepLinkProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);
      expect(container.read(pendingDeepLinkProvider), isA<InviteLink>());

      container.read(pendingDeepLinkProvider.notifier).consume();
      expect(container.read(pendingDeepLinkProvider), isNull);

      source.push(Uri.parse('https://bmkg.example.com/reset-password/$token'));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(pendingDeepLinkProvider), isA<ResetPasswordLink>());
      source.push(Uri.parse('https://bmkg.example.com/sampah'));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(pendingDeepLinkProvider), isA<ResetPasswordLink>()); // link tak dikenal tidak menimpa
    });
  });

  group('Auto-Category Engine (klien)', () {
    final cats = [
      category(1, 'Makan & Minum', 'expense', icon: 'makan'),
      category(2, 'Transportasi', 'expense', icon: 'transportasi'),
      category(3, 'Kos & Tagihan', 'expense', icon: 'kos'),
      category(4, 'Belanja', 'expense', icon: 'belanja'),
      category(5, 'Lainnya', 'expense'),
      category(6, 'Uang Saku', 'income', icon: 'uang-saku'),
      category(7, 'Gaji & Freelance', 'income', icon: 'gaji'),
      category(8, 'Cashback & Refund', 'income', icon: 'cashback'),
      category(9, 'Lainnya', 'income'),
    ];

    test('kata kunci catatan memilih kategori; tidak cocok = Lainnya; urutan ShopeeFood sebelum Shopee', () {
      expect(autoCategoryFor(CategoryType.expense, 'nasi padang', cats)!.id, 1);
      expect(autoCategoryFor(CategoryType.expense, 'Gojek ke kampus', cats)!.id, 2);
      expect(autoCategoryFor(CategoryType.expense, 'bayar wifi', cats)!.id, 3);
      expect(autoCategoryFor(CategoryType.expense, 'ShopeeFood', cats)!.id, 1);
      expect(autoCategoryFor(CategoryType.expense, 'Shopee', cats)!.id, 4);
      expect(autoCategoryFor(CategoryType.expense, 'sesuatu yang aneh', cats)!.id, 5);
      expect(autoCategoryFor(CategoryType.expense, '', cats)!.id, 5);
      expect(autoCategoryFor(CategoryType.expense, null, cats)!.id, 5);
      expect(autoCategoryFor(CategoryType.income, 'cashback ShopeePay', cats)!.id, 8);
      expect(autoCategoryFor(CategoryType.income, 'gaji Mei', cats)!.id, 7);
      expect(autoCategoryFor(CategoryType.income, 'dikasih', cats)!.id, 9);
    });

    test('kategori terarsip dilewati dan daftar kosong tidak melempar', () {
      final withArchived = [category(1, 'Makan & Minum', 'expense', icon: 'makan', archived: true), category(5, 'Lainnya', 'expense')];
      expect(autoCategoryFor(CategoryType.expense, 'nasi', withArchived)!.id, 5);
      expect(autoCategoryFor(CategoryType.expense, 'nasi', const []), isNull);
    });
  });

  group('tema Terang / Gelap / Sistem', () {
    test('default Sistem; pilihan berlaku langsung dan tersimpan', () async {
      final saved = <ThemeMode>[];
      final prefs = _RecordingPrefs(saved);
      final container = ProviderContainer(overrides: [themePrefsProvider.overrideWithValue(prefs)]);
      addTearDown(container.dispose);
      expect(container.read(themeModeProvider), ThemeMode.system);
      container.read(themeModeProvider.notifier).set(ThemeMode.dark);
      expect(container.read(themeModeProvider), ThemeMode.dark);
      container.read(themeModeProvider.notifier).set(ThemeMode.dark); // tidak berubah: tidak menyimpan ulang
      container.read(themeModeProvider.notifier).set(ThemeMode.light);
      await Future<void>.delayed(Duration.zero);
      expect(saved, [ThemeMode.dark, ThemeMode.light]);
    });

    test('label bahasa Indonesia', () {
      expect([ThemeMode.light, ThemeMode.dark, ThemeMode.system].map(themeModeLabel), ['Terang', 'Gelap', 'Sistem']);
    });
  });
}

class _FakeSource implements DeepLinkSource {
  _FakeSource({this.first});
  final Uri? first;
  final _ctl = StreamController<Uri>.broadcast();

  void push(Uri uri) => _ctl.add(uri);

  @override
  Future<Uri?> initial() async => first;

  @override
  Stream<Uri> get stream => _ctl.stream;
}

class _RecordingPrefs extends ThemePrefs {
  _RecordingPrefs(this.log);
  final List<ThemeMode> log;

  @override
  Future<void> save(ThemeMode mode) async => log.add(mode);
}
