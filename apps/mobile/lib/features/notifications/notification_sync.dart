import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../inbox/inbox_repository.dart';
import '../transactions/transactions_repository.dart' show dashboardProvider;
import 'notification_bridge.dart';
import 'notification_filter.dart';

/// Sends buffered Android notifications to Inbox Review (FR-006). Runs on app start, on resume,
/// whenever the listener buffers something while the app is open, and on a retry timer after a
/// network failure. Items leave the device buffer only once the server answered.
class NotificationSync {
  NotificationSync(this._ref);
  final Ref _ref;
  StreamSubscription<void>? _captured;
  Timer? _retry;
  bool _running = false;
  bool _patternsPushed = false;

  static const retryDelay = Duration(seconds: 30);

  NotificationBridge get _bridge => _ref.read(notificationBridgeProvider);

  /// Starts listening for new captures and sends what is already buffered. No-op on iOS.
  void start() {
    if (!_bridge.isSupported || _captured != null) return;
    _captured = _bridge.onCaptured.listen((_) => flush());
    unawaited(flush());
  }

  /// Returns how many new Inbox candidates the server created.
  Future<int> flush() async {
    if (_running || !_bridge.isSupported) return 0;
    _running = true;
    _retry?.cancel();
    var created = 0;
    final done = <String>[];
    try {
      var status = await _bridge.status();
      if (!_patternsPushed) {
        // Idempotent re-configure with the saved switch/apps, so an app update's filter patterns
        // reach the Kotlin listener at startup instead of waiting for a settings change.
        await _bridge.configure(enabled: status.enabled, appIds: status.appIds);
        _patternsPushed = true;
        status = await _bridge.status();
      }
      final items = await _bridge.buffered();
      for (final n in items) {
        // Defense in depth: the listener already filtered, but nothing unexpected leaves the phone.
        // Turning detection off also drops what was waiting.
        final verdict = localVerdict(packageName: n.packageName, title: n.title, text: n.text, selectedAppIds: status.appIds);
        if (!status.enabled || verdict != LocalVerdict.send) {
          done.add(n.id);
          continue;
        }
        try {
          if (await _ref.read(inboxRepositoryProvider).sendNotification(n) == 'created') created++;
          done.add(n.id);
        } on ApiException catch (e) {
          final code = e.status;
          if (code == null || code == 401 || code == 429 || code >= 500) {
            // Offline or server trouble: keep this and the rest for later.
            _retry = Timer(retryDelay, () => unawaited(flush()));
            break;
          }
          done.add(n.id); // rejected as invalid: retrying would never succeed
        }
      }
    } catch (_) {
      // The platform side failed; the next resume tries again.
    } finally {
      if (done.isNotEmpty) {
        try {
          await _bridge.acknowledge(done);
        } catch (_) {}
      }
      _running = false;
    }
    if (created > 0) {
      _ref
        ..invalidate(inboxProvider)
        ..invalidate(dashboardProvider);
    }
    return created;
  }

  void dispose() {
    _captured?.cancel();
    _retry?.cancel();
  }
}

final notificationSyncProvider = Provider<NotificationSync>((ref) {
  final sync = NotificationSync(ref);
  ref.onDispose(sync.dispose);
  return sync;
});

class NotificationSettings {
  const NotificationSettings({this.status, this.saving = false, this.error});

  /// Null while the first status read is in flight.
  final ListenerStatus? status;
  final bool saving;
  final String? error;
}

/// SCR-10 detection settings. Changes go to the device (the listener reads them); nothing here
/// touches the server.
class NotificationSettingsController extends Notifier<NotificationSettings> {
  bool _enableAfterGrant = false;
  NotificationBridge get _bridge => ref.read(notificationBridgeProvider);

  @override
  NotificationSettings build() {
    Future.microtask(refresh);
    return const NotificationSettings();
  }

  /// On open and on resume: the user may have granted or revoked access in the OS settings.
  Future<void> refresh() async {
    try {
      var s = await _bridge.status();
      if (_enableAfterGrant && s.permissionGranted) {
        _enableAfterGrant = false;
        if (!s.enabled) {
          await _bridge.configure(enabled: true, appIds: s.appIds);
          s = await _bridge.status();
        }
      }
      if (ref.mounted) state = NotificationSettings(status: s);
    } catch (_) {
      if (ref.mounted) state = NotificationSettings(status: state.status, error: 'Status deteksi notifikasi tidak bisa dibaca. Coba lagi.');
    }
  }

  /// Turning on without Notification Access opens the OS settings; it switches on when the user returns with access granted.
  Future<void> setEnabled(bool on) async {
    final s = state.status;
    if (s == null) return;
    if (on && !s.permissionGranted) {
      _enableAfterGrant = true;
      return openListenerSettings();
    }
    await _save(s.copyWith(enabled: on));
  }

  Future<void> toggleApp(String id, bool selected) async {
    final s = state.status;
    if (s == null) return;
    await _save(s.copyWith(appIds: selected ? {...s.appIds, id} : ({...s.appIds}..remove(id))));
  }

  Future<void> _save(ListenerStatus next) async {
    final previous = state.status;
    state = NotificationSettings(status: next, saving: true);
    try {
      await _bridge.configure(enabled: next.enabled, appIds: next.appIds);
      final fresh = await _bridge.status();
      if (ref.mounted) state = NotificationSettings(status: fresh);
    } catch (_) {
      if (ref.mounted) state = NotificationSettings(status: previous, error: 'Preferensi gagal disimpan di perangkat. Coba lagi.');
    }
  }

  Future<void> openListenerSettings() async {
    try {
      await _bridge.openListenerSettings();
    } catch (_) {
      if (ref.mounted) {
        state = NotificationSettings(status: state.status, error: 'Buka Pengaturan HP > Notifikasi > Akses notifikasi, lalu izinkan BMKG.');
      }
    }
  }

  Future<void> openBatterySettings() async {
    try {
      await _bridge.openBatterySettings();
    } catch (_) {
      if (ref.mounted) {
        state = NotificationSettings(status: state.status, error: 'Buka Pengaturan HP > Baterai > BMKG, lalu pilih Tidak dibatasi.');
      }
    }
  }

  /// "Kirim Sekarang" for buffered notifications.
  Future<void> sendNow() async {
    await ref.read(notificationSyncProvider).flush();
    await refresh();
  }
}

final notificationSettingsProvider = NotifierProvider<NotificationSettingsController, NotificationSettings>(NotificationSettingsController.new);
