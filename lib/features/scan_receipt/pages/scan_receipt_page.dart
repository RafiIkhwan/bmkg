import 'dart:io';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/router/app_routes.dart';
import '../../../core/services/ocr_service.dart';

/// Skema pertama pencatatan pengeluaran dari README: baca otomatis nota
/// untuk mendeteksi sumber rekening & detail transaksi.
///
/// Alur: ambil foto/pilih dari galeri -> OCR on-device mengekstrak teks ->
/// heuristik mengambil merchant/nominal/tanggal -> hasil dipakai untuk
/// mengisi form transaksi secara otomatis (termasuk deteksi jenis transaksi:
/// pengeluaran biasa atau transfer).
///
/// [OcrService] saat ini berupa stub (lihat core/services/ocr_service.dart)
/// — halaman ini sudah menyiapkan alur UI-nya, tinggal menyambungkan
/// implementasi OCR sesungguhnya.
class ScanReceiptPage extends StatefulWidget {
  const ScanReceiptPage({super.key});

  @override
  State<ScanReceiptPage> createState() => _ScanReceiptPageState();
}

class _ScanReceiptPageState extends State<ScanReceiptPage> {
  final OcrService _ocrService = MlKitOcrService();
  File? _imageFile;
  bool _isProcessing = false;
  String? _errorMessage;

  Future<void> _pickImage(ImageSource source) async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(source: source, imageQuality: 85);
    if (picked == null) return;
    setState(() {
      _imageFile = File(picked.path);
      _errorMessage = null;
    });
  }

  Future<void> _processReceipt() async {
    if (_imageFile == null) return;
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    try {
      final result = await _ocrService.scanReceipt(_imageFile!);
      // TODO: setelah OcrService terimplementasi, teruskan `result` ke
      // AddTransactionPage (mis. lewat extra data go_router) untuk
      // mengisi nominal/merchant/tanggal/rekening secara otomatis.
      if (mounted) context.push(AppRoutes.addTransaction, extra: result);
    } catch (e) {
      setState(() {
        _errorMessage = 'Pembacaan nota otomatis belum tersedia di build ini.\n'
            'Silakan lanjut dengan input manual.';
      });
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan Nota')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: _imageFile == null
                    ? const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.receipt_long_outlined,
                                size: 48, color: AppColors.textSecondary),
                            SizedBox(height: 8),
                            Text('Foto/pilih nota untuk dibaca otomatis'),
                          ],
                        ),
                      )
                    : Image.file(_imageFile!, fit: BoxFit.contain),
              ),
            ),
            if (_errorMessage != null) ...[
              const SizedBox(height: 12),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.expense),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickImage(ImageSource.camera),
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: const Text('Kamera'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickImage(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('Galeri'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _imageFile == null || _isProcessing ? null : _processReceipt,
              child: _isProcessing
                  ? const SizedBox(
                      height: 16,
                      width: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Proses Nota'),
            ),
            TextButton(
              onPressed: () => context.push(AppRoutes.addTransaction),
              child: const Text('Isi Manual Saja'),
            ),
          ],
        ),
      ),
    );
  }
}
