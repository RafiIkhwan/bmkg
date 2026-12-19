import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bmkg/features/settings/app_update_service.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

final apkBytes = Uint8List.fromList(utf8.encode('fake-apk-bytes-for-hash-test'));
final apkSha = sha256.convert(apkBytes).toString();

Map<String, dynamic> manifestJson({
  String latestVersion = '1.0.2',
  int latestBuildNumber = 3,
  String minSupportedVersion = '1.0.0',
  String? downloadUrl = 'https://updates.example.test/bmkg-1.0.2.apk',
  String? sha,
  bool forceUpdate = false,
  bool configured = true,
  List<Object?> changelog = const ['Perbaikan laporan'],
}) => {
  'platform': 'android',
  'manifestConfigured': configured,
  'latestVersion': latestVersion,
  'latestBuildNumber': configured ? latestBuildNumber : null,
  'minSupportedVersion': minSupportedVersion,
  'downloadUrl': configured ? downloadUrl : null,
  'sha256': configured ? (sha ?? apkSha) : null,
  'changelog': changelog,
  'forceUpdate': forceUpdate,
};

class FakeUpdateServer implements HttpClientAdapter {
  FakeUpdateServer(this.manifest, {this.status = 200, this.apkStatus = 200, List<int>? bytes}) : bytes = bytes ?? apkBytes;
  Map<String, dynamic> manifest;
  int status;
  int apkStatus;
  List<int> bytes;
  final requests = <RequestOptions>[];
  var versionCalls = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    if (options.path == '/app/version') {
      versionCalls++;
      return ResponseBody.fromString(
        jsonEncode(manifest),
        status,
        headers: {
          'content-type': ['application/json'],
        },
      );
    }
    // APK download (absolute URL).
    return ResponseBody.fromBytes(
      bytes,
      apkStatus,
      headers: {
        'content-length': ['${bytes.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late Directory temp;
  late FakeAppUpdateNative native;
  late MemoryUpdateStorage storage;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('bmkg-update-test');
    native = FakeAppUpdateNative();
    storage = MemoryUpdateStorage();
  });
  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  AppUpdateService service(
    FakeUpdateServer server, {
    InstalledVersion installed = const InstalledVersion('1.0.1', 2),
    DateTime Function()? now,
    AppUpdateNative? nativeOverride,
    Future<Directory> Function()? tempDirProvider,
  }) {
    final dio = Dio(BaseOptions(baseUrl: 'https://api.example.test'))..httpClientAdapter = server;
    return AppUpdateService(
      dio: dio,
      installedVersionLoader: () async => installed,
      tempDirProvider: tempDirProvider ?? () async => temp,
      native: nativeOverride ?? native,
      storage: storage,
      now: now,
    );
  }

  group('perbandingan versi dan keputusan update', () {
    test('versi lebih baru tersedia, tidak mandatory', () async {
      final result = await service(FakeUpdateServer(manifestJson())).check();
      expect(result, isA<UpdateAvailable>());
      final available = result as UpdateAvailable;
      expect(available.mandatory, isFalse);
      expect(available.manifest.latestVersion, '1.0.2');
    });

    test('versi sama build lebih tinggi tersedia; build sama tidak', () async {
      final newer = await service(FakeUpdateServer(manifestJson(latestVersion: '1.0.1', latestBuildNumber: 3))).check();
      expect(newer, isA<UpdateAvailable>());
      final same = await service(FakeUpdateServer(manifestJson(latestVersion: '1.0.1', latestBuildNumber: 2))).check();
      expect(same, isA<UpdateUpToDate>());
    });

    test('server tertinggal tidak menawarkan update', () async {
      final result = await service(FakeUpdateServer(manifestJson(latestVersion: '1.0.0', latestBuildNumber: 99))).check();
      expect(result, isA<UpdateUpToDate>());
    });

    test('1.10.0 > 1.9.0 secara numerik', () async {
      final result = await service(FakeUpdateServer(manifestJson(latestVersion: '1.10.0')), installed: const InstalledVersion('1.9.0', 1)).check();
      expect(result, isA<UpdateAvailable>());
      expect(compareSemver('1.10.0', '1.9.0'), greaterThan(0));
    });

    test('mandatory dari minSupportedVersion dan forceUpdate', () async {
      final byMin = await service(FakeUpdateServer(manifestJson(minSupportedVersion: '1.0.2'))).check() as UpdateAvailable;
      expect(byMin.mandatory, isTrue);
      final byForce = await service(FakeUpdateServer(manifestJson(forceUpdate: true))).check() as UpdateAvailable;
      expect(byForce.mandatory, isTrue);
    });

    test('manifest belum terkonfigurasi = tidak ada tawaran', () async {
      final result = await service(FakeUpdateServer(manifestJson(configured: false))).check();
      expect(result, isA<UpdateUnavailable>());
    });

    test('cek tidak mengirim header Authorization', () async {
      final server = FakeUpdateServer(manifestJson());
      await service(server).check();
      expect(server.requests.single.headers.containsKey('Authorization'), isFalse);
      expect(server.requests.single.queryParameters['platform'], 'android');
    });

    test('error server = UpdateCheckFailed', () async {
      final result = await service(FakeUpdateServer(manifestJson(), status: 503)).check();
      expect(result, isA<UpdateCheckFailed>());
    });
  });

  group('validasi manifest fail-closed', () {
    final invalid = <String, Map<String, dynamic>>{
      'http bukan https': manifestJson(downloadUrl: 'http://updates.example.test/bmkg.apk'),
      'bukan .apk': manifestJson(downloadUrl: 'https://updates.example.test/bmkg.zip'),
      'userinfo': manifestJson(downloadUrl: 'https://user:pass@updates.example.test/bmkg.apk'),
      'hash pendek': manifestJson(sha: 'abc123'),
      'hash bukan hex': manifestJson(sha: 'z' * 64),
      'semver rusak': manifestJson(latestVersion: '1.0'),
      'minSupported rusak': manifestJson(minSupportedVersion: 'v1.0.0'),
      'build nol': manifestJson(latestBuildNumber: 0),
    };
    for (final entry in invalid.entries) {
      test(entry.key, () async {
        expect(validateManifest(entry.value), isNull);
        final result = await service(FakeUpdateServer(entry.value)).check();
        expect(result, isA<UpdateUnavailable>());
      });
    }

    test('changelog bukan string dibuang, hash huruf besar dinormalisasi', () {
      final m = validateManifest(manifestJson(sha: apkSha.toUpperCase(), changelog: ['Satu', 42, null, 'Dua']));
      expect(m, isNotNull);
      expect(m!.sha256, apkSha);
      expect(m.changelog, ['Satu', 'Dua']);
    });
  });

  group('unduh, verifikasi, installer', () {
    Future<UpdateManifest> availableManifest(FakeUpdateServer server) async => ((await service(server).check()) as UpdateAvailable).manifest;

    test('sukses: SHA cocok membuka installer, file .apk ada', () async {
      final server = FakeUpdateServer(manifestJson());
      final manifest = await availableManifest(server);
      final progress = <(int, int)>[];
      await service(server).downloadAndInstall(manifest, onProgress: (r, t) => progress.add((r, t)));
      expect(native.installedPaths, hasLength(1));
      expect(native.installedPaths.single, endsWith('bmkg-update-1.0.2+3.apk'));
      expect(File(native.installedPaths.single).existsSync(), isTrue);
      expect(progress, isNotEmpty);
    });

    test('hash tidak cocok: file dihapus, installer tidak dibuka', () async {
      final server = FakeUpdateServer(manifestJson(sha: 'a' * 64));
      final manifest = await availableManifest(server);
      await expectLater(
        service(server).downloadAndInstall(manifest),
        throwsA(isA<UpdateFailure>().having((e) => e.kind, 'kind', UpdateFailureKind.verificationFailed)),
      );
      expect(native.installedPaths, isEmpty);
      final updates = Directory('${temp.path}/updates');
      expect(updates.listSync().whereType<File>(), isEmpty);
    });

    test('izin instalasi belum ada: tidak mengunduh', () async {
      native.canInstall = false;
      final server = FakeUpdateServer(manifestJson());
      final manifest = await availableManifest(server);
      final before = server.requests.length;
      await expectLater(
        service(server).downloadAndInstall(manifest),
        throwsA(isA<UpdateFailure>().having((e) => e.kind, 'kind', UpdateFailureKind.permissionNeeded)),
      );
      expect(server.requests.length, before); // no download request
      expect(native.installedPaths, isEmpty);
    });

    test('batal menghapus .part dan tidak membuka installer', () async {
      final server = FakeUpdateServer(manifestJson());
      final manifest = await availableManifest(server);
      final cancel = CancelToken()..cancel();
      await expectLater(
        service(server).downloadAndInstall(manifest, cancelToken: cancel),
        throwsA(isA<UpdateFailure>().having((e) => e.kind, 'kind', UpdateFailureKind.cancelled)),
      );
      expect(native.installedPaths, isEmpty);
      final updates = Directory('${temp.path}/updates');
      if (updates.existsSync()) {
        expect(updates.listSync().where((e) => e.path.endsWith('.part')), isEmpty);
      }
    });

    test('unduhan gagal (404) menghapus parsial', () async {
      final server = FakeUpdateServer(manifestJson(), apkStatus: 404);
      final manifest = await availableManifest(server);
      await expectLater(
        service(server).downloadAndInstall(manifest),
        throwsA(isA<UpdateFailure>().having((e) => e.kind, 'kind', UpdateFailureKind.downloadFailed)),
      );
      expect(native.installedPaths, isEmpty);
    });

    test('B1 sweep: native/temp/hash/rename/installer melempar menjadi UpdateFailure berkind benar', () async {
      final server = FakeUpdateServer(manifestJson());
      final manifest = await availableManifest(server);
      Future<void> expectKind(Future<void> Function() run, UpdateFailureKind kind) =>
          expectLater(run(), throwsA(isA<UpdateFailure>().having((e) => e.kind, 'kind', kind)));

      await expectKind(
        () => service(server, nativeOverride: _ThrowingNative(canInstallThrows: true)).downloadAndInstall(manifest),
        UpdateFailureKind.permissionNeeded,
      );
      await expectKind(
        () => service(server, tempDirProvider: () async => throw const FileSystemException('no temp')).downloadAndInstall(manifest),
        UpdateFailureKind.downloadFailed,
      );
      // Hashing a partial file that vanished mid-verification.
      await expectKind(
        () => service(server).downloadAndInstall(
          manifest,
          onVerifying: () {
            for (final f in Directory('${temp.path}/updates').listSync().whereType<File>()) {
              f.deleteSync();
            }
          },
        ),
        UpdateFailureKind.verificationFailed,
      );
      // Rename target blocked by a directory of the same name.
      Directory('${temp.path}/updates/bmkg-update-1.0.2+3.apk').createSync(recursive: true);
      await expectKind(() => service(server).downloadAndInstall(manifest), UpdateFailureKind.downloadFailed);
      expect(
        Directory('${temp.path}/updates').listSync().where((e) => e.path.endsWith('.part')),
        isEmpty,
        reason: 'file parsial terhapus sesudah rename gagal',
      );
      Directory('${temp.path}/updates/bmkg-update-1.0.2+3.apk').deleteSync();
      await expectKind(
        () => service(server, nativeOverride: _ThrowingNative(installThrows: true)).downloadAndInstall(manifest),
        UpdateFailureKind.installerFailed,
      );
      expect(native.installedPaths, isEmpty, reason: 'installer fake tidak terpanggil tanpa verifikasi/izin');
    });
  });

  group('throttle, dismissal, pembersihan', () {
    test('cek otomatis maks 1x per 12 jam', () async {
      final server = FakeUpdateServer(manifestJson());
      final t0 = DateTime(2026, 12, 19, 8);
      expect(await service(server, now: () => t0).autoCheck(), isA<UpdateAvailable>());
      expect(server.versionCalls, 1);
      expect(await service(server, now: () => t0.add(const Duration(hours: 11))).autoCheck(), isNull);
      expect(server.versionCalls, 1);
      expect(await service(server, now: () => t0.add(const Duration(hours: 12))).autoCheck(), isA<UpdateAvailable>());
      expect(server.versionCalls, 2);
    });

    test('dismissal per build; mandatory mengabaikan dismissal', () async {
      final t0 = DateTime(2026, 12, 19, 8);
      await service(FakeUpdateServer(manifestJson()), now: () => t0).dismiss(3);
      expect(await service(FakeUpdateServer(manifestJson()), now: () => t0).autoCheck(), isNull);
      storage.values.remove(AppUpdateService.lastCheckKey);
      final mandatory = await service(FakeUpdateServer(manifestJson(forceUpdate: true)), now: () => t0).autoCheck();
      expect(mandatory, isA<UpdateAvailable>());
    });

    test('cek otomatis gagal tetap memperbarui throttle dan diam', () async {
      final server = FakeUpdateServer(manifestJson(), status: 500);
      final t0 = DateTime(2026, 12, 19, 8);
      expect(await service(server, now: () => t0).autoCheck(), isNull);
      expect(storage.values[AppUpdateService.lastCheckKey], '${t0.millisecondsSinceEpoch}');
    });

    test('pembersihan folder updates menghapus .apk/.part saja', () async {
      final dir = Directory('${temp.path}/updates')..createSync(recursive: true);
      File('${dir.path}/old.apk').writeAsStringSync('x');
      File('${dir.path}/old.apk.part').writeAsStringSync('x');
      File('${dir.path}/keep.txt').writeAsStringSync('x');
      await service(FakeUpdateServer(manifestJson())).cleanupUpdates();
      expect(File('${dir.path}/old.apk').existsSync(), isFalse);
      expect(File('${dir.path}/old.apk.part').existsSync(), isFalse);
      expect(File('${dir.path}/keep.txt').existsSync(), isTrue);
    });
  });

  group('model backend A toleran field absen', () {
    test('parseSemver ketat', () {
      expect(parseSemver('1.0.1'), [1, 0, 1]);
      expect(parseSemver('1.0'), isNull);
      expect(parseSemver('1.0.1-beta'), isNull);
      expect(parseSemver('a.b.c'), isNull);
    });

    test('B1 sweep: semver berkomponen raksasa = manifest tidak valid, check/autoCheck tidak melempar', () async {
      final giant = manifestJson(latestVersion: '99999999999999999999999.0.0');
      expect(parseSemver('99999999999999999999999.0.0'), isNull);
      expect(validateManifest(giant), isNull);
      expect(await service(FakeUpdateServer(giant)).check(), isA<UpdateUnavailable>());
      expect(await service(FakeUpdateServer(manifestJson(minSupportedVersion: '1.99999999999999999999999.0'))).check(), isA<UpdateUnavailable>());
      expect(await service(FakeUpdateServer(giant)).autoCheck(), isNull);
    });
  });
}

class _ThrowingNative implements AppUpdateNative {
  _ThrowingNative({this.canInstallThrows = false, this.installThrows = false});
  final bool canInstallThrows;
  final bool installThrows;
  @override
  Future<bool> canInstallPackages() async {
    if (canInstallThrows) throw StateError('native boom');
    return true;
  }

  @override
  Future<void> openInstallSettings() async => throw StateError('native boom');
  @override
  Future<void> installApk(String path) async {
    if (installThrows) throw StateError('native boom');
  }
}
