import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

/// "Buka Aplikasi Email" action on the Check Your Email screen. Wrapped so tests avoid the native plugin.
abstract class MailAppLauncher {
  /// true if an email client opened; false if the device has none or refused to launch it.
  Future<bool> open();
}

/// Android uses `mailto:` (opens default mail client); iOS uses `message://` (jumps directly to Mail).
/// Skips `canLaunchUrl`: on Android 11+ that requires `<queries>`, whereas calling `launchUrl` directly suffices.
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
