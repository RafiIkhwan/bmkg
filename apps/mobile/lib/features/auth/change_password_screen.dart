import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../design_system/buttons.dart';
import '../../design_system/feedback.dart';
import '../../design_system/inputs.dart';
import '../../design_system/navigation.dart';
import '../../design_system/tokens.dart';
import 'auth_controller.dart';
import 'auth_widgets.dart';

/// FR-001: Change Password; the API signs out all other devices. Every field includes a visibility toggle.
class ChangePasswordScreen extends ConsumerStatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  ConsumerState<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends ConsumerState<ChangePasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _old = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  bool _submitting = false;
  ApiException? _error;

  @override
  void dispose() {
    for (final c in [_old, _new, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting || !_formKey.currentState!.validate()) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).changePassword(_old.text, _new.text);
      if (!mounted) return;
      showBmkgToast(context, message: 'Kata sandi diperbarui. Perangkat lain sudah dikeluarkan.');
      Navigator.pop(context);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final error = _error;
    return Scaffold(
      backgroundColor: c.bgCanvas,
      appBar: const BmkgTopBar(title: 'Ganti Kata Sandi'),
      body: Column(
        children: [
          Expanded(
            child: Form(
              key: _formKey,
              child: ListView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                children: [
                  if (error != null) ...[AuthErrorCallout(error: error, onRetry: _submit), const SizedBox(height: 16)],
                  BmkgPasswordField(
                    controller: _old,
                    label: 'Kata Sandi Lama',
                    textInputAction: TextInputAction.next,
                    errorText: error?.messageFor('oldPassword'),
                    enabled: !_submitting,
                    validator: (v) => requiredField(v, 'Kata sandi lama'),
                  ),
                  const SizedBox(height: 16),
                  BmkgPasswordField(
                    controller: _new,
                    label: 'Kata Sandi Baru',
                    helper: 'Minimal 8 karakter',
                    autofillHints: const [AutofillHints.newPassword],
                    textInputAction: TextInputAction.next,
                    enabled: !_submitting,
                    validator: validateNewPassword,
                  ),
                  const SizedBox(height: 16),
                  BmkgPasswordField(
                    controller: _confirm,
                    label: 'Ulangi Kata Sandi Baru',
                    autofillHints: const [AutofillHints.newPassword],
                    enabled: !_submitting,
                    validator: (v) => v == _new.text ? null : 'Kata sandi baru belum sama. Ketik ulang dengan teliti.',
                    onSubmitted: (_) => _submit(),
                  ),
                ],
              ),
            ),
          ),
          BmkgActionBar(
            child: BmkgButton(label: 'Simpan Kata Sandi', loading: _submitting, onPressed: _submit),
          ),
        ],
      ),
    );
  }
}
