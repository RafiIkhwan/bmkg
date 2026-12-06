import 'dart:ui' show Rect;

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

/// Satu baris teks hasil OCR beserta kotaknya di foto.
typedef OcrLine = ({String text, Rect box});

/// OCR on-device (bmkg-platform-ocr-boundaries: tanpa API Vision/LLM berbayar). Di balik interface supaya mesin lain
/// (mis. non-GMS) bisa menggantikan ML Kit tanpa menyentuh layar.
abstract class OcrEngine {
  /// Teks mentah foto di [path], satu baris visual per baris teks.
  Future<String> recognize(String path);
}

/// Spatial Y-clustering: ML Kit sering memecah baris dua-kolom ("INDOMARET ...... 22.500") menjadi dua blok. Baris yang
/// pusat vertikalnya berada dalam setengah tinggi baris yang sama digabung (kiri ke kanan), lalu diurutkan atas ke bawah.
String clusterLinesByY(List<OcrLine> lines) {
  final sorted = [...lines]..sort((a, b) => a.box.center.dy.compareTo(b.box.center.dy));
  final rows = <List<OcrLine>>[];
  for (final line in sorted) {
    final row = rows.isEmpty ? null : rows.last;
    final first = row?.first;
    if (row != null && first != null && (line.box.center.dy - first.box.center.dy).abs() <= first.box.height * 0.5) {
      row.add(line);
    } else {
      rows.add([line]);
    }
  }
  return rows.map((r) => (r..sort((a, b) => a.box.left.compareTo(b.box.left))).map((l) => l.text.trim()).where((t) => t.isNotEmpty).join(' ')).where((t) => t.isNotEmpty).join('\n');
}

/// Google ML Kit Text Recognition (skrip Latin) + [clusterLinesByY].
class MlKitOcrEngine implements OcrEngine {
  @override
  Future<String> recognize(String path) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final result = await recognizer.processImage(InputImage.fromFilePath(path));
      return clusterLinesByY([
        for (final block in result.blocks)
          for (final line in block.lines) (text: line.text, box: line.boundingBox),
      ]);
    } finally {
      await recognizer.close();
    }
  }
}
