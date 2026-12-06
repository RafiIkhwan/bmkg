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

/// Edit nama dan email akun melalui sistem (`PATCH /auth/me`). Mengubah email meminta kata sandi saat ini.
class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key});

  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _email;
  final _password = TextEditingController();
  late final String _initialEmail;
  bool _submitting = false;
  ApiException? _error;

  @override
  void initState() {
    super.initState();
    final user = ref.read(authControllerProvider).value?.user;
    _initialEmail = (user?.email ?? '').trim().toLowerCase();
    _name = TextEditingController(text: user?.name ?? '');
    _email = TextEditingController(text: user?.email ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  bool get _emailChanged => _email.text.trim().toLowerCase() != _initialEmail;

  Future<void> _submit() async {
    if (_submitting || !_formKey.currentState!.validate()) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await ref.read(authControllerProvider.notifier).updateProfile(
            name: _name.text.trim(),
            email: _email.text.trim().toLowerCase(),
            currentPassword: _emailChanged ? _password.text : null,
          );
      if (!mounted) return;
      showBmkgToast(context, message: 'Profil diperbarui.');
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
      appBar: const BmkgTopBar(title: 'Edit Profil'),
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
                  BmkgTextField(
                    controller: _name,
                    label: 'Nama Panggilan',
                    textCapitalization: TextCapitalization.words,
                    autofillHints: const [AutofillHints.name],
                    textInputAction: TextInputAction.next,
                    errorText: error?.messageFor('name'),
                    enabled: !_submitting,
                    validator: (v) => requiredField(v, 'Nama panggilan'),
                  ),
                  const SizedBox(height: 16),
                  BmkgTextField(
                    controller: _email,
                    label: 'Email',
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    textInputAction: _emailChanged ? TextInputAction.next : TextInputAction.done,
                    errorText: error?.messageFor('email'),
                    enabled: !_submitting,
                    validator: validateEmail,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: _emailChanged ? null : (_) => _submit(),
                  ),
                  if (_emailChanged) ...[
                    const SizedBox(height: 16),
                    BmkgPasswordField(
                      controller: _password,
                      label: 'Kata Sandi Saat Ini',
                      helper: 'Diperlukan untuk mengonfirmasi perubahan email',
                      autofillHints: const [AutofillHints.password],
                      errorText: error?.messageFor('currentPassword'),
                      enabled: !_submitting,
                      validator: (v) => requiredField(v, 'Kata sandi saat ini'),
                      onSubmitted: (_) => _submit(),
                    ),
                  ],
                ],
              ),
            ),
          ),
          BmkgActionBar(
            child: BmkgButton(label: 'Simpan Profil', loading: _submitting, onPressed: _submit),
          ),
        ],
      ),
    );
  }
}
