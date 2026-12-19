import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../design_system/buttons.dart';
import '../../design_system/controls.dart';
import '../../design_system/icons.dart';
import '../../design_system/inputs.dart';
import '../../design_system/theme.dart';
import '../../design_system/tokens.dart';
import 'auth_controller.dart';
import 'auth_widgets.dart';

/// SCR-01 Step 2B · Complete Account, opened from the invite Magic Link (`/invite/<token>` or `bmkg://invite/<token>`).
/// Reads the invite via a read-only GET; the token is only consumed on `Aktifkan Akun` (POST accept-invite).
/// The token stays on this screen until completion, so offline users can just tap `Coba Lagi` without reopening the email.
class InviteActivationScreen extends ConsumerStatefulWidget {
  const InviteActivationScreen({super.key, required this.token});
  final String token;

  @override
  ConsumerState<InviteActivationScreen> createState() => _InviteActivationScreenState();
}

class _InviteActivationScreenState extends ConsumerState<InviteActivationScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _password = TextEditingController();
  final _email = TextEditingController();
  InviteInfo? _info;
  ApiException? _loadError;
  ApiException? _error;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loadError = null;
      _info = null;
    });
    try {
      final info = await ref.read(authRepositoryProvider).verifyInvite(widget.token);
      if (!mounted) return;
      _email.text = info.email;
      setState(() => _info = info);
    } on ApiException catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _activate() async {
    if (_submitting || !_formKey.currentState!.validate()) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await ref.read(authControllerProvider.notifier).acceptInvite(token: widget.token, name: _name.text.trim(), password: _password.text);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _close() => Navigator.of(context).popUntil((r) => r.isFirst);

  @override
  Widget build(BuildContext context) {
    final loadError = _loadError;
    final info = _info;
    if (loadError != null) return _failure(loadError);
    if (info == null) return const AuthPage(topPadding: 32, children: [AuthFormSkeleton()]);
    return AuthPage(
      topPadding: 32, // Figma 110:7145: no back button (system back still works)
      formKey: _formKey,
      action: BmkgButton(label: 'Aktifkan Akun', loading: _submitting, loadingLabel: 'Mengaktifkan…', onPressed: _activate),
      children: _form(context, info),
    );
  }

  Widget _failure(ApiException e) {
    final retry = e.isRetryable;
    final used = e.code == 'INVITE_ALREADY_USED' || e.code == 'ALREADY_MEMBER';
    return authStatePage(
      icon: retry ? BmkgIcons.wifiOff : BmkgIcons.unlink,
      title: authErrorTitle(e),
      message: e.message,
      actionLabel: retry ? 'Coba Lagi' : (used ? 'Masuk Sekarang' : 'Kembali'),
      onAction: retry ? _load : _close,
      secondaryLabel: retry || used ? 'Kembali' : null,
      onSecondary: _close,
    );
  }

  List<Widget> _form(BuildContext context, InviteInfo info) {
    final c = context.bmkg;
    final error = _error;
    final inviter = info.invitedByName;
    return [
      Align(
        alignment: Alignment.centerLeft,
        child: BmkgBadge(inviter == null ? 'Kamu diundang ke BMKG' : 'Diundang oleh $inviter', tone: BmkgBadgeTone.income, icon: BmkgIcons.checkCircle),
      ),
      const SizedBox(height: 12),
      Semantics(header: true, child: Text('Selesaikan akunmu', style: BmkgText.headingScreen(c.textPrimary))),
      const SizedBox(height: 12),
      Text('Tinggal isi nama dan kata sandi. Emailmu sudah terverifikasi lewat link undangan.', style: BmkgText.body(c.textSecondary)),
      const SizedBox(height: 12),
      if (error != null) ...[
        AuthErrorCallout(error: error, onRetry: _activate, actionLabel: error.code == 'ALREADY_MEMBER' || error.code == 'INVITE_ALREADY_USED' ? 'Masuk Sekarang' : null, onAction: _close),
        const SizedBox(height: 12),
      ],
      BmkgTextField(label: 'Email (terkunci dari undangan)', controller: _email, readOnly: true),
      const SizedBox(height: 12),
      BmkgTextField(
        label: 'Nama panggilan',
        controller: _name,
        hint: 'Nama panggilan kamu',
        autofillHints: const [AutofillHints.nickname],
        textCapitalization: TextCapitalization.words,
        readOnly: _submitting,
        validator: (v) => requiredField(v, 'Nama panggilan'),
      ),
      const SizedBox(height: 12),
      BmkgPasswordField(
        controller: _password,
        label: 'Buat kata sandi',
        hint: 'Buat kata sandi',
        autofillHints: const [AutofillHints.newPassword],
        enabled: !_submitting,
        validator: validateNewPassword,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _activate(),
      ),
      const SizedBox(height: 12),
      PasswordRequirement(met: _password.text.length >= 8),
    ];
  }
}
