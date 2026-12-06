import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../design_system/buttons.dart';
import '../../design_system/cards.dart';
import '../../design_system/feedback.dart';
import '../../design_system/inputs.dart';
import '../../design_system/theme.dart';
import '../../design_system/tokens.dart';
import 'auth_controller.dart';
import 'auth_widgets.dart';

export 'auth_widgets.dart' show requiredField, validateEmail, validateNewPassword;

/// Permintaan dari layar lain ke layar Masuk (mis. `Kirim Link Baru` di layar link reset yang kedaluwarsa).
enum LoginIntent { forgotPassword }

class LoginIntentController extends Notifier<LoginIntent?> {
  @override
  LoginIntent? build() => null;
  void request(LoginIntent intent) => state = intent;
  void clear() => state = null;
}

final loginIntentProvider = NotifierProvider<LoginIntentController, LoginIntent?>(LoginIntentController.new);

enum _Step { email, password, invited, notInvited, forgot, forgotSent }

/// SCR-01 · Mulai & Masuk (email-first, tanpa tab Masuk/Daftar dan tanpa kode undangan).
/// Step 1 email -> Step 2A kata sandi (akun aktif) | Step 2C cek email (sudah diundang) | belum diundang.
/// SCR-01C bagian pertama: konfirmasi kirim link reset -> "Cek Email Kamu".
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.notice, this.initialEmail});

  /// Shown as an info callout, e.g. after the session expired (Tanpa Izin state).
  final String? notice;

  /// Email yang sudah diketahui (sesi berakhir): langsung ke Step 2A tanpa mengetik ulang.
  final String? initialEmail;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.initialEmail);
  final _password = TextEditingController();
  late _Step _step = widget.initialEmail == null ? _Step.email : _Step.password;
  bool _busy = false;
  ApiException? _error;
  Timer? _cooldownTimer;
  int _cooldownLeft = 0;

  String get _emailText => _email.text.trim();

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _go(_Step step) => setState(() {
    _step = step;
    _error = null;
  });

  void _changeEmail() {
    _password.clear();
    _go(_Step.email);
  }

  /// HTTP 429: tombol utama menghitung mundur sampai boleh mencoba lagi.
  void _startCooldown(ApiException e) {
    if (e.code != 'RATE_LIMITED') return;
    _cooldownTimer?.cancel();
    setState(() => _cooldownLeft = (e.retryAfter ?? const Duration(minutes: 1)).inSeconds.clamp(1, 900));
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _cooldownLeft--);
      if (_cooldownLeft <= 0) t.cancel();
    });
  }

  /// Satu pintu untuk aksi jaringan layar ini: kunci ganda tap, tampilkan galat, isian tetap utuh.
  Future<void> _guard(Future<void> Function() body) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await body();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _error = e);
        _startCooldown(e);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _continue() async {
    if (!_formKey.currentState!.validate()) return;
    await _guard(() async {
      final status = await ref.read(authRepositoryProvider).checkEmail(_emailText);
      if (!mounted) return;
      _go(switch (status) {
        EmailStatus.active => _Step.password,
        EmailStatus.invited => _Step.invited,
        EmailStatus.notInvited => _Step.notInvited,
      });
    });
  }

  Future<void> _login() async {
    if (!_formKey.currentState!.validate()) return;
    await _guard(() => ref.read(authControllerProvider.notifier).login(_emailText, _password.text));
  }

  Future<void> _sendReset() async {
    if (!_formKey.currentState!.validate()) return;
    await _guard(() async {
      await ref.read(authRepositoryProvider).forgotPassword(_emailText);
      if (mounted) _go(_Step.forgotSent);
    });
  }

  /// Kirim ulang tidak mengubah layar: berhasil = toast, gagal = toast galat, hitung mundur hanya mulai saat berhasil.
  Future<bool> _resend(Future<void> Function() send) async {
    try {
      await send();
      if (mounted) showBmkgToast(context, message: 'Link dikirim ulang. Cek kotak masuk dan folder spam.');
      return true;
    } on ApiException catch (e) {
      if (mounted) showBmkgToast(context, message: e.message, tone: BmkgTone.error);
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(loginIntentProvider, (_, intent) {
      if (intent == LoginIntent.forgotPassword) {
        ref.read(loginIntentProvider.notifier).clear();
        if (_emailText.isNotEmpty) _go(_Step.forgot);
      }
    });
    final emailLayout = _step == _Step.email || _step == _Step.notInvited;
    return AuthPage(
      formKey: _formKey,
      // Figma: Step 1 (dan galat "belum diundang") tanpa tombol kembali, atas 48 + ambient glow; Cek email atas 48 di bawah TopBar.
      topPadding: switch (_step) {
        _Step.email || _Step.notInvited || _Step.invited || _Step.forgotSent => 48,
        _ => 12,
      },
      glow: emailLayout,
      onBack: switch (_step) {
        _Step.email || _Step.notInvited => null,
        _Step.forgot => () => _go(_Step.password),
        _ => _changeEmail,
      },
      action: switch (_step) {
        _Step.email => _primary('Lanjutkan', _continue, 'Memeriksa…'),
        _Step.password => _primary('Masuk', _login, 'Masuk…'),
        _Step.forgot => _primary('Kirim Link Reset', _sendReset, 'Mengirim…'),
        _Step.notInvited => BmkgButton(label: 'Ganti Email', variant: BmkgButtonVariant.ghost, onPressed: _changeEmail),
        _Step.invited => CheckEmailActions(onResend: () => _resend(() => ref.read(authRepositoryProvider).resendInvite(_emailText))),
        _Step.forgotSent => CheckEmailActions(label: 'Kirim Ulang', onResend: () => _resend(() => ref.read(authRepositoryProvider).forgotPassword(_emailText))),
      },
      children: switch (_step) {
        _Step.email => _emailStep(context),
        _Step.notInvited => _emailStep(context, notInvited: true),
        _Step.password => _passwordStep(context),
        _Step.invited => [
          CheckEmailPanel(message: 'Kami sudah kirim link aktivasi ke $_emailText. Ketuk link itu untuk membuat kata sandi.', hint: 'Tidak ada di Kotak Masuk? Cek folder Spam atau Promosi.'),
        ],
        _Step.forgot => _forgotStep(context),
        _Step.forgotSent => [CheckEmailPanel(message: 'Jika $_emailText terdaftar, link reset sudah terkirim. Link berlaku 30 menit.')],
      },
    );
  }

  /// Step 1 (Figma 110:6963): Logo horizontal, headline 22/30, field, hint. [notInvited] = galat "belum diundang" (110:7008):
  /// callout peringatan + `Lanjutkan` inline di bawah field, `Ganti Email` di bar bawah.
  List<Widget> _emailStep(BuildContext context, {bool notInvited = false}) {
    final c = context.bmkg;
    final error = _error;
    return [
      Row(
        children: [
          const BmkgLogoMark(),
          const SizedBox(width: 12),
          ExcludeSemantics(child: Text('BMKG', style: BmkgText.headingScreen(c.textPrimary))),
        ],
      ),
      const SizedBox(height: 48),
      Semantics(
        header: true,
        child: Text(
          'Atur uang tanpa ribet',
          style: BmkgText.headingScreen(c.textPrimary).copyWith(fontSize: 22, height: 30 / 22, fontWeight: FontWeight.w700),
        ),
      ),
      const SizedBox(height: 12),
      Text('Masuk atau aktifkan akun undanganmu cukup dengan email.', style: BmkgText.body(c.textSecondary)),
      const SizedBox(height: 32),
      BmkgTextField(
        label: 'Email',
        controller: _email,
        hint: 'nama@email.com',
        keyboardType: TextInputType.emailAddress,
        textInputAction: TextInputAction.go,
        autofillHints: const [AutofillHints.email],
        readOnly: _busy, // tetap putih saat memeriksa (Figma Loading), hanya tidak bisa diubah
        validator: validateEmail,
        onSubmitted: (_) => _continue(),
      ),
      const SizedBox(height: 12),
      if (notInvited) ...[
        const BmkgCallout(tone: BmkgTone.warning, title: 'Email belum diundang', message: 'BMKG khusus kalangan undangan. Minta admin mengundang emailmu untuk mulai bergabung.'),
        const SizedBox(height: 12),
        BmkgButton(label: 'Lanjutkan', loading: _busy, loadingLabel: 'Memeriksa…', onPressed: _cooldownLeft > 0 ? null : _continue),
      ] else if (error != null)
        AuthErrorCallout(error: error, onRetry: _continue)
      else if (widget.notice != null)
        BmkgCallout(tone: BmkgTone.info, title: 'Sesi berakhir', message: widget.notice!)
      else
        Text(
          'Belum punya undangan? Minta admin BMKG mengirimkannya ke emailmu.',
          textAlign: TextAlign.center,
          style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400),
        ),
    ];
  }

  /// Tombol utama: terkunci selama menunggu server dan selama hitung mundur 429.
  Widget _primary(String label, VoidCallback action, String loadingLabel) =>
      BmkgButton(label: _cooldownLeft > 0 ? 'Coba lagi dalam ${_cooldownLeft}d' : label, loading: _busy, loadingLabel: loadingLabel, onPressed: _cooldownLeft > 0 ? null : action);

  /// Step 2A (110:7036/7103): judul 18/26, sub, chip email, field, `Lupa kata sandi?`, lalu callout galat di bawah.
  List<Widget> _passwordStep(BuildContext context) {
    final c = context.bmkg;
    final error = _error;
    return [
      Semantics(header: true, child: Text('Masukkan kata sandi', style: BmkgText.headingScreen(c.textPrimary))),
      const SizedBox(height: 12),
      Text('Selamat datang lagi! Akun ini sudah aktif.', style: BmkgText.body(c.textSecondary)),
      const SizedBox(height: 12),
      if (widget.notice != null && error == null) ...[BmkgCallout(tone: BmkgTone.info, title: 'Sesi berakhir', message: widget.notice!), const SizedBox(height: 12)],
      EmailChip(email: _emailText, onChange: _changeEmail),
      const SizedBox(height: 12),
      BmkgPasswordField(
        controller: _password,
        label: 'Kata sandi',
        hint: 'Kata sandi kamu',
        enabled: !_busy, // shortcut: BmkgPasswordField belum punya readOnly, jadi abu-abu saat masuk; ganti bila ada
        errorText: error?.code == 'INVALID_CREDENTIALS' ? 'Periksa huruf besar/kecil kata sandimu.' : null,
        validator: (v) => requiredField(v, 'Kata sandi'),
        onSubmitted: (_) => _login(),
      ),
      const SizedBox(height: 12),
      Align(
        alignment: Alignment.centerRight,
        child: BmkgButton(label: 'Lupa kata sandi?', onPressed: () => _go(_Step.forgot), variant: BmkgButtonVariant.ghost, size: BmkgButtonSize.sm, expand: false),
      ),
      if (error != null) ...[const SizedBox(height: 12), AuthErrorCallout(error: error, onRetry: _login)],
    ];
  }

  /// SCR-01C Kirim Link Reset (110:7472): judul 18/26, sub, field Email.
  List<Widget> _forgotStep(BuildContext context) {
    final c = context.bmkg;
    final error = _error;
    return [
      Semantics(header: true, child: Text('Lupa kata sandi?', style: BmkgText.headingScreen(c.textPrimary))),
      const SizedBox(height: 12),
      Text('Kami kirim link untuk membuat kata sandi baru. Link berlaku 30 menit.', style: BmkgText.body(c.textSecondary)),
      const SizedBox(height: 12),
      BmkgTextField(
        label: 'Email',
        controller: _email,
        keyboardType: TextInputType.emailAddress,
        textInputAction: TextInputAction.go,
        autofillHints: const [AutofillHints.email],
        readOnly: _busy,
        validator: validateEmail,
        onSubmitted: (_) => _sendReset(),
      ),
      if (error != null) ...[const SizedBox(height: 12), AuthErrorCallout(error: error, onRetry: _sendReset)],
    ];
  }
}
