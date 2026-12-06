import 'package:material_ui/material_ui.dart';

import 'buttons.dart';
import 'icons.dart';
import 'theme.dart';
import 'tokens.dart';

/// Bottom sheet standar BMKG: radius 24 di atas, handle, aman terhadap keyboard, tinggi maks 90% layar.
/// Latar mengikuti `bottomSheetTheme` agar perubahan tema ikut terinterpolasi mulus.
Future<T?> showBmkgBottomSheet<T>(BuildContext context, {required WidgetBuilder builder, bool dismissible = true}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  isDismissible: dismissible,
  enableDrag: dismissible,
  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
  builder: (ctx) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const _Handle(),
      Flexible(child: builder(ctx)),
    ],
  ),
);

class _Handle extends StatelessWidget {
  const _Handle();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 4),
    child: Container(
      width: 36,
      height: 4,
      decoration: BoxDecoration(color: context.bmkg.borderControl, borderRadius: BorderRadius.circular(2)),
    ),
  );
}

/// Kerangka isi sheet berformulir: judul (plus aksi [trailing]), field, padding aman keyboard.
class BmkgSheetBody extends StatelessWidget {
  const BmkgSheetBody({super.key, required this.title, required this.children, this.formKey, this.trailing});

  final String title;
  final List<Widget> children;
  final GlobalKey<FormState>? formKey;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    // SingleChildScrollView (bukan ListView): saat isi muat, ia tidak merebut gestur geser-ke-bawah dari sheet.
    final list = SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(header: true, child: Text(title, style: BmkgText.headingSection(c.textPrimary))),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: formKey == null ? list : Form(key: formKey, child: list),
      ),
    );
  }
}

/// Tier 4: konfirmasi di zona ibu jari untuk aksi penting/destruktif (hapus transaksi, keluar akun, arsipkan dompet, ...).
/// Mengembalikan true bila dikonfirmasi; tutup lewat `Batal`, geser, atau ketuk di luar = false.
Future<bool> showBmkgConfirmSheet(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Batal',
  bool destructive = false,
  String? icon,
}) async {
  final result = await showBmkgBottomSheet<bool>(
    context,
    builder: (ctx) => BmkgConfirmSheetBody(
      title: title,
      message: message,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      destructive: destructive,
      icon: icon ?? (destructive ? BmkgIcons.trash : BmkgIcons.infoCircle),
      onConfirm: () => Navigator.of(ctx).pop(true),
      onCancel: () => Navigator.of(ctx).pop(false),
    ),
  );
  return result ?? false;
}

/// Sheet peringatan tunggal (1 tombol aksi, mis. menolak transaksi yang membuat saldo minus).
Future<void> showBmkgAlertSheet(
  BuildContext context, {
  required String title,
  required String message,
  String buttonLabel = 'Mengerti',
  bool destructive = true,
  String icon = BmkgIcons.dangerTriangle,
}) => showBmkgBottomSheet<void>(
  context,
  builder: (ctx) {
    final c = ctx.bmkg;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  color: destructive ? c.expenseBg : c.warningBg,
                  shape: ContinuousRectangleBorder(borderRadius: BorderRadius.circular(22)),
                ),
                child: ExcludeSemantics(
                  child: BmkgIcon(icon, role: BmkgIconRole.content, size: 28, color: destructive ? c.expenseText : c.warningText),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(title, textAlign: TextAlign.center, style: BmkgText.headingSection(c.textPrimary)),
            const SizedBox(height: 6),
            Text(message, textAlign: TextAlign.center, style: BmkgText.body(c.textSecondary)),
            const SizedBox(height: 24),
            BmkgButton(label: buttonLabel, onPressed: () => Navigator.of(ctx).pop()),
          ],
        ),
      ),
    );
  },
);

/// Isi [showBmkgConfirmSheet]; dipisah agar bisa ditampilkan langsung (Figma/test).
class BmkgConfirmSheetBody extends StatelessWidget {
  const BmkgConfirmSheetBody({
    super.key,
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.cancelLabel,
    required this.destructive,
    required this.icon,
    required this.onConfirm,
    required this.onCancel,
  });

  final String title;
  final String message;
  final String confirmLabel;
  final String cancelLabel;
  final bool destructive;
  final String icon;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  color: destructive ? c.expenseBg : c.brandSoft,
                  shape: ContinuousRectangleBorder(borderRadius: BorderRadius.circular(22)),
                ),
                child: ExcludeSemantics(
                  child: BmkgIcon(icon, role: BmkgIconRole.content, size: 28, color: destructive ? c.expenseText : c.brandPrimary),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(title, textAlign: TextAlign.center, style: BmkgText.headingSection(c.textPrimary)),
            const SizedBox(height: 6),
            Text(message, textAlign: TextAlign.center, style: BmkgText.body(c.textSecondary)),
            const SizedBox(height: 24),
            BmkgButton(label: confirmLabel, onPressed: onConfirm, variant: destructive ? BmkgButtonVariant.destructive : BmkgButtonVariant.primary),
            const SizedBox(height: 8),
            BmkgButton(label: cancelLabel, onPressed: onCancel, variant: BmkgButtonVariant.ghost),
          ],
        ),
      ),
    );
  }
}

/// Satu-satunya dialog terpusat: Sesi Berakhir (401). Tidak bisa ditutup; satu tombol `Masuk Lagi`.
Future<void> showBmkgSessionExpiredModal(BuildContext context, {required VoidCallback onLogin}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  barrierColor: context.bmkg.bgScrim,
  builder: (ctx) {
    final c = ctx.bmkg;
    return PopScope(
      canPop: false,
      child: Dialog(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  color: c.brandSoft,
                  shape: ContinuousRectangleBorder(borderRadius: BorderRadius.circular(26)),
                ),
                child: ExcludeSemantics(
                  child: BmkgIcon(BmkgIcons.lockKeyhole, role: BmkgIconRole.content, size: 32, color: c.brandPrimary),
                ),
              ),
              const SizedBox(height: 16),
              Text('Sesi kamu berakhir', textAlign: TextAlign.center, style: BmkgText.headingScreen(c.textPrimary)),
              const SizedBox(height: 8),
              Text('Demi keamanan data keuanganmu, silakan masuk lagi. Kamu akan kembali ke layar ini setelah masuk.', textAlign: TextAlign.center, style: BmkgText.body(c.textSecondary)),
              const SizedBox(height: 24),
              BmkgButton(
                label: 'Masuk Lagi',
                onPressed: () {
                  Navigator.pop(ctx);
                  onLogin();
                },
              ),
            ],
          ),
        ),
      ),
    );
  },
);
