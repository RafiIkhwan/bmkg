import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

/// Device theme preference: Light / Dark / System. Read once at startup (see main) to avoid a theme flash.
class ThemePrefs {
  ThemePrefs({this.mode = ThemeMode.system, this.storage});
  static const _key = 'theme_mode';
  final ThemeMode mode;
  final FlutterSecureStorage? storage;

  static Future<ThemePrefs> load([FlutterSecureStorage storage = const FlutterSecureStorage()]) async {
    try {
      final raw = await storage.read(key: _key);
      return ThemePrefs(mode: ThemeMode.values.where((m) => m.name == raw).firstOrNull ?? ThemeMode.system, storage: storage);
    } catch (_) {
      return ThemePrefs(storage: storage); // unreadable store: follow system, still try to save later
    }
  }

  Future<void> save(ThemeMode mode) async {
    try {
      await storage?.write(key: _key, value: mode.name);
    } catch (_) {
      // Choice already applied in memory; failing to persist must not break the UI.
    }
  }
}

/// Overridden in main() with the stored value; default (memory only) is for tests.
final themePrefsProvider = Provider<ThemePrefs>((ref) => ThemePrefs());

class ThemeModeController extends Notifier<ThemeMode> {
  @override
  ThemeMode build() => ref.watch(themePrefsProvider).mode;

  void set(ThemeMode mode) {
    if (mode == state) return;
    state = mode;
    unawaited(ref.read(themePrefsProvider).save(mode));
  }
}

final themeModeProvider = NotifierProvider<ThemeModeController, ThemeMode>(ThemeModeController.new);

String themeModeLabel(ThemeMode mode) => switch (mode) {
  ThemeMode.light => 'Terang',
  ThemeMode.dark => 'Gelap',
  ThemeMode.system => 'Sistem',
};
