import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/mail_app.dart';
import '../../design_system/buttons.dart';
import '../../design_system/cards.dart';
import '../../design_system/feedback.dart';
import '../../design_system/icons.dart';
import '../../design_system/theme.dart';
import '../../design_system/tokens.dart';

final _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

String? validateEmail(String? v) => (v == null || !_emailPattern.hasMatch(v.trim())) ? 'Masukkan email yang valid, mis. nama@email.com.' : null;
String? validateNewPassword(String? v) => (v == null || v.length < 8) ? 'Kata sandi minimal 8 karakter.' : null;
String? requiredField(String? v, String label) => (v == null || v.trim().isEmpty) ? '$label wajib diisi.' : null;

/// Judul galat untuk layar auth: judul dari API bila ada, kalau tidak dari kode (rumus `[Apa terjadi] + [Penyebab] + [Solusi]`).
String authErrorTitle(ApiException e) =>
    e.title ??
    switch (e.code) {
      'INVALID_CREDENTIALS' => 'Email atau kata sandi salah',
      'EMAIL_NOT_INVITED' => 'Email belum diundang',
      'INVITE_INVALID' => 'Link undangan tidak dikenali',
      'INVITE_EXPIRED' => 'Link undangan kedaluwarsa',
      'INVITE_ALREADY_USED' => 'Akun sudah aktif',
      'RESET_TOKEN_INVALID' => 'Link reset tidak dikenali',
      'RESET_TOKEN_EXPIRED' => 'Link reset kedaluwarsa',
      'RESET_TOKEN_USED' => 'Link reset sudah dipakai',
      'ALREADY_MEMBER' => 'Email sudah terdaftar',
      _ => e.isNetwork ? 'Tidak ada koneksi internet' : e.displayTitle,
    };

/// Kerangka layar auth (Figma): kanvas, TopBar kembali tetap 52 di luar area gulir (opsional), isi bisa digulir dengan
/// padding horizontal 24 (aman terhadap keyboard), tombol utama di dasar tanpa latar.
class AuthPage extends StatelessWidget {
  const AuthPage({super.key, required this.children, this.onBack, this.formKey, this.action, this.topPadding = 12, this.glow = false});

  final List<Widget> children;

  /// Tombol utama layar: menempel di dasar tanpa latar, naik di atas keyboard saat keyboard muncul.
  final Widget? action;
  final VoidCallback? onBack;
  final GlobalKey<FormState>? formKey;

  /// Jarak atas isi: 12 di bawah TopBar; tanpa TopBar sesuai Figma (Step 1 = 48, Selesaikan Akun = 32, onboarding = 24, link tak bisa dipakai = 96).
  final double topPadding;

  /// Ambient glow Iris + Mint di belakang isi (hanya Step 1).
  final bool glow;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    Widget list = ListView(keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: EdgeInsets.fromLTRB(24, topPadding, 24, action == null ? 24 : 16), children: children);
    list = AutofillGroup(child: list);
    if (formKey != null) list = Form(key: formKey, child: list);
    return Scaffold(
      backgroundColor: c.bgCanvas,
      body: Stack(
        children: [
          if (glow) const Positioned.fill(child: _AmbientGlow()),
          SafeArea(
            bottom: action == null,
            child: Column(
              children: [
                if (onBack != null)
                  SizedBox(
                    height: 52,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: BmkgIconButton(icon: BmkgIcons.arrowLeft, semanticLabel: 'Kembali', onPressed: onBack),
                      ),
                    ),
                  ),
                Expanded(child: list),
                if (action != null) BmkgActionBar(child: action!),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Glow Step 1 (Figma ambientGlow): Iris 300 di kanan atas (α0.28, blur 90) dan Mint 180 di kiri bawah (α0.14, blur 80).
/// Warna sudah beralfa di token `glowIris`/`glowMint`; sigma = radius blur / 2.
class _AmbientGlow extends StatelessWidget {
  const _AmbientGlow();

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    Widget blob(Color color, double size, double sigma) => ImageFiltered(
      imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.decal),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      ),
    );
    return IgnorePointer(
      child: RepaintBoundary(
        child: Stack(
          children: [
            Positioned(top: -140, right: -90, child: blob(c.glowIris, 300, 45)),
            Positioned(bottom: 0, left: -60, child: blob(c.glowMint, 180, 40)),
          ],
        ),
      ),
    );
  }
}

/// Placeholder bentuk-asli saat token undangan/reset diverifikasi: kerangka lencana, judul, sub, dan [fields] kolom isian.
class AuthFormSkeleton extends StatelessWidget {
  const AuthFormSkeleton({super.key, this.fields = 3});
  final int fields;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const BmkgSkeleton(height: 24, width: 160, radius: 8),
      const SizedBox(height: 12),
      const BmkgSkeleton(height: 26, width: 180),
      const SizedBox(height: 12),
      const BmkgSkeleton(height: 40),
      for (var i = 0; i < fields; i++) ...[const SizedBox(height: 12), const BmkgSkeleton(height: 72)],
    ],
  );
}

/// Chip email dengan tombol `Ubah` (Step 2A, Step 2C, dan konfirmasi kirim link reset).
class EmailChip extends StatelessWidget {
  const EmailChip({super.key, required this.email, this.onChange});
  final String email;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return Container(
      height: 44,
      padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
      decoration: BoxDecoration(color: c.bgSubtle, borderRadius: BorderRadius.circular(BmkgRadius.full)),
      child: Row(
        children: [
          BmkgIcon(BmkgIcons.letter, size: 20, color: c.textSecondary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(email, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.bodyStrong(c.textPrimary)),
          ),
          if (onChange != null) BmkgButton(label: 'Ubah', onPressed: onChange, variant: BmkgButtonVariant.ghost, size: BmkgButtonSize.sm, expand: false),
        ],
      ),
    );
  }
}

/// Satu galat auth sebagai callout: `Coba Lagi` untuk galat jaringan, aksi khusus (mis. `Lupa kata sandi?`) bila ada.
class AuthErrorCallout extends StatelessWidget {
  const AuthErrorCallout({super.key, required this.error, this.onRetry, this.actionLabel, this.onAction});

  final ApiException error;
  final VoidCallback? onRetry;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final retry = error.isRetryable && onRetry != null;
    return BmkgCallout(
      tone: BmkgTone.error,
      title: authErrorTitle(error),
      message: error.message,
      actionLabel: retry ? (error.actionHint ?? 'Coba Lagi') : actionLabel,
      onAction: retry ? onRetry : onAction,
    );
  }
}

/// Isi layar link yang tidak bisa dipakai (kedaluwarsa, sudah dipakai, tidak dikenali) atau galat jaringan (Figma 110:7553):
/// lencana 72 warna peringatan di tengah, judul 18/26, penjelasan. Tombol ada di [AuthBottomActions] (dasar layar,
/// `AuthPage.topPadding` 96 tanpa TopBar).
class AuthStateView extends StatelessWidget {
  const AuthStateView({super.key, required this.icon, required this.title, required this.message});

  final String icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: BmkgIconBadge(icon: icon, fg: c.warningFg, bg: c.warningBg, size: 72),
        ),
        const SizedBox(height: 12),
        Semantics(
          header: true,
          child: Text(title, textAlign: TextAlign.center, style: BmkgText.headingScreen(c.textPrimary)),
        ),
        const SizedBox(height: 12),
        Text(message, textAlign: TextAlign.center, style: BmkgText.body(c.textSecondary)),
      ],
    );
  }
}

/// Satu atau dua tombol di dasar layar untuk layar berpadding 24 (tombol 312, jarak 12): primer lalu ghost.
class AuthBottomActions extends StatelessWidget {
  const AuthBottomActions({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 12), children[i]],
      ],
    ),
  );
}

/// Layar yang menggantikan form saat link gagal dibuka: [AuthStateView] + `primer` + `Kembali`/sekunder di dasar.
AuthPage authStatePage({
  required String icon,
  required String title,
  required String message,
  required String actionLabel,
  required VoidCallback onAction,
  String? secondaryLabel,
  VoidCallback? onSecondary,
}) => AuthPage(
  topPadding: 96,
  action: AuthBottomActions(
    children: [
      BmkgButton(label: actionLabel, onPressed: onAction),
      if (secondaryLabel != null) BmkgButton(label: secondaryLabel, onPressed: onSecondary, variant: BmkgButtonVariant.ghost),
    ],
  ),
  children: [AuthStateView(icon: icon, title: title, message: message)],
);

/// Isi "Cek email kamu" (Step 2C undangan dan konfirmasi link reset; Figma 110:7177): lencana email 72 di tengah,
/// judul 18/26, penjelasan, dan hint opsional. Tombol ada di [CheckEmailActions].
class CheckEmailPanel extends StatelessWidget {
  const CheckEmailPanel({super.key, required this.message, this.hint, this.title = 'Cek email kamu'});

  final String title;
  final String message;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: BmkgIconBadge(icon: BmkgIcons.letterOpened, fg: c.brandPrimary, bg: c.brandSoft, size: 72),
        ),
        const SizedBox(height: 12),
        Semantics(
          header: true,
          child: Text(title, textAlign: TextAlign.center, style: BmkgText.headingScreen(c.textPrimary)),
        ),
        const SizedBox(height: 12),
        Text(message, textAlign: TextAlign.center, style: BmkgText.body(c.textSecondary)),
        if (hint != null) ...[
          const SizedBox(height: 12),
          Text(
            hint!,
            textAlign: TextAlign.center,
            style: BmkgText.caption(c.textMuted).copyWith(fontWeight: FontWeight.w400),
          ),
        ],
      ],
    );
  }
}

/// Tombol dasar "Cek email kamu": `Buka Aplikasi Email` (primer) dan `Kirim Ulang … (60 dtk)` (ghost).
class CheckEmailActions extends ConsumerWidget {
  const CheckEmailActions({super.key, required this.onResend, this.label = 'Kirim Ulang Link'});

  /// Mengembalikan true bila link terkirim ulang (hitung mundur dimulai lagi); galat ditampilkan pemanggil.
  final Future<bool> Function() onResend;
  final String label;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AuthBottomActions(
    children: [
      BmkgButton(
        label: 'Buka Aplikasi Email',
        onPressed: () async {
          final opened = await ref.read(mailAppLauncherProvider).open();
          if (!opened && context.mounted) {
            showBmkgToast(context, message: 'Aplikasi email tidak ditemukan. Buka emailmu secara manual, lalu ketuk link dari BMKG.', tone: BmkgTone.info);
          }
        },
      ),
      ResendLinkButton(onResend: onResend, label: label),
    ],
  );
}

/// `Kirim Ulang Link (60 dtk)`: aktif lagi setelah hitung mundur, supaya tidak ada kiriman beruntun.
/// Hitung mundur dimulai saat tampil karena link baru saja dikirim.
class ResendLinkButton extends StatefulWidget {
  const ResendLinkButton({super.key, required this.onResend, this.seconds = 60, this.label = 'Kirim Ulang Link'});

  final Future<bool> Function() onResend;
  final int seconds;
  final String label;

  @override
  State<ResendLinkButton> createState() => _ResendLinkButtonState();
}

class _ResendLinkButtonState extends State<ResendLinkButton> {
  Timer? _timer;
  late int _left = widget.seconds;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _tick();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _start() => setState(() {
    _left = widget.seconds;
    _tick();
  });

  void _tick() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _left--);
      if (_left <= 0) t.cancel();
    });
  }

  Future<void> _resend() async {
    setState(() => _sending = true);
    try {
      final sent = await widget.onResend();
      if (sent && mounted) _start();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      BmkgButton(label: _left > 0 ? '${widget.label} ($_left dtk)' : widget.label, variant: BmkgButtonVariant.ghost, loading: _sending, onPressed: _left > 0 ? null : _resend);
}

/// Indikator syarat kata sandi (min 8 karakter): ikon `bold` hijau saat terpenuhi, `linear` abu saat belum.
class PasswordRequirement extends StatelessWidget {
  const PasswordRequirement({super.key, required this.met, this.text = 'Minimal 8 karakter'});
  final bool met;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return Semantics(
      label: '$text, ${met ? 'terpenuhi' : 'belum terpenuhi'}',
      excludeSemantics: true,
      child: Row(
        children: [
          BmkgIcon(BmkgIcons.checkCircle, role: met ? BmkgIconRole.emphasis : BmkgIconRole.chrome, size: 16, color: met ? c.incomeText : c.textMuted),
          const SizedBox(width: 6),
          Text(text, style: BmkgText.caption(met ? c.incomeText : c.textSecondary).copyWith(fontWeight: FontWeight.w400)),
        ],
      ),
    );
  }
}
