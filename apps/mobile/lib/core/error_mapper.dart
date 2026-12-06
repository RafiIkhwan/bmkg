import 'package:dio/dio.dart';

/// Galat aplikasi dengan rumus pesan `[Apa yang terjadi] + [Penyebab] + [Langkah solusi]` (REVAMP-PLAN §8).
/// Dibentuk dari kontrak API (`code`, `title`, `message`, `field`, `actionHint`, `details`) atau dari kegagalan
/// jaringan oleh [ApiException.from].
class ApiException implements Exception {
  const ApiException(this.message, {this.status, this.code = 'NETWORK', this.title, this.field, this.actionHint, this.details = const [], this.retryAfter});

  /// Penjelasan penuh yang aman ditampilkan apa adanya.
  final String message;
  final int? status;
  final String code;

  /// Judul singkat di atas pesan; null = pakai [displayTitle].
  final String? title;

  /// Nama field yang bermasalah (untuk galat inline di bawah field).
  final String? field;

  /// Label tombol solusi yang disarankan server atau pemeta, mis. "Coba Lagi".
  final String? actionHint;
  final List<({String field, String message})> details;

  /// Dari header `Retry-After` pada HTTP 429.
  final Duration? retryAfter;

  /// Tidak ada respons HTTP sama sekali: offline, timeout, server mati.
  bool get isNetwork => status == null;

  /// Server ada tetapi sedang tidak sehat (502/503/504) atau lambat: aman dicoba ulang.
  bool get isRetryable => isNetwork || code == 'TIMEOUT' || code == 'SERVER_BUSY';

  String get displayTitle => title ?? 'Ada yang perlu diperbaiki';

  /// Pesan untuk satu field (galat inline), dari [details] atau [field]; null bila galat ini bukan untuk field itu.
  String? messageFor(String name) {
    for (final d in details) {
      if (d.field == name) return d.message;
    }
    return field == name ? message : null;
  }

  static ApiException from(Object error) => mapError(error);

  @override
  String toString() => message;
}

/// Katalog galat jaringan/HTTP. Galat dari kontrak API dibawa apa adanya (server sudah menulis judul dan pesannya).
ApiException mapError(Object error) {
  if (error is ApiException) return error;
  if (error is DioException) {
    final response = error.response;
    final data = response?.data;
    if (data is Map && data['error'] is Map) {
      final e = data['error'] as Map;
      final details = <({String field, String message})>[
        if (e['details'] is List)
          for (final d in e['details'] as List)
            if (d is Map && d['field'] != null && d['message'] != null) (field: '${d['field']}', message: '${d['message']}'),
      ];
      return ApiException(
        '${e['message']}',
        status: response!.statusCode,
        code: '${e['code']}',
        title: e['title'] as String?,
        field: e['field'] as String?,
        actionHint: e['actionHint'] as String?,
        details: details,
        retryAfter: _retryAfter(response),
      );
    }
    final status = response?.statusCode;
    if (status == 429) {
      return ApiException(
        'Demi keamanan akunmu, tunggu 1 menit sebelum mencoba lagi.',
        status: status,
        code: 'RATE_LIMITED',
        title: 'Terlalu banyak percobaan',
        actionHint: 'Coba lagi nanti',
        retryAfter: _retryAfter(response!) ?? const Duration(minutes: 1),
      );
    }
    if (status == 502 || status == 503 || status == 504) {
      return ApiException(
        'Server BMKG sedang dalam pemeliharaan singkat. Isianmu aman, coba lagi sebentar lagi.',
        status: status,
        code: 'SERVER_BUSY',
        title: 'Server sedang sibuk',
        actionHint: 'Coba Lagi',
      );
    }
    if (response != null) {
      return ApiException(
        'Server BMKG memberi jawaban yang tidak dikenali (kode $status). Isianmu aman, coba lagi sebentar lagi.',
        status: status,
        code: 'HTTP',
        title: 'Server bermasalah',
        actionHint: 'Coba Lagi',
      );
    }
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return const ApiException(
          'Server BMKG belum merespons dalam 15 detik. Cek sinyalmu lalu kirim ulang sebentar lagi.',
          code: 'TIMEOUT',
          title: 'Koneksi terlalu lambat',
          actionHint: 'Kirim Ulang',
        );
      case DioExceptionType.connectionError:
        return const ApiException('Pastikan Wi-Fi atau data seluler aktif, lalu coba lagi. Isianmu tetap aman.', code: 'OFFLINE', title: 'Tidak ada koneksi internet', actionHint: 'Coba Lagi');
      default:
        break;
    }
  }
  return const ApiException('Server tidak terjangkau. Periksa koneksi lalu coba lagi.', code: 'NETWORK', title: 'Tidak ada koneksi internet', actionHint: 'Coba Lagi');
}

Duration? _retryAfter(Response<dynamic> response) {
  final seconds = int.tryParse(response.headers.value('retry-after') ?? '');
  return seconds == null ? null : Duration(seconds: seconds);
}
