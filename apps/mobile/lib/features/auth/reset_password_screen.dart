import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../design_system/buttons.dart';
import '../../design_system/feedback.dart';
import '../../design_system/icons.dart';
import '../../design_system/inputs.dart';
import '../../design_system/cards.dart';
import '../../design_system/theme.dart';
import '../../design_system/tokens.dart';
import 'auth_controller.dart';
import 'auth_widgets.dart';
import 'login_screen.dart' show LoginIntent, loginIntentProvider;

/// SCR-01C · Create New Password, opened from the reset Magic Link (`/reset-password/<token>` or `bmkg://reset-password/<token>`).
/// Token verification is read-only; the token is only consumed on `Simpan Kata Sandi`, which also signs out all other devices.
class ResetPasswordScreen extends ConsumerStatefulWidget {
  const ResetPasswordScreen({super.key, required this.token});
  final String token;

  @override
  ConsumerState<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends ConsumerState<ResetPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _verified = false;
  ApiException? _loadError;
  ApiException? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _verify();
  }

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    setState(() {
      _loadError = null;
      _verified = false;
    });
    try {
      await ref.read(authRepositoryProvider).verifyResetToken(widget.token);
      if (mounted) setState(() => _verified = true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    // This screen may be dismissed by AuthGate once the new session is active; toast uses a Navigator overlay that stays mounted.
    final nav = Navigator.of(context);
    final overlay = Overlay.of(context, rootOverlay: true);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(authControllerProvider.notifier).resetPassword(token: widget.token, newPassword: _password.text);
      if (overlay.mounted) {
        showBmkgToast(context, overlay: overlay, message: 'Kata sandi diperbarui. Perangkat lain sudah dikeluarkan.', actionLabel: 'OK', onAction: () {});
        nav.popUntil((r) => r.isFirst);
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _close() => Navigator.of(context).popUntil((r) => r.isFirst);

  void _requestNewLink() {
    ref.read(loginIntentProvider.notifier).request(LoginIntent.forgotPassword);
    _close();
  }

  @override
  Widget build(BuildContext context) {
    final loadError = _loadError;
    if (loadError != null) return _failure(loadError);
    if (!_verified) return const AuthPage(topPadding: 32, children: [AuthFormSkeleton(fields: 2)]);
    return AuthPage(
      topPadding: 32, // Figma 110:7516: no back button (system back still works)
      formKey: _formKey,
      action: BmkgButton(label: 'Simpan Kata Sandi', loading: _saving, loadingLabel: 'Menyimpan…', onPressed: _save),
      children: _form(context),
    );
  }

  Widget _failure(ApiException e) {
    final signedOut = ref.read(authControllerProvider).value?.user == null;
    final (action, onAction) = switch (e.code) {
      _ when e.isRetryable => ('Coba Lagi', _verify),
      'RESET_TOKEN_EXPIRED' when signedOut => ('Kirim Link Baru', _requestNewLink),
      'RESET_TOKEN_USED' when signedOut => ('Masuk Sekarang', _close),
      _ => ('Kembali', _close),
    };
    return authStatePage(
      icon: e.isRetryable ? BmkgIcons.wifiOff : BmkgIcons.unlink,
      title: authErrorTitle(e),
      message: e.message,
      actionLabel: action,
      onAction: onAction,
      secondaryLabel: action == 'Kembali' ? null : 'Kembali',
      onSecondary: _close,
    );
  }

  List<Widget> _form(BuildContext context) {
    final c = context.bmkg;
    final error = _error;
    return [
      Align(
        alignment: Alignment.centerLeft,
        child: BmkgIconBadge(icon: BmkgIcons.lockKeyhole, fg: c.brandPrimary, bg: c.brandSoft, size: 56),
      ),
      const SizedBox(height: 12),
      Semantics(header: true, child: Text('Buat kata sandi baru', style: BmkgText.headingScreen(c.textPrimary))),
      const SizedBox(height: 12),
      Text('Setelah disimpan, semua perangkat lain akan dikeluarkan demi keamanan.', style: BmkgText.body(c.textSecondary)),
      const SizedBox(height: 12),
      if (error != null) ...[AuthErrorCallout(error: error, onRetry: _save), const SizedBox(height: 12)],
      BmkgPasswordField(
        controller: _password,
        label: 'Kata sandi baru',
        autofillHints: const [AutofillHints.newPassword],
        textInputAction: TextInputAction.next,
        enabled: !_saving,
        validator: validateNewPassword,
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 12),
      BmkgPasswordField(
        controller: _confirm,
        label: 'Ulangi kata sandi baru',
        autofillHints: const [AutofillHints.newPassword],
        enabled: !_saving,
        validator: (v) => v != _password.text ? 'Kata sandi belum sama. Ketik ulang dengan teliti.' : null,
        onSubmitted: (_) => _save(),
      ),
      const SizedBox(height: 12),
      PasswordRequirement(met: _password.text.length >= 8),
    ];
  }
}
