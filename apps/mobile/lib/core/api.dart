import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../features/auth/auth_controller.dart';
export 'error_mapper.dart' show ApiException, mapError;

/// Release builds must pass an https URL: --dart-define=API_BASE_URL=https://api.example.id
/// The default reaches the dev API from the Android emulator.
const apiBaseUrl = String.fromEnvironment('API_BASE_URL', defaultValue: 'http://10.0.2.2:3000');

/// Access token lives in memory only; the refresh token is kept in the OS keystore.
class TokenStore {
  TokenStore([FlutterSecureStorage? storage]) : _storage = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage _storage;
  static const _refreshKey = 'refresh_token';
  static const _userKey = 'cached_user';

  String? accessToken;
  bool preloaded = false;
  String? preloadedRefreshToken;
  Map<String, dynamic>? preloadedUser;
  Future<void>? _refreshInFlight;

  Future<void> preload() async {
    try {
      final (refresh, rawUser) = await (_storage.read(key: _refreshKey), _storage.read(key: _userKey)).wait;
      preloadedRefreshToken = refresh;
      if (rawUser != null) {
        final decoded = jsonDecode(rawUser);
        if (decoded is Map<String, dynamic>) preloadedUser = decoded;
      }
    } catch (_) {
      preloadedRefreshToken = null;
      preloadedUser = null;
    } finally {
      preloaded = true;
    }
  }

  Future<String?> readRefreshToken() async {
    if (preloaded) return preloadedRefreshToken;
    return _storage.read(key: _refreshKey);
  }

  Future<void> save(Map<String, dynamic> tokens) async {
    accessToken = tokens['accessToken'] as String;
    final refresh = tokens['refreshToken'] as String;
    preloadedRefreshToken = refresh;
    final user = tokens['user'];
    if (user is Map<String, dynamic>) {
      preloadedUser = user;
      await (_storage.write(key: _refreshKey, value: refresh), _storage.write(key: _userKey, value: jsonEncode(user))).wait;
    } else {
      await _storage.write(key: _refreshKey, value: refresh);
    }
    preloaded = true;
  }

  Future<void> updateCachedUser(Map<String, dynamic> user) async {
    preloadedUser = user;
    await _storage.write(key: _userKey, value: jsonEncode(user));
  }

  Future<void> clear() async {
    accessToken = null;
    preloadedRefreshToken = null;
    preloadedUser = null;
    await (_storage.delete(key: _refreshKey), _storage.delete(key: _userKey)).wait;
  }

  /// Deduplicates concurrent token refresh calls cleanly across startup and interceptors.
  Future<void> shareRefresh(Future<void> Function() run) {
    final existing = _refreshInFlight;
    if (existing != null) return existing;
    late final Future<void> future;
    future = run().whenComplete(() {
      if (identical(_refreshInFlight, future)) _refreshInFlight = null;
    });
    _refreshInFlight = future;
    return future;
  }
}

/// Attaches the bearer token; on 401 refreshes once and replays the request.
/// Queued, so concurrent 401s share one refresh instead of racing.
class AuthInterceptor extends QueuedInterceptor {
  AuthInterceptor({required this.dio, required this.tokens, required this.onSessionExpired});
  final Dio dio;
  final TokenStore tokens;
  final void Function() onSessionExpired;

  static const _publicPaths = {'/auth/login', '/auth/register', '/auth/check-email', '/auth/invites/verify', '/auth/accept-invite', '/auth/invites/resend', '/auth/forgot-password', '/auth/reset-password/verify', '/auth/reset-password', '/auth/refresh'};

  Future<void> _refresh() async {
    final refreshToken = await tokens.readRefreshToken();
    if (refreshToken == null) throw DioException(requestOptions: RequestOptions(path: '/auth/refresh'));
    final plain = Dio(dio.options.copyWith())..httpClientAdapter = dio.httpClientAdapter;
    final res = await plain.post<Map<String, dynamic>>('/auth/refresh', data: {'refreshToken': refreshToken});
    await tokens.save(res.data!);
  }

  @override
  Future<void> onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    if (tokens.accessToken == null && !_publicPaths.contains(options.path)) {
      final hasRefresh = await tokens.readRefreshToken() != null;
      if (hasRefresh) {
        try {
          await tokens.shareRefresh(_refresh);
        } on DioException catch (e) {
          if (e.response?.statusCode == 401) {
            await tokens.clear();
            onSessionExpired();
          }
        } catch (_) {
          // Let the request continue so the caller handles the network error normally.
        }
      }
    }
    final token = tokens.accessToken;
    if (token != null) options.headers['Authorization'] = 'Bearer $token';
    handler.next(options);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final options = err.requestOptions;
    final sentToken = (options.headers['Authorization'] as String?)?.substring(7);
    if (err.response?.statusCode != 401 || sentToken == null) {
      return handler.next(err);
    }
    // Interceptor-free client: replaying through `dio` would queue behind this very handler and deadlock.
    final plain = Dio(dio.options.copyWith())..httpClientAdapter = dio.httpClientAdapter;
    try {
      // Another queued request may already have refreshed while this one waited.
      if (tokens.accessToken == sentToken) {
        await tokens.shareRefresh(_refresh);
      }
      options.headers['Authorization'] = 'Bearer ${tokens.accessToken}';
      handler.resolve(await plain.fetch(options));
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        await tokens.clear();
        onSessionExpired();
      }
      handler.next(e);
    }
  }
}

final tokenStoreProvider = Provider<TokenStore>((ref) => TokenStore());

final dioProvider = Provider<Dio>((ref) {
  final dio = Dio(BaseOptions(baseUrl: apiBaseUrl, connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 15)));
  dio.interceptors.add(AuthInterceptor(dio: dio, tokens: ref.watch(tokenStoreProvider), onSessionExpired: () => ref.read(authControllerProvider.notifier).sessionExpired()));
  return dio;
});
