import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/api.dart';

/// In-app update (spec B 27): manifest is re-validated on the client and the installer is
/// only opened after the downloaded APK's SHA-256 matches the manifest exactly (fail-closed).

class InstalledVersion {
  const InstalledVersion(this.version, this.buildNumber);
  final String version;
  final int buildNumber;
}

class UpdateManifest {
  const UpdateManifest({
    required this.latestVersion,
    required this.latestBuildNumber,
    required this.minSupportedVersion,
    required this.downloadUrl,
    required this.sha256,
    required this.changelog,
    required this.forceUpdate,
  });
  final String latestVersion;
  final int latestBuildNumber;
  final String minSupportedVersion;
  final Uri downloadUrl;
  final String sha256;
  final List<String> changelog;
  final bool forceUpdate;
}

sealed class UpdateCheckResult {
  const UpdateCheckResult();
}

/// Installed version is the newest the manifest offers.
class UpdateUpToDate extends UpdateCheckResult {
  const UpdateUpToDate();
}

/// Manifest not configured or invalid: no offer. Manual checks show a message; auto checks stay silent.
class UpdateUnavailable extends UpdateCheckResult {
  const UpdateUnavailable();
}

class UpdateAvailable extends UpdateCheckResult {
  const UpdateAvailable(this.manifest, {required this.mandatory});
  final UpdateManifest manifest;
  final bool mandatory;
}

class UpdateCheckFailed extends UpdateCheckResult {
  const UpdateCheckFailed(this.error);
  final ApiException error;
}

enum UpdateFailureKind { permissionNeeded, downloadFailed, verificationFailed, installerFailed, cancelled }

class UpdateFailure implements Exception {
  const UpdateFailure(this.kind);
  final UpdateFailureKind kind;
}

/// Android native side (`id.bmkg/app_update`): install permission, settings, FileProvider installer.
abstract interface class AppUpdateNative {
  Future<bool> canInstallPackages();
  Future<void> openInstallSettings();
  Future<void> installApk(String path);
}

class MethodChannelAppUpdateNative implements AppUpdateNative {
  const MethodChannelAppUpdateNative([this._channel = const MethodChannel('id.bmkg/app_update')]);
  final MethodChannel _channel;

  @override
  Future<bool> canInstallPackages() async => await _channel.invokeMethod<bool>('canInstallPackages') ?? false;

  @override
  Future<void> openInstallSettings() => _channel.invokeMethod<void>('openInstallSettings');

  @override
  Future<void> installApk(String path) => _channel.invokeMethod<void>('installApk', {'path': path});
}

/// Throttle/dismissal persistence (secure storage in production, memory in tests).
abstract interface class UpdateStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class SecureUpdateStorage implements UpdateStorage {
  const SecureUpdateStorage([this._storage = const FlutterSecureStorage()]);
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);
}

/// Parses `MAJOR.MINOR.PATCH` numerics; null when not exactly that shape.
@visibleForTesting
List<int>? parseSemver(String value) {
  final match = RegExp(r'^(\d+)\.(\d+)\.(\d+)$').firstMatch(value);
  if (match == null) return null;
  // tryParse: a giant component (beyond Dart int range) is an invalid manifest, not a throw (sweep B1).
  final parts = [for (var i = 1; i <= 3; i++) int.tryParse(match.group(i)!)];
  return parts.any((v) => v == null) ? null : parts.cast<int>();
}

@visibleForTesting
int compareSemver(String a, String b) {
  final pa = parseSemver(a) ?? const [0, 0, 0];
  final pb = parseSemver(b) ?? const [0, 0, 0];
  for (var i = 0; i < 3; i++) {
    if (pa[i] != pb[i]) return pa[i].compareTo(pb[i]);
  }
  return 0;
}

/// Client-side manifest validation (spec B 27.2.3). Any failure = no offer, nothing is shown or downloaded.
@visibleForTesting
UpdateManifest? validateManifest(Map<String, dynamic> j) {
  if (j['manifestConfigured'] != true) return null;
  final latestVersion = j['latestVersion'];
  final minSupported = j['minSupportedVersion'];
  final build = j['latestBuildNumber'];
  final urlRaw = j['downloadUrl'];
  final sha = j['sha256'];
  final changelogRaw = j['changelog'];
  final force = j['forceUpdate'];
  if (latestVersion is! String || parseSemver(latestVersion) == null) return null;
  if (minSupported is! String || parseSemver(minSupported) == null) return null;
  if (build is! int || build <= 0) return null;
  if (urlRaw is! String) return null;
  final url = Uri.tryParse(urlRaw);
  if (url == null || url.scheme != 'https' || url.host.isEmpty || url.userInfo.isNotEmpty) return null;
  if (!url.path.toLowerCase().endsWith('.apk')) return null;
  if (sha is! String || !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sha)) return null;
  if (changelogRaw is! List) return null;
  if (force is! bool) return null;
  return UpdateManifest(
    latestVersion: latestVersion,
    latestBuildNumber: build,
    minSupportedVersion: minSupported,
    downloadUrl: url,
    sha256: sha.toLowerCase(),
    changelog: [
      for (final e in changelogRaw)
        if (e is String) e,
    ],
    forceUpdate: force,
  );
}

class AppUpdateService {
  AppUpdateService({
    required this._dio,
    Future<InstalledVersion> Function()? installedVersionLoader,
    Future<Directory> Function()? tempDirProvider,
    AppUpdateNative? native,
    UpdateStorage? storage,
    DateTime Function()? now,
  }) : _installedVersionLoader = installedVersionLoader ?? _fromPackageInfo,
       _tempDirProvider = tempDirProvider ?? getTemporaryDirectory,
       _native = native ?? const MethodChannelAppUpdateNative(),
       _storage = storage ?? const SecureUpdateStorage(),
       _now = now ?? DateTime.now;

  final Dio _dio;
  final Future<InstalledVersion> Function() _installedVersionLoader;
  final Future<Directory> Function() _tempDirProvider;
  final AppUpdateNative _native;
  final UpdateStorage _storage;
  final DateTime Function() _now;

  static const lastCheckKey = 'app_update_last_check_ms';
  static const dismissedBuildKey = 'app_update_dismissed_build';
  static const autoCheckInterval = Duration(hours: 12);

  static Future<InstalledVersion> _fromPackageInfo() async {
    final info = await PackageInfo.fromPlatform();
    return InstalledVersion(info.version, int.tryParse(info.buildNumber) ?? 0);
  }

  Future<InstalledVersion> installedVersion() => _installedVersionLoader();

  Future<bool> canInstallPackages() => _native.canInstallPackages();
  Future<void> openInstallSettings() => _native.openInstallSettings();

  /// Fetches and validates the public manifest. No auth header: [_dio] has no auth interceptor.
  Future<UpdateCheckResult> check() async {
    final InstalledVersion installed;
    try {
      installed = await installedVersion();
    } catch (e) {
      return UpdateCheckFailed(ApiException.from(e));
    }
    final Map<String, dynamic> data;
    try {
      final res = await _dio.get<Map<String, dynamic>>('/app/version', queryParameters: {'platform': 'android'});
      data = res.data ?? const {};
    } catch (e) {
      return UpdateCheckFailed(ApiException.from(e));
    }
    // check() never throws to its caller (sweep B1): any manifest oddity is a closed result.
    try {
      final manifest = validateManifest(data);
      if (manifest == null) return const UpdateUnavailable();
      final cmp = compareSemver(manifest.latestVersion, installed.version);
      final newer = cmp > 0 || (cmp == 0 && manifest.latestBuildNumber > installed.buildNumber);
      if (!newer) return const UpdateUpToDate();
      final mandatory = manifest.forceUpdate || compareSemver(installed.version, manifest.minSupportedVersion) < 0;
      return UpdateAvailable(manifest, mandatory: mandatory);
    } catch (_) {
      return const UpdateUnavailable();
    }
  }

  Future<Directory> _updatesDir() async {
    final temp = await _tempDirProvider();
    final dir = Directory('${temp.path}/updates');
    await dir.create(recursive: true);
    return dir;
  }

  /// Downloads, verifies SHA-256 (streaming), then opens the OS installer. Any failure deletes
  /// the partial/unverified file and never opens the installer (spec B 27.5).
  Future<void> downloadAndInstall(
    UpdateManifest manifest, {
    void Function(int received, int total)? onProgress,
    void Function()? onVerifying,
    CancelToken? cancelToken,
  }) async {
    final bool canInstall;
    try {
      canInstall = await _native.canInstallPackages();
    } catch (_) {
      throw const UpdateFailure(UpdateFailureKind.permissionNeeded);
    }
    if (!canInstall) {
      throw const UpdateFailure(UpdateFailureKind.permissionNeeded);
    }
    final Directory dir;
    try {
      dir = await _updatesDir();
    } catch (_) {
      throw const UpdateFailure(UpdateFailureKind.downloadFailed);
    }
    final part = File('${dir.path}/bmkg-update-${manifest.latestVersion}+${manifest.latestBuildNumber}.apk.part');
    final apk = File('${dir.path}/bmkg-update-${manifest.latestVersion}+${manifest.latestBuildNumber}.apk');
    Future<void> deletePart() async {
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
    }

    try {
      await _dio.download(
        manifest.downloadUrl.toString(),
        part.path,
        cancelToken: cancelToken,
        onReceiveProgress: onProgress,
        options: Options(receiveTimeout: const Duration(minutes: 10)),
      );
    } on DioException catch (e) {
      await deletePart();
      throw UpdateFailure(e.type == DioExceptionType.cancel ? UpdateFailureKind.cancelled : UpdateFailureKind.downloadFailed);
    } catch (_) {
      await deletePart();
      throw const UpdateFailure(UpdateFailureKind.downloadFailed);
    }
    try {
      onVerifying?.call();
    } catch (_) {
      await deletePart();
      throw const UpdateFailure(UpdateFailureKind.downloadFailed);
    }
    final Digest digest;
    try {
      digest = await sha256.bind(part.openRead()).first;
    } catch (_) {
      // Missing/corrupt partial file while hashing: verification failure, never raw (sweep B1).
      await deletePart();
      throw const UpdateFailure(UpdateFailureKind.verificationFailed);
    }
    if (digest.toString().toLowerCase() != manifest.sha256) {
      await deletePart();
      throw const UpdateFailure(UpdateFailureKind.verificationFailed);
    }
    try {
      if (await apk.exists()) await apk.delete();
      await part.rename(apk.path);
    } catch (_) {
      await deletePart();
      throw const UpdateFailure(UpdateFailureKind.downloadFailed);
    }
    try {
      await _native.installApk(apk.path);
    } catch (_) {
      throw const UpdateFailure(UpdateFailureKind.installerFailed);
    }
  }

  /// Removes leftover `.apk`/`.part` files from earlier downloads. Fail-soft.
  Future<void> cleanupUpdates() async {
    try {
      final temp = await _tempDirProvider();
      final dir = Directory('${temp.path}/updates');
      if (!await dir.exists()) return;
      await for (final entity in dir.list()) {
        if (entity is File && (entity.path.endsWith('.apk') || entity.path.endsWith('.part'))) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {
      // Startup cleanup must never block the app.
    }
  }

  Future<void> dismiss(int buildNumber) async {
    try {
      await _storage.write(dismissedBuildKey, '$buildNumber');
    } catch (_) {}
  }

  /// Throttled automatic check (spec B 27.4): at most once per 12 hours, silent on any failure.
  /// Returns the offer to present, or null. The throttle stamp updates even when the check fails.
  Future<UpdateAvailable?> autoCheck() async {
    await cleanupUpdates();
    final int? lastMs;
    final int? dismissed;
    try {
      lastMs = int.tryParse(await _storage.read(lastCheckKey) ?? '');
      dismissed = int.tryParse(await _storage.read(dismissedBuildKey) ?? '');
    } catch (_) {
      return null;
    }
    final nowMs = _now().millisecondsSinceEpoch;
    if (lastMs != null && nowMs - lastMs < autoCheckInterval.inMilliseconds) return null;
    try {
      await _storage.write(lastCheckKey, '$nowMs');
    } catch (_) {
      return null;
    }
    final result = await check();
    if (result is! UpdateAvailable) return null;
    if (!result.mandatory && dismissed == result.manifest.latestBuildNumber) return null;
    return result;
  }
}

/// Plain client for the public version endpoint: same base URL/timeouts as [dioProvider],
/// deliberately without the auth interceptor so no token is sent on the update path.
final appUpdateServiceProvider = Provider<AppUpdateService>((ref) {
  final dio = Dio(BaseOptions(baseUrl: apiBaseUrl, connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 15)));
  return AppUpdateService(dio: dio);
});
