import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../inbox/inbox_repository.dart';
import 'monitored_apps.dart';
import 'notification_filter.dart';

/// What the OS reports about notification detection (FR-006).
class ListenerStatus {
  const ListenerStatus({
    required this.supported,
    this.permissionGranted = false,
    this.connected = false,
    this.batteryOptimized = false,
    this.enabled = false,
    this.appIds = const {},
    this.buffered = 0,
  });

  factory ListenerStatus.fromMap(Map<Object?, Object?> m) {
    final packages = ((m['packages'] as List?) ?? const []).map((p) => '$p').toSet();
    return ListenerStatus(
      supported: true,
      permissionGranted: m['permissionGranted'] == true,
      connected: m['connected'] == true,
      batteryOptimized: m['batteryOptimized'] == true,
      enabled: m['enabled'] == true,
      appIds: {
        for (final a in monitoredApps)
          if (a.packages.any(packages.contains)) a.id,
      },
      buffered: (m['buffered'] as num?)?.toInt() ?? 0,
    );
  }

  /// False on iOS: the OS does not let apps read other apps' notifications.
  final bool supported;

  /// Notification Access granted in the Android settings.
  final bool permissionGranted;

  /// The OS has the listener bound right now.
  final bool connected;

  /// Battery optimisation may stop the listener in the background.
  final bool batteryOptimized;
  final bool enabled;
  final Set<String> appIds;

  /// Notifications waiting on the device to be sent (max 50).
  final int buffered;

  /// Enabled with permission, but the OS is not delivering notifications to BMKG.
  bool get stopped => enabled && permissionGranted && !connected;

  ListenerStatus copyWith({bool? enabled, Set<String>? appIds}) => ListenerStatus(
    supported: supported,
    permissionGranted: permissionGranted,
    connected: connected,
    batteryOptimized: batteryOptimized,
    enabled: enabled ?? this.enabled,
    appIds: appIds ?? this.appIds,
    buffered: buffered,
  );
}

/// Platform boundary for FR-006. Only [AndroidNotificationBridge] talks to native code; iOS gets
/// [UnsupportedNotificationBridge], so no listener code path ever runs (or needs to build) there.
abstract class NotificationBridge {
  bool get isSupported;
  Future<ListenerStatus> status();

  /// Saves the switch and picked apps, plus the on-device filter patterns the listener applies.
  Future<void> configure({required bool enabled, required Set<String> appIds});
  Future<void> openListenerSettings();
  Future<void> openBatterySettings();
  Future<List<CapturedNotification>> buffered();
  Future<void> acknowledge(List<String> ids);

  /// Fires when the listener buffered a notification while the app is open.
  Stream<void> get onCaptured;
}

class AndroidNotificationBridge implements NotificationBridge {
  AndroidNotificationBridge() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'captured') _captured.add(null);
    });
  }

  static const _channel = MethodChannel('id.bmkg/notifications');
  final _captured = StreamController<void>.broadcast();

  @override
  bool get isSupported => true;

  @override
  Future<ListenerStatus> status() async => ListenerStatus.fromMap((await _channel.invokeMapMethod<Object?, Object?>('status'))!);

  @override
  Future<void> configure({required bool enabled, required Set<String> appIds}) => _channel.invokeMethod<void>('configure', {
    'enabled': enabled,
    'packages': packagesOf(appIds),
    'filterPatterns': {
      'security': NotificationPatterns.security,
      'promo': NotificationPatterns.promo,
      'promoWord': NotificationPatterns.promoWord,
      'failure': NotificationPatterns.failure,
      'cancelled': NotificationPatterns.cancelled,
      'notice': NotificationPatterns.notice,
      'callToAction': NotificationPatterns.callToAction,
      'completed': NotificationPatterns.completed,
      'amount': NotificationPatterns.amount,
    },
  });

  @override
  Future<void> openListenerSettings() => _channel.invokeMethod<void>('openListenerSettings');

  @override
  Future<void> openBatterySettings() => _channel.invokeMethod<void>('openBatterySettings');

  @override
  Future<List<CapturedNotification>> buffered() async {
    final items = await _channel.invokeListMethod<Object?>('buffered') ?? const [];
    return [for (final i in items) CapturedNotification.fromMap(i! as Map<Object?, Object?>)];
  }

  @override
  Future<void> acknowledge(List<String> ids) => _channel.invokeMethod<void>('acknowledge', {'ids': ids});

  @override
  Stream<void> get onCaptured => _captured.stream;
}

/// iOS (and anything else): detection is unavailable; SCR-10 explains why instead of failing.
class UnsupportedNotificationBridge implements NotificationBridge {
  const UnsupportedNotificationBridge();

  @override
  bool get isSupported => false;

  @override
  Future<ListenerStatus> status() async => const ListenerStatus(supported: false);

  @override
  Future<void> configure({required bool enabled, required Set<String> appIds}) async {}

  @override
  Future<void> openListenerSettings() async {}

  @override
  Future<void> openBatterySettings() async {}

  @override
  Future<List<CapturedNotification>> buffered() async => const [];

  @override
  Future<void> acknowledge(List<String> ids) async {}

  @override
  Stream<void> get onCaptured => const Stream.empty();
}

final notificationBridgeProvider = Provider<NotificationBridge>(
  (ref) => !kIsWeb && defaultTargetPlatform == TargetPlatform.android ? AndroidNotificationBridge() : const UnsupportedNotificationBridge(),
);
