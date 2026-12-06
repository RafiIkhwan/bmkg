import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/money.dart' show monthsShort;
import '../../design_system/buttons.dart';
import '../../design_system/cards.dart';
import '../../design_system/controls.dart';
import '../../design_system/feedback.dart';
import '../../design_system/icons.dart';
import '../../design_system/inputs.dart';
import '../../design_system/navigation.dart';
import '../../design_system/sheets.dart';
import '../../design_system/theme.dart';
import '../../design_system/tokens.dart';
import '../auth/auth_controller.dart';
import '../auth/auth_widgets.dart' show validateEmail;
import 'admin_invites_repository.dart';

/// SCR-11 · Kelola Undangan, khusus admin. Mengundang lewat email (tanpa kode), mengirim ulang, membatalkan.
class AdminInvitesScreen extends ConsumerStatefulWidget {
  const AdminInvitesScreen({super.key});

  @override
  ConsumerState<AdminInvitesScreen> createState() => _AdminInvitesScreenState();
}

class _AdminInvitesScreenState extends ConsumerState<AdminInvitesScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  bool _sending = false;
  ApiException? _error;
  String? _lastLink;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  /// Dipakai tombol `Kirim Undangan` dan `Kirim Ulang`: server merotasi token bila email masih menunggu.
  Future<bool> _send(String email) async {
    try {
      final result = await ref.read(adminInvitesRepositoryProvider).invite(email);
      ref.invalidate(adminInvitesProvider);
      if (!mounted) return true;
      setState(() => _lastLink = result.link);
      showBmkgToast(
        context,
        message: result.emailSent ? 'Undangan dikirim ke $email.' : 'Email belum terkirim. Salin link lalu bagikan sendiri.',
        tone: result.emailSent ? BmkgTone.success : BmkgTone.warning,
      );
      return true;
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
      return false;
    }
  }

  Future<void> _submit() async {
    if (_sending || !_formKey.currentState!.validate()) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    final ok = await _send(_email.text.trim());
    if (!mounted) return;
    setState(() => _sending = false);
    if (ok) _email.clear();
  }

  Future<void> _copyLink() async {
    final link = _lastLink;
    if (link == null) return;
    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) showBmkgToast(context, message: 'Link undangan disalin.');
  }

  Future<void> _revoke(Invitation invite) async {
    final local = invite.email.split('@').first;
    final ok = await showBmkgConfirmSheet(
      context,
      title: 'Batalkan undangan ${local.isEmpty ? invite.email : '${local[0].toUpperCase()}${local.substring(1)}'}?',
      message: 'Link di ${invite.email} langsung tidak berlaku. Kamu bisa mengundang ulang nanti.',
      confirmLabel: 'Batalkan Undangan',
      cancelLabel: 'Kembali',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await ref.read(adminInvitesRepositoryProvider).revoke(invite.id);
      ref.invalidate(adminInvitesProvider);
      if (mounted) showBmkgToast(context, message: 'Undangan dibatalkan.');
    } on ApiException catch (e) {
      if (mounted) showBmkgToast(context, message: e.message, tone: BmkgTone.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final isAdmin = ref.watch(authControllerProvider).value?.user?.isAdmin ?? false;
    if (!isAdmin) {
      return Scaffold(
        backgroundColor: c.bgCanvas,
        appBar: const BmkgTopBar(title: 'Kelola Undangan'),
        body: BmkgEmptyState(
          icon: BmkgIcons.lock,
          title: 'Khusus admin',
          message: 'Hanya admin BMKG yang bisa mengundang anggota baru. Minta admin mengirim undangan ke email temanmu.',
          actionLabel: 'Kembali ke Pengaturan',
          onAction: () => Navigator.of(context).maybePop(),
        ),
      );
    }
    final invites = ref.watch(adminInvitesProvider);
    final error = _error;
    return Scaffold(
      backgroundColor: c.bgCanvas,
      appBar: BmkgTopBar(
        title: 'Kelola Undangan',
        actions: [BmkgTopBarAction(icon: BmkgIcons.questionCircle, label: 'Bantuan undangan', onPressed: _showHelp)],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(adminInvitesProvider.future),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            BmkgCard(
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    BmkgTextField(
                      label: 'Email teman',
                      controller: _email,
                      hint: 'teman@email.com',
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.send,
                      enabled: !_sending,
                      errorText: error?.messageFor('email'),
                      validator: validateEmail,
                      onSubmitted: (_) => _submit(),
                    ),
                    if (error != null && error.messageFor('email') == null) ...[const SizedBox(height: 12), BmkgCallout(tone: BmkgTone.error, title: error.displayTitle, message: error.message)],
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(child: BmkgButton(label: 'Kirim Undangan', loading: _sending, loadingLabel: 'Mengirim…', onPressed: _submit)),
                        const SizedBox(width: 8),
                        BmkgIconButton(icon: BmkgIcons.copy, semanticLabel: 'Salin Link', style: BmkgIconButtonStyle.tonal, onPressed: _lastLink == null ? null : _copyLink),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text('Link berlaku 7 hari. Teman cukup ketuk link di email, tanpa kode.', style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            switch (invites) {
              AsyncValue(:final value?) when value.isEmpty => const BmkgEmptyState(
                compact: true,
                icon: BmkgIcons.userPlus,
                title: 'Belum ada undangan',
                message: 'Undang teman dekat lewat email. Status undangan akan muncul di sini.',
              ),
              AsyncValue(:final value?) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const BmkgSectionHeader('Undangan'),
                  const SizedBox(height: 8),
                  BmkgCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (var n = 0; n < value.length; n++) ...[
                          if (n > 0) Divider(height: 1, thickness: 1, color: c.borderSubtle),
                          _InviteRow(invite: value[n], onResend: () => _send(value[n].email), onRevoke: () => _revoke(value[n])),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              AsyncValue(:final error?) => BmkgLoadError(
                compact: true,
                title: 'Undangan belum bisa dimuat',
                message: ApiException.from(error).message,
                onRetry: () => ref.invalidate(adminInvitesProvider),
              ),
              _ => Semantics(
                label: 'Memuat',
                container: true,
                child: BmkgCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (var n = 0; n < 3; n++) ...[
                        if (n > 0) Divider(height: 1, thickness: 1, color: c.borderSubtle),
                        const _InviteSkeletonRow(),
                      ],
                    ],
                  ),
                ),
              ),
            },
          ],
        ),
      ),
    );
  }

  /// Aksi "?" di TopBar (Figma): penjelasan singkat alur undangan.
  void _showHelp() => showBmkgBottomSheet<void>(
    context,
    builder: (ctx) {
      final c = ctx.bmkg;
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Cara kerja undangan', style: BmkgText.headingSection(c.textPrimary)),
            const SizedBox(height: 6),
            Text(
              'Masukkan email temanmu, lalu BMKG mengirim link undangan yang berlaku 7 hari. Teman cukup ketuk link itu untuk membuat akun, tanpa kode. '
              'Kirim Ulang membuat link baru, Batalkan mematikan link yang masih menunggu.',
              style: BmkgText.body(c.textSecondary),
            ),
            const SizedBox(height: 16),
            BmkgButton(label: 'Mengerti', onPressed: () => Navigator.of(ctx).pop()),
          ],
        ),
      );
    },
  );
}

/// Baris placeholder: ikon 36, dua garis teks dan pil di kanan (Figma 110:18714).
class _InviteSkeletonRow extends StatelessWidget {
  const _InviteSkeletonRow();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    child: Row(
      children: [
        BmkgSkeleton(width: 36, height: 36, radius: BmkgRadius.r12),
        SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [BmkgSkeleton(width: 160, height: 14), SizedBox(height: 6), BmkgSkeleton(width: 110, height: 12)],
          ),
        ),
        BmkgSkeleton(width: 64, height: 24, radius: BmkgRadius.r12),
      ],
    ),
  );
}

class _InviteRow extends StatefulWidget {
  const _InviteRow({required this.invite, required this.onResend, required this.onRevoke});
  final Invitation invite;
  final Future<bool> Function() onResend;
  final VoidCallback onRevoke;

  @override
  State<_InviteRow> createState() => _InviteRowState();
}

class _InviteRowState extends State<_InviteRow> {
  bool _resending = false;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final i = widget.invite;
    // Figma: Menunggu = warning, Bergabung = income, Kedaluwarsa = netral, Dibatalkan = expense.
    final tone = switch (i.state) {
      InviteState.pending => BmkgBadgeTone.warning,
      InviteState.accepted => BmkgBadgeTone.income,
      InviteState.expired => BmkgBadgeTone.neutral,
      InviteState.revoked => BmkgBadgeTone.expense,
    };
    // Tanggal kirim = masa berlaku - 7 hari (undang/kirim ulang selalu memulai 7 hari baru), tanpa data API baru.
    final subtitle = switch (i.state) {
      InviteState.pending => 'Dikirim ${_short(i.expiresAt.subtract(const Duration(days: 7)))} · berlaku s.d. ${_short(i.expiresAt)}',
      InviteState.accepted => 'Aktif sejak ${_short(i.acceptedAt ?? i.createdAt)}',
      InviteState.expired => 'Habis ${_short(i.expiresAt)}',
      InviteState.revoked => 'Link tidak berlaku lagi',
    };
    final canResend = i.state == InviteState.pending || i.state == InviteState.expired;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              BmkgIconBadge(icon: BmkgIcons.letter, fg: c.brandPrimary, bg: c.brandSoft, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(i.email, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.bodyStrong(c.textPrimary)),
                    const SizedBox(height: 2),
                    Text(subtitle, style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              BmkgBadge(i.state.label, tone: tone),
            ],
          ),
          // Deviasi dari Figma (dipertahankan): aksi Kirim Ulang/Batalkan harus tetap bisa dipakai.
          if (canResend) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(left: 48),
              child: Wrap(
                spacing: 8,
                children: [
                  BmkgButton(
                    label: 'Kirim Ulang',
                    variant: BmkgButtonVariant.secondary,
                    size: BmkgButtonSize.sm,
                    expand: false,
                    loading: _resending,
                    onPressed: () async {
                      setState(() => _resending = true);
                      await widget.onResend();
                      if (mounted) setState(() => _resending = false);
                    },
                  ),
                  if (i.state == InviteState.pending) BmkgButton(label: 'Batalkan', variant: BmkgButtonVariant.ghostDestructive, size: BmkgButtonSize.sm, expand: false, onPressed: widget.onRevoke),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// "3 Des" (tanpa tahun, Figma).
String _short(DateTime d) => '${d.day} ${monthsShort[d.month - 1]}';
