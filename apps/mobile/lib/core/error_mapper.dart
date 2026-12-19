import 'dart:convert';

import 'package:dio/dio.dart';

/// App error following the `[What happened] + [Cause] + [Action step]` message formula.
/// Built from the API error contract (`code`, `title`, `message`, `field`, `actionHint`, `details`) or from network
/// failures by [ApiException.from].
class ApiException implements Exception {
  const ApiException(this.message, {this.status, this.code = 'NETWORK', this.title, this.field, this.actionHint, this.details = const [], this.retryAfter});

  /// Full explanation safe to display verbatim.
  final String message;
  final int? status;
  final String code;

  /// Short title above the message; null falls back to [displayTitle].
  final String? title;

  /// Name of the offending field (for inline errors below the field).
  final String? field;

  /// Suggested action button label from the server or mapper, e.g. "Coba Lagi".
  final String? actionHint;
  final List<({String field, String message})> details;

  /// From the `Retry-After` header on HTTP 429.
  final Duration? retryAfter;

  /// No HTTP response at all: offline, timeout, or server unreachable.
  bool get isNetwork => status == null;

  /// Server responded but is unhealthy (502/503/504) or slow: safe to retry.
  bool get isRetryable => isNetwork || code == 'TIMEOUT' || code == 'SERVER_BUSY';

  String get displayTitle => title ?? 'Ada yang perlu diperbaiki';

  /// Message for a single field (inline error), from [details] or [field]; null if this error is not for that field.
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

/// Network/HTTP error catalog. API contract errors pass through verbatim (server already wrote title and message).
ApiException mapError(Object error) {
  if (error is ApiException) return error;
  if (error is DioException) {
    final response = error.response;
    var data = response?.data;
    if (data is List<int>) {
      // A bytes request (CSV export) still gets the JSON error contract, just undecoded.
      try {
        data = jsonDecode(utf8.decode(data));
      } catch (_) {
        data = null;
      }
    }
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
