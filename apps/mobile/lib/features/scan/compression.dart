import 'dart:typed_data';

/// FR-007 / bmkg-core-safety: a receipt photo leaves the phone only at <= 500 KB.
const maxReceiptBytes = 500 * 1024;

/// Shorter side in px and JPEG quality, from sharpest to smallest. Receipt text stays legible at
/// 720 px; a 10+ MB original goes through the same steps (decode and scale happen natively).
const compressionSteps = [(1600, 82), (1600, 70), (1280, 70), (1280, 58), (1024, 55), (900, 50), (720, 45), (600, 40)];

/// Encodes the photo with the shorter side at most [side] px and the given JPEG quality.
typedef ReceiptEncoder = Future<Uint8List?> Function(int side, int quality);

class CompressionFailed implements Exception {
  const CompressionFailed();
}

/// The sharpest encoding that fits in [limit] bytes. Throws [CompressionFailed] if none does.
Future<Uint8List> compressUnderLimit(ReceiptEncoder encode, {int limit = maxReceiptBytes}) async {
  for (final (side, quality) in compressionSteps) {
    final out = await encode(side, quality);
    if (out != null && out.isNotEmpty && out.length <= limit) return out;
  }
  throw const CompressionFailed();
}

/// "312 KB".
String formatKb(int bytes) => '${(bytes / 1024).ceil()} KB';
