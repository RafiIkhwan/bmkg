import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';

class AuthUser {
  const AuthUser({required this.id, required this.name, required this.email, this.role = 'user'});
  AuthUser.fromJson(Map<String, dynamic> j) : this(id: j['id'] as int, name: j['name'] as String, email: j['email'] as String, role: (j['role'] as String?) ?? 'user');
  final int id;
  final String name;
  final String email;

  /// `admin` membuka "Kelola Undangan" di Pengaturan; API tetap memeriksa peran di setiap panggilan.
  final String role;
  bool get isAdmin => role == 'admin';
}

/// `user == null` means signed out; `notice` explains why on the login screen.
/// `expired` keeps the last user while their session is gone, so the open screen (and any
/// half-filled form) survives until they sign in again.
class AuthState {
  const AuthState({this.user, this.notice, this.expired = false});
  final AuthUser? user;
  final String? notice;
  final bool expired;
}

/// Hasil `POST /auth/check-email`: hanya status kasar, tidak pernah nama atau info pemilik email.
enum EmailStatus {
  active,
  invited,
  notInvited;

  static EmailStatus parse(String? raw) => switch (raw) {
    'active' => EmailStatus.active,
    'invited' => EmailStatus.invited,
    _ => EmailStatus.notInvited,
  };
}

/// Hasil `GET /auth/invites/verify` (read-only, aman dari prefetch email).
class InviteInfo {
  const InviteInfo({required this.email, this.invitedByName});
  final String email;
  final String? invitedByName;
}

class AuthRepository {
  AuthRepository(this._dio, this._tokens);
  final Dio _dio;
  final TokenStore _tokens;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<AuthUser> login(String email, String password) => _signIn('/auth/login', {'email': email, 'password': password});

  Future<EmailStatus> checkEmail(String email) => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>('/auth/check-email', data: {'email': email});
    return EmailStatus.parse(res.data!['status'] as String?);
  });

  Future<InviteInfo> verifyInvite(String token) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/auth/invites/verify', queryParameters: {'token': token});
    return InviteInfo(email: res.data!['email'] as String, invitedByName: res.data!['invitedByName'] as String?);
  });

  /// Satu-satunya tempat undangan dikonsumsi: membuat akun dan langsung masuk.
  Future<AuthUser> acceptInvite({required String token, required String name, required String password}) => _signIn('/auth/accept-invite', {'token': token, 'name': name, 'password': password});

  Future<void> resendInvite(String email) => _call(() => _dio.post<void>('/auth/invites/resend', data: {'email': email}));

  Future<void> forgotPassword(String email) => _call(() => _dio.post<void>('/auth/forgot-password', data: {'email': email}));

  Future<void> verifyResetToken(String token) => _call(() => _dio.get<void>('/auth/reset-password/verify', queryParameters: {'token': token}));

  /// Mengganti kata sandi, mencabut semua sesi lama, dan langsung masuk dengan sesi baru.
  Future<AuthUser> resetPassword({required String token, required String newPassword}) => _signIn('/auth/reset-password', {'token': token, 'newPassword': newPassword});

  Future<AuthUser> _signIn(String path, Map<String, String> body) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(path, data: body);
      await _tokens.save(res.data!);
      return AuthUser.fromJson(res.data!['user'] as Map<String, dynamic>);
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  /// Sesi lokal siap pakai tanpa menunggu jaringan saat [TokenStore.preload] sudah berjalan di `main()`.
  AuthUser? readCachedUser() {
    if (!_tokens.preloaded || _tokens.preloadedRefreshToken == null || _tokens.preloadedUser == null) return null;
    try {
      return AuthUser.fromJson(_tokens.preloadedUser!);
    } catch (_) {
      return null;
    }
  }

  bool get hasPreloadedEmptySession => _tokens.preloaded && _tokens.preloadedRefreshToken == null;

  /// Restores the session from the stored refresh token; null when there is none or it is no longer valid.
  Future<AuthUser?> restore() async {
    final refreshToken = await _tokens.readRefreshToken();
    if (refreshToken == null) return null;
    try {
      await _tokens.shareRefresh(() async {
        final latest = await _tokens.readRefreshToken();
        if (latest == null) return;
        final res = await _dio.post<Map<String, dynamic>>('/auth/refresh', data: {'refreshToken': latest});
        await _tokens.save(res.data!);
      });
      final cached = _tokens.preloadedUser;
      if (cached != null) return AuthUser.fromJson(cached);
      final me = await _dio.get<Map<String, dynamic>>('/auth/me');
      return AuthUser.fromJson(me.data!['user'] as Map<String, dynamic>);
    } catch (e) {
      final error = ApiException.from(e);
      if (error.status == 401) {
        await _tokens.clear();
        return null;
      }
      throw error;
    }
  }

  Future<void> logout() async {
    final refreshToken = await _tokens.readRefreshToken();
    try {
      if (refreshToken != null) await _dio.post<void>('/auth/logout', data: {'refreshToken': refreshToken});
    } catch (_) {
      // Best effort: the local sign-out below must happen even offline.
    }
    await _tokens.clear();
  }

  Future<void> changePassword(String oldPassword, String newPassword) => _call(() => _dio.post<void>('/auth/change-password', data: {'oldPassword': oldPassword, 'newPassword': newPassword}));

  Future<AuthUser> updateProfile({required String name, required String email, String? currentPassword}) => _call(() async {
    final res = await _dio.patch<Map<String, dynamic>>(
      '/auth/me',
      data: {'name': name, 'email': email, if (currentPassword != null && currentPassword.isNotEmpty) 'currentPassword': currentPassword},
    );
    final rawUser = res.data!['user'] as Map<String, dynamic>;
    await _tokens.updateCachedUser(rawUser);
    return AuthUser.fromJson(rawUser);
  });
}

final authRepositoryProvider = Provider<AuthRepository>((ref) => AuthRepository(ref.watch(dioProvider), ref.watch(tokenStoreProvider)));

class AuthController extends AsyncNotifier<AuthState> {
  AuthRepository get _repo => ref.read(authRepositoryProvider);

  @override
  Future<AuthState> build() async {
    try {
      if (_repo.hasPreloadedEmptySession) return const AuthState();
      final cached = _repo.readCachedUser();
      if (cached != null) {
        // Sesi tervalidasi diam-diam di latar belakang supaya frame pertama langsung masuk Beranda (tanpa double splash).
        unawaited(_refreshSilently());
        return AuthState(user: cached);
      }
    } catch (_) {
      // Fallback aman bila mock test tidak menyediakan metode preload.
    }
    return AuthState(user: await _repo.restore());
  }

  Future<void> _refreshSilently() async {
    try {
      final user = await _repo.restore();
      if (!ref.mounted) return;
      if (user == null) {
        state = const AsyncData(AuthState(notice: expiredNotice));
      } else {
        state = AsyncData(AuthState(user: user));
      }
    } catch (_) {
      // Jika offline, biarkan Beranda tetap terbuka dan banner offline yang tampil.
    }
  }

  /// Errors are rethrown so the form can show them while keeping its input.
  Future<void> login(String email, String password) async {
    state = AsyncData(AuthState(user: await _repo.login(email, password)));
  }

  Future<void> acceptInvite({required String token, required String name, required String password}) async {
    final user = await _repo.acceptInvite(token: token, name: name, password: password);
    state = AsyncData(AuthState(user: user));
  }

  Future<void> resetPassword({required String token, required String newPassword}) async {
    final user = await _repo.resetPassword(token: token, newPassword: newPassword);
    state = AsyncData(AuthState(user: user));
  }

  Future<void> updateProfile({required String name, required String email, String? currentPassword}) async {
    final user = await _repo.updateProfile(name: name, email: email, currentPassword: currentPassword);
    state = AsyncData(AuthState(user: user));
  }

  Future<void> logout() async {
    await _repo.logout();
    state = const AsyncData(AuthState());
  }

  static const expiredNotice = 'Sesi kamu berakhir. Masuk lagi untuk melanjutkan.';

  /// Called by the API client when a refresh fails. A signed-in user stays on screen behind a
  /// "Masuk Lagi" prompt; otherwise this is a plain redirect to Login.
  void sessionExpired() {
    state = AsyncData(AuthState(user: state.value?.user, expired: true, notice: expiredNotice));
  }
}

final authControllerProvider = AsyncNotifierProvider<AuthController, AuthState>(AuthController.new);
