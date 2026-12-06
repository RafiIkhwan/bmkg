import 'dart:convert';
import 'dart:typed_data';

import 'package:bmkg/core/api.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory TokenStore (the real one uses the OS keystore).
class MemoryTokens extends TokenStore {
  MemoryTokens(this.refresh);
  String? refresh;
  @override
  Future<String?> readRefreshToken() async => refresh;
  @override
  Future<void> save(Map<String, dynamic> tokens) async {
    accessToken = tokens['accessToken'] as String;
    refresh = tokens['refreshToken'] as String;
  }

  @override
  Future<void> clear() async {
    accessToken = null;
    refresh = null;
  }
}

/// Fake server: /data needs "Bearer fresh"; /auth/refresh accepts only refresh token "r1".
class FakeServer implements HttpClientAdapter {
  int refreshCalls = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    ResponseBody json(int status, Object data) => ResponseBody.fromString(
      jsonEncode(data),
      status,
      headers: {
        'content-type': ['application/json'],
      },
    );
    if (o.path == '/auth/refresh') {
      refreshCalls++;
      final sent = jsonDecode(await utf8.decodeStream(body!)) as Map;
      if (sent['refreshToken'] != 'r1') {
        return json(401, {
          'error': {'code': 'SESSION_EXPIRED', 'message': 'x'},
        });
      }
      return json(200, {'accessToken': 'fresh', 'refreshToken': 'r2'});
    }
    return o.headers['Authorization'] == 'Bearer fresh'
        ? json(200, {'ok': true})
        : json(401, {
            'error': {'code': 'TOKEN_EXPIRED', 'message': 'x'},
          });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late FakeServer server;
  late MemoryTokens tokens;
  late Dio dio;
  late int expiredCalls;

  setUp(() {
    server = FakeServer();
    expiredCalls = 0;
    dio = Dio(BaseOptions(baseUrl: 'http://api.test'))..httpClientAdapter = server;
  });

  void attach(String? refresh) {
    tokens = MemoryTokens(refresh)..accessToken = 'stale';
    dio.interceptors.add(AuthInterceptor(dio: dio, tokens: tokens, onSessionExpired: () => expiredCalls++));
  }

  test('refreshes once on 401, replays the request and rotates tokens', () async {
    attach('r1');
    final res = await dio.get<Map<String, dynamic>>('/data');
    expect(res.data, {'ok': true});
    expect(tokens.accessToken, 'fresh');
    expect(tokens.refresh, 'r2');
    expect(server.refreshCalls, 1);
    expect(expiredCalls, 0);
  });

  test('concurrent 401s share a single refresh', () async {
    attach('r1');
    final results = await Future.wait([dio.get<void>('/data'), dio.get<void>('/data'), dio.get<void>('/data')]);
    expect(results.every((r) => r.statusCode == 200), isTrue);
    expect(server.refreshCalls, 1);
  });

  test('failed refresh clears tokens and reports session expiry', () async {
    attach('revoked');
    await expectLater(dio.get<void>('/data'), throwsA(isA<DioException>()));
    expect(tokens.accessToken, isNull);
    expect(tokens.refresh, isNull);
    expect(expiredCalls, 1);
  });

  test('ApiException maps API errors and network failures', () {
    final req = RequestOptions(path: '/x');
    final apiErr = ApiException.from(
      DioException(
        requestOptions: req,
        response: Response(
          requestOptions: req,
          statusCode: 409,
          data: {
            'error': {'code': 'IN_USE', 'message': 'Dipakai'},
          },
        ),
      ),
    );
    expect((apiErr.status, apiErr.code, apiErr.message, apiErr.isNetwork), (409, 'IN_USE', 'Dipakai', false));
    final offline = ApiException.from(DioException.connectionError(requestOptions: req, reason: 'offline'));
    expect(offline.isNetwork, isTrue);
  });
}
