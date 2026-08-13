import 'dart:io';

import 'package:excel/excel.dart' as xls;
import 'package:path_provider/path_provider.dart';

import '../database/app_database.dart';

/// Mengekspor daftar transaksi ke file .xlsx yang bisa dibagikan atau
/// disinkronkan ke Google Sheets / Excel.
///
/// Untuk integrasi spreadsheet yang lebih "live" (auto-sync dua arah ke
/// Google Sheets), tambahkan implementasi terpisah berbasis Google Sheets
/// API di sini (mis. `GoogleSheetsExportService implements ExportDestination`).
class ExportService {
  Future<File> exportTransactionsToExcel(List<Transaction> transactions) async {
    final workbook = xls.Excel.createExcel();
    final sheet = workbook['Transaksi'];

    sheet.appendRow([
      xls.TextCellValue('Tanggal'),
      xls.TextCellValue('Tipe'),
      xls.TextCellValue('Merchant/Catatan'),
      xls.TextCellValue('Nominal'),
      xls.TextCellValue('Sumber Pencatatan'),
    ]);

    for (final trx in transactions) {
      sheet.appendRow([
        xls.TextCellValue(trx.date.toIso8601String()),
        xls.TextCellValue(trx.type.name),
        xls.TextCellValue(trx.merchantName ?? trx.note ?? '-'),
        xls.DoubleCellValue(trx.amount),
        xls.TextCellValue(trx.source.name),
      ]);
    }

    final dir = await getApplicationDocumentsDirectory();
    final fileName = 'bmkg_transaksi_${DateTime.now().millisecondsSinceEpoch}.xlsx';
    final file = File('${dir.path}/$fileName');

    final bytes = workbook.encode();
    if (bytes == null) {
      throw StateError('Gagal meng-encode file Excel.');
    }
    return file.writeAsBytes(bytes);
  }
}
