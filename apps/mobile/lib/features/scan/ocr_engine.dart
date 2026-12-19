
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

/// One OCR text line along with its bounding box in the photo.
typedef OcrLine = ({String text, Rect box});

/// On-device OCR (bmkg-platform-ocr-boundaries: no paid Vision/LLM APIs). Kept behind an interface so another engine
/// (e.g. non-GMS) can replace ML Kit without touching screens.
/// OCR failed on device. [code] is a safe diagnostic code, never receipt text.
class OcrFailure implements Exception {
  const OcrFailure(this.code);
  final String code;
}

abstract class OcrEngine {
  /// Raw text from the photo at [path], one visual line per text line.
  Future<String> recognize(String path);
}

/// Spatial Y-clustering: ML Kit often splits two-column lines ("INDOMARET ...... 22.500") into two blocks. Lines whose
/// vertical centers are within half a line height are merged (left to right), then sorted top to bottom.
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

/// Google ML Kit Text Recognition (Latin script) + [clusterLinesByY].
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
    } on PlatformException catch (e) {
      throw OcrFailure(e.code);
    } catch (_) {
      throw const OcrFailure('ocr_failed');
    } finally {
      await recognizer.close();
    }
  }
}
