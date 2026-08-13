import 'dart:io';

/// Hasil ekstraksi data dari foto nota/struk.
class ReceiptScanResult {
  const ReceiptScanResult({
    required this.rawText,
    this.merchantName,
    this.totalAmount,
    this.transactionDate,
    this.isTransfer = false,
  });

  final String rawText;
  final String? merchantName;
  final double? totalAmount;
  final DateTime? transactionDate;

  /// True bila nota terdeteksi sebagai bukti transfer (bukan struk belanja).
  final bool isTransfer;
}

/// Abstraksi untuk mengekstrak data transaksi dari foto nota/struk.
///
/// Implementasi default sebaiknya memakai OCR on-device
/// (`google_mlkit_text_recognition`) untuk membaca teks mentah, lalu
/// menerapkan heuristik/regex (atau model ringan) untuk mengambil nama
/// merchant, nominal total, dan tanggal. Implementasi ini bisa diganti nanti
/// dengan parser berbasis cloud OCR/LLM untuk akurasi yang lebih tinggi.
abstract class OcrService {
  Future<ReceiptScanResult> scanReceipt(File imageFile);
}

/// TODO: implementasikan memakai google_mlkit_text_recognition + heuristik
/// parsing (regex nominal "Total/Grand Total", tanggal, nama merchant di
/// baris pertama, dsb).
class MlKitOcrService implements OcrService {
  @override
  Future<ReceiptScanResult> scanReceipt(File imageFile) {
    throw UnimplementedError(
      'MlKitOcrService.scanReceipt belum diimplementasikan.',
    );
  }
}
