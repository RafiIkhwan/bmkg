import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../design_system/buttons.dart';
import '../../design_system/cards.dart';
import '../../design_system/feedback.dart';
import '../../design_system/icons.dart';
import '../../design_system/theme.dart';
import '../../design_system/tokens.dart';
import '../../core/api.dart';
import '../../core/privacy.dart';
import 'inbox_repository.dart';

/// FR-007 receipt photo, fetched through the authorised endpoint (never a public URL).
/// Tap to enlarge. With Hide Balance on, the thumbnail is blurred because a receipt shows amounts.
class ReceiptPhotoCard extends ConsumerWidget {
  const ReceiptPhotoCard({super.key, required this.receipt, this.height = 200});
  final ReceiptRef receipt;
  final double height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.bmkg;
    final async = ref.watch(receiptProvider(receipt));
    final hidden = ref.watch(hideBalanceProvider);
    final radius = BorderRadius.circular(BmkgRadius.r12);
    Widget fallback(String message, {bool retry = true}) => Container(
      height: height,
      padding: const EdgeInsets.all(BmkgSpace.s16),
      decoration: BoxDecoration(color: c.bgSubtle, borderRadius: radius),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          BmkgIcon(BmkgIcons.gallery, role: BmkgIconRole.content, size: 32, color: c.textMuted),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400),
          ),
          if (retry) BmkgButton(label: 'Coba Lagi', variant: BmkgButtonVariant.ghost, size: BmkgButtonSize.sm, expand: false, onPressed: () => ref.invalidate(receiptProvider(receipt))),
        ],
      ),
    );

    return BmkgCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Foto Struk', style: BmkgText.headingSection(c.textPrimary))),
              BmkgIcon(BmkgIcons.lock, size: 14, color: c.textSecondary),
              const SizedBox(width: 4),
              Text('Hanya kamu', style: BmkgText.caption(c.textSecondary)),
            ],
          ),
          const SizedBox(height: BmkgSpace.s12),
          switch (async) {
            AsyncValue(:final value?) => Semantics(
              container: true,
              button: true,
              label: 'Foto struk, ketuk untuk memperbesar',
              child: InkWell(
                borderRadius: radius,
                onTap: () => openReceiptViewer(context, value),
                child: ClipRRect(
                  borderRadius: radius,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      ImageFiltered(
                        enabled: hidden,
                        imageFilter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                        child: Image.memory(
                          value,
                          height: height,
                          width: double.infinity,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => fallback('File foto struk rusak dan tidak bisa ditampilkan.', retry: false),
                        ),
                      ),
                      if (hidden)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(color: c.bgSurface, borderRadius: BorderRadius.circular(BmkgRadius.full)),
                          child: Text('Disamarkan · ketuk untuk melihat', style: BmkgText.caption(c.textPrimary)),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            AsyncValue(:final error?) => fallback(
              ApiException.from(error).status == 404 ? 'Foto struk sudah tidak tersedia di server.' : 'Foto struk gagal dimuat. Periksa koneksi lalu coba lagi.',
              retry: ApiException.from(error).status != 404,
            ),
            _ => Semantics(
              label: 'Memuat foto struk',
              container: true,
              child: BmkgSkeleton(height: height),
            ),
          },
          const SizedBox(height: 8),
          Text('Ketuk foto untuk memperbesar. Tersimpan privat di server.', style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400)),
        ],
      ),
    );
  }
}

/// Full-screen pinch-to-zoom viewer.
Future<void> openReceiptViewer(BuildContext context, Uint8List bytes) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    fullscreenDialog: true,
    builder: (c) => Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: Center(
              child: InteractiveViewer(
                minScale: 1,
                maxScale: 5,
                child: Semantics(
                  label: 'Foto struk',
                  image: true,
                  child: Image.memory(bytes, fit: BoxFit.contain),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(BmkgSpace.s4),
              child: BmkgIconButton(icon: BmkgIcons.close, semanticLabel: 'Tutup', style: BmkgIconButtonStyle.onBrand, onPressed: () => Navigator.pop(c)),
            ),
          ),
        ],
      ),
    ),
  ),
);
