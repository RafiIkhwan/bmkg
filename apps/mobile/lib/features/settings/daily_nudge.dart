import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// OS side of FR-010 Daily Nudge, behind an interface so widget tests can fake it.
abstract class NudgeScheduler {
  Future<bool> hasPermission();

  /// Shows the OS prompt when the OS still allows it; resolves to whether notifications are allowed.
  Future<bool> requestPermission();

  /// Replaces any existing reminder with one every day at [hour]:[minute] device-local time.
  Future<void> scheduleDaily(int hour, int minute);
  Future<void> cancel();

  /// App notification settings in the OS, for when the prompt can no longer be shown.
  Future<void> openSettings();
}

class LocalNudgeScheduler implements NudgeScheduler {
  static const _id = 1001;
  final _plugin = FlutterLocalNotificationsPlugin();
  Future<void>? _ready;

  Future<void> _init() => _ready ??= () async {
    try {
      tzdata.initializeTimeZones();
      try {
        tz.setLocalLocation(tz.getLocation((await FlutterTimezone.getLocalTimezone()).identifier));
      } catch (_) {
        tz.setLocalLocation(tz.getLocation('Asia/Jakarta')); // unknown zone id: the app's home market
      }
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          // Ask only when the user turns the reminder on, never at startup.
          iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
        ),
      );
    } catch (_) {
      _ready = null; // allow a retry
      rethrow;
    }
  }();

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  IOSFlutterLocalNotificationsPlugin? get _ios => _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();

  @override
  Future<bool> hasPermission() async {
    await _init();
    if (defaultTargetPlatform == TargetPlatform.android) return await _android?.areNotificationsEnabled() ?? false;
    if (defaultTargetPlatform == TargetPlatform.iOS) return (await _ios?.checkPermissions())?.isEnabled ?? false;
    return false;
  }

  @override
  Future<bool> requestPermission() async {
    await _init();
    if (defaultTargetPlatform == TargetPlatform.android) {
      await _android?.requestNotificationsPermission(); // no-op before Android 13
      return hasPermission();
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) return await _ios?.requestPermissions(alert: true, sound: true) ?? false;
    return false;
  }

  @override
  Future<void> scheduleDaily(int hour, int minute) async {
    await _init();
    // Re-read the zone so a trip across WIB/WITA/WIT keeps the reminder on local time.
    try {
      tz.setLocalLocation(tz.getLocation((await FlutterTimezone.getLocalTimezone()).identifier));
    } catch (_) {}
    final now = tz.TZDateTime.now(tz.local);
    var at = tz.TZDateTime(tz.local, now.year, now.month, now.day, hour, minute);
    if (!at.isAfter(now)) at = at.add(const Duration(days: 1));
    await _plugin.cancel(id: _id);
    await _plugin.zonedSchedule(
      id: _id,
      scheduledDate: at,
      title: 'Sudah catat transaksi hari ini?',
      body: 'Cek sebentar, ada belanja yang belum dicatat? Cukup 1 menit.',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails('daily_nudge', 'Pengingat Harian', channelDescription: 'Pengingat harian untuk mencatat transaksi'),
        iOS: DarwinNotificationDetails(),
      ),
      // Inexact needs no exact-alarm permission; a few minutes of drift is fine for a nudge.
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
    );
  }

  @override
  Future<void> cancel() async {
    await _init();
    await _plugin.cancel(id: _id);
  }

  @override
  Future<void> openSettings() async {
    await _init();
    await _plugin.openAppNotificationSettings();
  }
}

final nudgeSchedulerProvider = Provider<NudgeScheduler>((ref) => LocalNudgeScheduler());

/// Device-local preference, read once at startup (see main) like Hide Balance.
class NudgePrefs {
  NudgePrefs({this.enabled = false, this.hour = 20, this.minute = 0, this.storage});
  static const _enabledKey = 'nudge_enabled';
  static const _timeKey = 'nudge_time';
  final bool enabled;
  final int hour;
  final int minute;
  final FlutterSecureStorage? storage;

  static Future<NudgePrefs> load([FlutterSecureStorage storage = const FlutterSecureStorage()]) async {
    try {
      final time = (await storage.read(key: _timeKey))?.split(':').map(int.tryParse).toList();
      final valid = time != null && time.length == 2 && time.every((v) => v != null);
      return NudgePrefs(
        enabled: await storage.read(key: _enabledKey) == 'true',
        hour: valid ? time[0]!.clamp(0, 23) : 20,
        minute: valid ? time[1]!.clamp(0, 59) : 0,
        storage: storage,
      );
    } catch (_) {
      return NudgePrefs(storage: storage);
    }
  }

  Future<void> save({required bool enabled, required int hour, required int minute}) async {
    try {
      await storage?.write(key: _enabledKey, value: '$enabled');
      await storage?.write(key: _timeKey, value: '$hour:$minute');
    } catch (_) {
      // The setting already applied in memory.
    }
  }
}

final nudgePrefsProvider = Provider<NudgePrefs>((ref) => NudgePrefs());

class NudgeState {
  const NudgeState({required this.enabled, required this.hour, required this.minute, this.permissionDenied = false, this.error});
  final bool enabled;
  final int hour;
  final int minute;

  /// The OS refused notifications: show the Tanpa Izin card with a way to the OS settings.
  final bool permissionDenied;
  final String? error;

  /// "20.00".
  String get label => '${hour.toString().padLeft(2, '0')}.${minute.toString().padLeft(2, '0')}';

  NudgeState copyWith({bool? enabled, int? hour, int? minute, bool? permissionDenied}) =>
      NudgeState(enabled: enabled ?? this.enabled, hour: hour ?? this.hour, minute: minute ?? this.minute, permissionDenied: permissionDenied ?? this.permissionDenied);

  NudgeState withError(String message) => NudgeState(enabled: false, hour: hour, minute: minute, error: message);
}

const _scheduleError = 'Pengingat gagal diatur. Nyalakan ulang toggle.';

/// FR-010 Daily Nudge. The toggle flips in memory first (well under 100 ms); OS work follows.
class NudgeController extends Notifier<NudgeState> {
  NudgeScheduler get _os => ref.read(nudgeSchedulerProvider);

  @override
  NudgeState build() {
    final p = ref.watch(nudgePrefsProvider);
    return NudgeState(enabled: p.enabled, hour: p.hour, minute: p.minute);
  }

  void _persist() => unawaited(ref.read(nudgePrefsProvider).save(enabled: state.enabled, hour: state.hour, minute: state.minute));

  Future<void> setEnabled(bool on) async {
    if (!on) {
      state = state.copyWith(enabled: false, permissionDenied: false);
      _persist();
      try {
        await _os.cancel();
      } catch (_) {
        // Nothing to cancel, or the OS refused: the stored preference is already off.
      }
      return;
    }
    state = NudgeState(enabled: true, hour: state.hour, minute: state.minute);
    try {
      final granted = await _os.hasPermission() || await _os.requestPermission();
      if (!ref.mounted) return;
      if (!granted) {
        // Denied: the toggle goes back off (FR-010 edge case).
        state = state.copyWith(enabled: false, permissionDenied: true);
        _persist();
        return;
      }
      await _os.scheduleDaily(state.hour, state.minute);
      if (ref.mounted) _persist();
    } catch (_) {
      if (!ref.mounted) return;
      state = state.withError(_scheduleError);
      _persist();
    }
  }

  Future<void> setTime(int hour, int minute) async {
    state = state.copyWith(hour: hour, minute: minute);
    _persist();
    if (!state.enabled) return;
    try {
      await _os.scheduleDaily(hour, minute);
    } catch (_) {
      if (!ref.mounted) return;
      state = state.withError(_scheduleError);
      _persist();
    }
  }

  /// On startup and when the app returns to the foreground: permission may have been revoked
  /// (turn off and explain) or granted in the OS settings (clear the card).
  Future<void> resync() async {
    try {
      final granted = await _os.hasPermission();
      if (!ref.mounted) return;
      if (state.enabled && !granted) {
        state = state.copyWith(enabled: false, permissionDenied: true);
        _persist();
        await _os.cancel();
      } else if (state.enabled) {
        await _os.scheduleDaily(state.hour, state.minute);
      } else if (state.permissionDenied && granted) {
        state = state.copyWith(permissionDenied: false);
      }
    } catch (_) {
      // Best effort; the user can still toggle by hand.
    }
  }

  Future<void> openSettings() async {
    try {
      await _os.openSettings();
    } catch (_) {
      if (ref.mounted) state = state.withError('Buka Pengaturan HP > Aplikasi > BMKG > Notifikasi untuk mengizinkan pengingat.');
    }
  }
}

final nudgeControllerProvider = NotifierProvider<NudgeController, NudgeState>(NudgeController.new);
