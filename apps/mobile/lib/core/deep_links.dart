import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Magic Links from email: invitations and password resets.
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

/// Recognizes:
/// - `https://<domain>/invite/<token>` and `https://<domain>/reset-password/<token>` (App Links),
/// - `bmkg://invite/<token>` and `bmkg://reset-password/<token>` (sideloaded APK fallback, also produced by `intent://`).
/// Other schemes, paths, or malformed tokens return null (never throws).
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

/// Source of incoming URIs. Wrapped so tests can inject links without the native plugin.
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
      return null; // Unsupported platform: app continues running without deep links.
    }
  }

  @override
  Stream<Uri> get stream => _links.uriLinkStream.handleError((Object _) {});
}

final deepLinkSourceProvider = Provider<DeepLinkSource>((ref) => AppLinksSource());

/// Latest unhandled link. Kept in memory (not disk): if the network drops when a link opens,
/// the token stays available and the screen offers `Coba Lagi` without reopening the email.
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

  /// Called after the destination screen consumes the link so it is not opened twice.
  void consume() => state = null;
}

final pendingDeepLinkProvider = NotifierProvider<PendingDeepLink, DeepLink?>(PendingDeepLink.new);
