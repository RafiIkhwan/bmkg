import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import 'compression.dart';
import 'ocr_engine.dart';

/// Camera or gallery access refused. [permanent]: the OS will not ask again (only Settings helps).
class ScanPermissionDenied implements Exception {
  const ScanPermissionDenied({required this.camera, this.permanent = false});
  final bool camera;
  final bool permanent;
}

/// No usable camera (emulator, broken hardware); the gallery still works.
class CameraUnavailable implements Exception {
  const CameraUnavailable();
}

/// Live viewfinder for SCR-04.
abstract class ReceiptCamera {
  /// Throws [ScanPermissionDenied] or [CameraUnavailable].
  Future<void> initialize();
  Widget buildPreview();

  /// Path of the captured photo.
  Future<String> takePicture();

  /// Lampu senter (`FlashMode.torch`) untuk struk di tempat gelap. Mengembalikan true bila kini menyala;
  /// false bila perangkat tidak punya lampu atau gagal menyalakannya (tidak pernah melempar).
  Future<bool> setTorch(bool on);
  Future<void> dispose();
}

/// Device side of Scan Nota, behind an interface so widget tests run without camera or ML Kit.
abstract class ScanServices {
  ReceiptCamera createCamera();

  /// Null when the user closed the picker. Throws [ScanPermissionDenied] (camera: false).
  Future<String?> pickFromGallery();

  /// On-device OCR (Google ML Kit, Latin script). No paid cloud API is involved.
  Future<String> recognizeText(String path);

  /// JPEG <= 500 KB. Throws [CompressionFailed].
  Future<Uint8List> compress(String path);
  Future<void> openAppSettings();
}

class _PluginCamera implements ReceiptCamera {
  CameraController? _controller;

  @override
  Future<void> initialize() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) throw const CameraUnavailable();
      final back = cameras.where((c) => c.lensDirection == CameraLensDirection.back).firstOrNull ?? cameras.first;
      // No audio: Scan Nota never records sound, so no microphone prompt either.
      final controller = CameraController(back, ResolutionPreset.high, enableAudio: false, imageFormatGroup: ImageFormatGroup.jpeg);
      _controller = controller;
      await controller.initialize();
    } on CameraException catch (e) {
      switch (e.code) {
        case 'CameraAccessDenied':
          throw const ScanPermissionDenied(camera: true);
        case 'CameraAccessDeniedWithoutPrompt' || 'CameraAccessRestricted':
          throw const ScanPermissionDenied(camera: true, permanent: true);
        default:
          throw const CameraUnavailable();
      }
    }
  }

  @override
  Widget buildPreview() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return const ColoredBox(color: Colors.black);
    final preview = c.value.previewSize;
    if (preview == null) return CameraPreview(c);
    // Isi penuh layar (BoxFit.cover) tanpa bar hitam letterbox di atas/bawah yang memotong posisi tombol.
    return LayoutBuilder(
      builder: (_, constraints) {
        final portrait = constraints.maxHeight >= constraints.maxWidth;
        final w = portrait ? math.min(preview.width, preview.height) : math.max(preview.width, preview.height);
        final h = portrait ? math.max(preview.width, preview.height) : math.min(preview.width, preview.height);
        return ClipRect(
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(width: w, height: h, child: CameraPreview(c)),
          ),
        );
      },
    );
  }

  @override
  Future<String> takePicture() async => (await _controller!.takePicture()).path;

  @override
  Future<bool> setTorch(bool on) async {
    try {
      await _controller?.setFlashMode(on ? FlashMode.torch : FlashMode.off);
      return on && _controller != null;
    } on CameraException {
      return false;
    }
  }

  @override
  Future<void> dispose() async {
    final c = _controller;
    _controller = null;
    await c?.dispose();
  }
}

class DeviceScanServices implements ScanServices {
  DeviceScanServices({OcrEngine? ocr}) : _ocr = ocr ?? MlKitOcrEngine();
  final OcrEngine _ocr;

  @override
  ReceiptCamera createCamera() => _PluginCamera();

  @override
  Future<String?> pickFromGallery() async {
    try {
      // The system photo picker needs no storage permission on recent Android and iOS.
      return (await ImagePicker().pickImage(source: ImageSource.gallery, requestFullMetadata: false))?.path;
    } on PlatformException catch (e) {
      if (e.code.contains('access_denied')) throw const ScanPermissionDenied(camera: false, permanent: true);
      rethrow;
    }
  }

  @override
  Future<String> recognizeText(String path) => _ocr.recognize(path);

  @override
  Future<Uint8List> compress(String path) => compressUnderLimit(
    // keepExif: false drops metadata such as GPS location before upload.
    (side, quality) => FlutterImageCompress.compressWithFile(path, minWidth: side, minHeight: side, quality: quality, keepExif: false),
  );

  @override
  Future<void> openAppSettings() => openOsAppSettings();
}

final scanServicesProvider = Provider<ScanServices>((ref) => DeviceScanServices());
