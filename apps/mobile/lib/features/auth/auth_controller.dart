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

  /// `admin` unlocks "Kelola Undangan" in Settings; the API still verifies the role on every call.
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

/// Result of `POST /auth/check-email`: coarse status only, never the owner's name or account details.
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

/// Result of `GET /auth/invites/verify` (read-only, safe against email link prefetching).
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

  /// The only place an invite is consumed: creates the account and signs in immediately.
  Future<AuthUser> acceptInvite({required String token, required String name, required String password}) => _signIn('/auth/accept-invite', {'token': token, 'name': name, 'password': password});

  Future<void> resendInvite(String email) => _call(() => _dio.post<void>('/auth/invites/resend', data: {'email': email}));

  Future<void> forgotPassword(String email) => _call(() => _dio.post<void>('/auth/forgot-password', data: {'email': email}));

  Future<void> verifyResetToken(String token) => _call(() => _dio.get<void>('/auth/reset-password/verify', queryParameters: {'token': token}));

  /// Replaces the password, revokes all old sessions, and signs in with a new session.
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

  /// Ready-to-use local session without waiting on the network once [TokenStore.preload] has run in `main()`.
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

/// True after an explicit password sign-in in this process. The biometric gate honours it, so the
/// password fallback can never loop back into the gate; a fresh launch starts false and gates again.
class SessionUnlock extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool v) => state = v;
}

final sessionUnlockedProvider = NotifierProvider<SessionUnlock, bool>(SessionUnlock.new);

final authRepositoryProvider = Provider<AuthRepository>((ref) => AuthRepository(ref.watch(dioProvider), ref.watch(tokenStoreProvider)));

class AuthController extends AsyncNotifier<AuthState> {
  AuthRepository get _repo => ref.read(authRepositoryProvider);

  @override
  Future<AuthState> build() async {
    try {
      if (_repo.hasPreloadedEmptySession) return const AuthState();
      final cached = _repo.readCachedUser();
      if (cached != null) {
        // Validate the session silently in the background so the first frame opens straight to Home (no double splash).
        unawaited(_refreshSilently());
        return AuthState(user: cached);
      }
    } catch (_) {
      // Safe fallback when test mocks do not provide preload methods.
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
      // When offline, keep Home open and let the offline banner show.
    }
  }

  /// Errors are rethrown so the form can show them while keeping its input.
  Future<void> login(String email, String password) async {
    final user = await _repo.login(email, password);
    ref.read(sessionUnlockedProvider.notifier).set(true);
    state = AsyncData(AuthState(user: user));
  }

  Future<void> acceptInvite({required String token, required String name, required String password}) async {
    final user = await _repo.acceptInvite(token: token, name: name, password: password);
    ref.read(sessionUnlockedProvider.notifier).set(true);
    state = AsyncData(AuthState(user: user));
  }

  Future<void> resetPassword({required String token, required String newPassword}) async {
    final user = await _repo.resetPassword(token: token, newPassword: newPassword);
    ref.read(sessionUnlockedProvider.notifier).set(true);
    state = AsyncData(AuthState(user: user));
  }

  Future<void> updateProfile({required String name, required String email, String? currentPassword}) async {
    final user = await _repo.updateProfile(name: name, email: email, currentPassword: currentPassword);
    state = AsyncData(AuthState(user: user));
  }

  Future<void> logout() async {
    // The session stays unlocked while the network call is in flight, and the user is cleared
    // BEFORE the session re-locks: clearing the unlock first left the still-mounted biometric
    // gate to prompt for a fingerprint in the middle of signing out.
    try {
      await _repo.logout();
    } finally {
      state = const AsyncData(AuthState());
      ref.read(sessionUnlockedProvider.notifier).set(false);
    }
  }

  static const expiredNotice = 'Sesi kamu berakhir. Masuk lagi untuk melanjutkan.';

  /// Called by the API client when a refresh fails. A signed-in user stays on screen behind a
  /// "Masuk Lagi" prompt; otherwise this is a plain redirect to Login.
  void sessionExpired() {
    state = AsyncData(AuthState(user: state.value?.user, expired: true, notice: expiredNotice));
  }
}

final authControllerProvider = AsyncNotifierProvider<AuthController, AuthState>(AuthController.new);
