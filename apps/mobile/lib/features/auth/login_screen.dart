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

/// Requests sent from other screens to Login (e.g. `Kirim Link Baru` on the expired reset-link screen).
enum LoginIntent { forgotPassword }

class LoginIntentController extends Notifier<LoginIntent?> {
  @override
  LoginIntent? build() => null;
  void request(LoginIntent intent) => state = intent;
  void clear() => state = null;
}

final loginIntentProvider = NotifierProvider<LoginIntentController, LoginIntent?>(LoginIntentController.new);

enum _Step { email, password, invited, notInvited, forgot, forgotSent }

/// SCR-01 · Get Started & Sign In (email-first, no Login/Register tabs and no invite code).
/// Step 1 email -> Step 2A password (active account) | Step 2C check email (invited) | not invited.
/// SCR-01C part one: reset-link confirmation -> "Cek Email Kamu".
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.notice, this.initialEmail});

  /// Shown as an info callout, e.g. after the session expired (Tanpa Izin state).
  final String? notice;

  /// Known email (session expired): jumps straight to Step 2A without retyping.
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

  /// HTTP 429: primary button counts down until retrying is allowed.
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

  /// Single entry point for network actions on this screen: prevents double-taps, shows errors, preserves inputs.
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

  /// Resend does not navigate: success = toast, failure = error toast, countdown only starts on success.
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
      // Figma: Step 1 (and "not invited" error) has no back button, top padding 48 + ambient glow; Check email has top padding 48 below TopBar.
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

  /// Step 1 (Figma 110:6963): horizontal logo, 22/30 headline, field, hint. [notInvited] = "not invited" error (110:7008):
  /// warning callout + inline `Lanjutkan` below the field, `Ganti Email` in the bottom bar.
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
        readOnly: _busy, // stays white while checking (Figma Loading), just non-editable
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

  /// Primary button: disabled while waiting on the server and during the 429 countdown.
  Widget _primary(String label, VoidCallback action, String loadingLabel) =>
      BmkgButton(label: _cooldownLeft > 0 ? 'Coba lagi dalam ${_cooldownLeft}d' : label, loading: _busy, loadingLabel: loadingLabel, onPressed: _cooldownLeft > 0 ? null : action);

  /// Step 2A (110:7036/7103): 18/26 title, subtitle, email chip, field, `Lupa kata sandi?`, then error callout below.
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
        enabled: !_busy, // shortcut: BmkgPasswordField lacks readOnly so it grays out while signing in; update when added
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

  /// SCR-01C Send Reset Link (110:7472): 18/26 title, subtitle, Email field.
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
