import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Magic Link dari email (REVAMP-PLAN §4): undangan dan reset kata sandi.
sealed class DeepLink {
  const DeepLink(this.token);
  final String token;
}

class InviteLink extends DeepLink {
  const InviteLink(super.token);
}

class ResetPasswordLink extends DeepLink {
  const ResetPasswordLink(super.token);
}

final _tokenShape = RegExp(r'^[A-Za-z0-9_-]{43}$');

/// Mengenali:
/// - `https://<domain>/invite/<token>` dan `https://<domain>/reset-password/<token>` (App Links),
/// - `bmkg://invite/<token>` dan `bmkg://reset-password/<token>` (cadangan APK sideload, juga hasil `intent://`).
/// Skema lain, path lain, atau token yang bentuknya bukan token kita menghasilkan null (tidak pernah melempar).
DeepLink? parseDeepLink(Uri uri) {
  final String kind;
  final String? token;
  if (uri.scheme == 'bmkg') {
    kind = uri.host;
    token = uri.pathSegments.isEmpty ? null : uri.pathSegments.first;
  } else if (uri.scheme == 'https' || uri.scheme == 'http') {
    if (uri.pathSegments.length != 2) return null;
    kind = uri.pathSegments.first;
    token = uri.pathSegments[1];
  } else {
    return null;
  }
  if (token == null || !_tokenShape.hasMatch(token)) return null;
  return switch (kind) {
    'invite' => InviteLink(token),
    'reset-password' => ResetPasswordLink(token),
    _ => null,
  };
}

/// Sumber URI masuk. Dibungkus supaya test bisa menyuntik link tanpa plugin native.
abstract class DeepLinkSource {
  Future<Uri?> initial();
  Stream<Uri> get stream;
}

class AppLinksSource implements DeepLinkSource {
  AppLinksSource([AppLinks? links]) : _links = links ?? AppLinks();
  final AppLinks _links;

  @override
  Future<Uri?> initial() async {
    try {
      return await _links.getInitialLink();
    } catch (_) {
      return null; // platform tanpa dukungan: aplikasi tetap jalan tanpa deep link
    }
  }

  @override
  Stream<Uri> get stream => _links.uriLinkStream.handleError((Object _) {});
}

final deepLinkSourceProvider = Provider<DeepLinkSource>((ref) => AppLinksSource());

/// Link terbaru yang belum ditangani. Disimpan di memori (bukan disk): bila jaringan putus saat link dibuka,
/// token tetap ada dan layar menawarkan `Coba Lagi` tanpa perlu membuka email lagi.
class PendingDeepLink extends Notifier<DeepLink?> {
  StreamSubscription<Uri>? _sub;

  @override
  DeepLink? build() {
    final source = ref.watch(deepLinkSourceProvider);
    _sub = source.stream.listen(_accept);
    ref.onDispose(() => _sub?.cancel());
    unawaited(
      source.initial().then((u) {
        if (u != null) _accept(u);
      }),
    );
    return null;
  }

  void _accept(Uri uri) {
    final link = parseDeepLink(uri);
    if (link != null) state = link;
  }

  /// Dipanggil setelah layar tujuan menerima link, supaya tidak dibuka dua kali.
  void consume() => state = null;
}

final pendingDeepLinkProvider = NotifierProvider<PendingDeepLink, DeepLink?>(PendingDeepLink.new);
