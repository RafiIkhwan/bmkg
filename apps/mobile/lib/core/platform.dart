import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens this app's page in the OS settings (camera/gallery permission, SCR-04 no-permission state).
/// Android goes through the app's own channel (MainActivity); iOS through the `app-settings:` URL.
Future<void> openOsAppSettings() async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    await const MethodChannel('id.bmkg/notifications').invokeMethod<void>('openAppSettings');
  } else {
    await launchUrl(Uri.parse('app-settings:'));
  }
}
