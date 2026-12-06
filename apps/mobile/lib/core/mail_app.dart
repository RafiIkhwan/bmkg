import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

/// "Buka Aplikasi Email" di layar Cek Email Kamu. Dibungkus supaya test tidak menyentuh plugin native.
abstract class MailAppLauncher {
  /// true bila ada aplikasi email yang terbuka; false bila perangkat tidak punya atau menolak.
  Future<bool> open();
}

/// Android memakai `mailto:` (membuka klien email bawaan), iOS memakai `message://` (langsung ke Mail).
/// Tidak memanggil `canLaunchUrl`: di Android 11+ itu butuh deklarasi `<queries>`, sedangkan `launchUrl` langsung cukup.
class UrlLauncherMailApp implements MailAppLauncher {
  const UrlLauncherMailApp();

  @override
  Future<bool> open() async {
    final uri = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS ? Uri.parse('message://') : Uri(scheme: 'mailto');
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}

final mailAppLauncherProvider = Provider<MailAppLauncher>((ref) => const UrlLauncherMailApp());
