import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/money.dart';
import '../../core/privacy.dart';
import '../../design_system/buttons.dart';
import '../../design_system/cards.dart';
import '../../design_system/controls.dart';
import '../../design_system/domain_cards.dart';
import '../../design_system/feedback.dart';
import '../../design_system/icons.dart';
import '../../design_system/inputs.dart';
import '../../design_system/navigation.dart';
import '../../design_system/sheets.dart';
import '../../design_system/theme.dart';
import '../../design_system/tokens.dart';
import 'accounts_repository.dart';

/// SCR-08 · Dompet & Rekening (dulu "Akun & Kategori"; tab Kategori dihapus, kategori kini sistem read-only).
/// Dibuka dari Pengaturan, Quick Action `Dompet`, dan tile `Total Saldo` di Beranda.
class AccountsScreen extends ConsumerStatefulWidget {
  const AccountsScreen({super.key});

  @override
  ConsumerState<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends ConsumerState<AccountsScreen> {
  bool _showArchived = false;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return Scaffold(
      backgroundColor: c.bgCanvas,
      appBar: BmkgTopBar(
        title: 'Dompet & Rekening',
        actions: [BmkgTopBarAction(icon: BmkgIcons.add, label: 'Tambah dompet', onPressed: () => showAccountSheet(context))],
      ),
      body: switch (ref.watch(accountsProvider)) {
        AsyncValue(:final value?) when value.accounts.isEmpty => BmkgEmptyState(
          icon: BmkgIcons.wallet,
          title: 'Belum ada dompet',
          message: 'Tambahkan rekening bank, e-wallet, atau uang tunai beserta saldo awalnya untuk mulai mencatat.',
          actionLabel: 'Tambah Dompet',
          onAction: () => showAccountSheet(context),
        ),
        AsyncValue(:final value?) => _WalletList(data: value, showArchived: _showArchived, onToggleArchived: () => setState(() => _showArchived = !_showArchived)),
        AsyncValue(:final error?) => _LoadError(error: error, onRetry: () => ref.invalidate(accountsProvider)),
        _ => const _ListSkeleton(),
      },
    );
  }
}

class _WalletList extends ConsumerWidget {
  const _WalletList({required this.data, required this.showArchived, required this.onToggleArchived});
  final AccountsData data;
  final bool showArchived;
  final VoidCallback onToggleArchived;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.bmkg;
    final hidden = ref.watch(hideBalanceProvider);
    String money(String v) => hidden ? maskedAmount : formatRupiah(v);
    final active = data.accounts.where((a) => !a.isArchived).toList();
    final archived = data.accounts.where((a) => a.isArchived).toList();
    return RefreshIndicator(
      onRefresh: () => ref.refresh(accountsProvider.future),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          // Figma TotalCard: kartu putih, tiga baris vertikal (label, nominal, jumlah dompet aktif).
          BmkgCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Total Saldo', style: BmkgText.caption(c.textSecondary)),
                const SizedBox(height: 2),
                Semantics(
                  label: hidden ? 'Nominal disembunyikan' : null,
                  excludeSemantics: hidden,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(money(data.totalBalance), style: BmkgText.amountDisplay(c.textPrimary)),
                  ),
                ),
                const SizedBox(height: 2),
                Text('${active.length} dompet aktif', style: BmkgText.caption(c.brandText)),
              ],
            ),
          ),
          if (active.isEmpty) ...[
            const SizedBox(height: 12),
            const BmkgCallout(tone: BmkgTone.warning, title: 'Semua dompet diarsipkan', message: 'Aktifkan atau tambah minimal 1 dompet sebelum mencatat transaksi.'),
          ],
          for (final type in AccountType.values)
            if (active.any((a) => a.type == type)) ...[
              const SizedBox(height: 12),
              BmkgGroupCard(title: type.label, rows: [for (final a in active.where((a) => a.type == type)) _row(context, ref, a, money)]),
            ],
          if (archived.isNotEmpty) ...[
            const SizedBox(height: 12),
            // Figma `Archived`: baris datar 48 (bgSubtle, radius 12): ikon 20 + "Diarsipkan (N)" + chevron 20.
            Semantics(
              button: true,
              expanded: showArchived,
              label: 'Diarsipkan (${archived.length})',
              excludeSemantics: true,
              onTap: onToggleArchived,
              child: InkWell(
                onTap: onToggleArchived,
                borderRadius: BorderRadius.circular(BmkgRadius.r12),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(color: c.bgSubtle, borderRadius: BorderRadius.circular(BmkgRadius.r12)),
                  child: Row(
                    children: [
                      BmkgIcon(BmkgIcons.archive, size: 20, color: c.textPrimary),
                      const SizedBox(width: 8),
                      Expanded(child: Text('Diarsipkan (${archived.length})', style: BmkgText.bodyStrong(c.textPrimary))),
                      BmkgIcon(showArchived ? BmkgIcons.altArrowDown : BmkgIcons.altArrowRight, size: 20, color: c.textSecondary),
                    ],
                  ),
                ),
              ),
            ),
            if (showArchived) ...[
              const SizedBox(height: 12),
              BmkgCard(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Column(
                  children: [
                    for (final (i, a) in archived.indexed) ...[if (i > 0) Divider(height: 1, color: c.borderSubtle), _row(context, ref, a, money)],
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _row(BuildContext context, WidgetRef ref, Account a, String Function(String) money) =>
      BmkgAccountCard(name: a.name, type: a.type.name, balanceText: money(a.balance), archived: a.isArchived, onTap: () => _showWalletActions(context, ref, a));
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.error, required this.onRetry});
  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final e = ApiException.from(error);
    return BmkgLoadError(title: 'Dompet belum bisa dimuat', message: e.message, onRetry: onRetry);
  }
}

class _ListSkeleton extends StatelessWidget {
  const _ListSkeleton();

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Memuat',
    child: ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      physics: const NeverScrollableScrollPhysics(),
      children: [
        const BmkgSkeleton(height: 72, radius: BmkgRadius.r16),
        const SizedBox(height: 24),
        for (var i = 0; i < 4; i++) ...[const BmkgSkeleton(height: 64, radius: BmkgRadius.r16), const SizedBox(height: 8)],
      ],
    ),
  );
}

/// Aksi satu dompet: Ubah Nama, Arsipkan/Aktifkan Lagi, Hapus. Hapus dompet yang sudah punya riwayat (`IN_USE`)
/// menawarkan Arsipkan lewat sheet konfirmasi.
Future<void> _showWalletActions(BuildContext context, WidgetRef ref, Account a) async {
  final repo = ref.read(accountsRepositoryProvider);

  Future<void> run(Future<void> Function() action, String done) async {
    try {
      await action();
      ref.invalidate(accountsProvider);
      if (context.mounted) showBmkgToast(context, message: done);
    } on ApiException catch (e) {
      if (!context.mounted) return;
      if (e.code == 'IN_USE') {
        final archive = await showBmkgConfirmSheet(context, title: e.title ?? 'Dompet tidak bisa dihapus', message: e.message, confirmLabel: 'Arsipkan', icon: BmkgIcons.archive);
        if (archive) await run(() => repo.updateAccount(a.id, isArchived: true), 'Dompet diarsipkan.');
      } else {
        showBmkgToast(context, message: e.message, tone: BmkgTone.error);
      }
    }
  }

  final choice = await showBmkgBottomSheet<String>(
    context,
    builder: (ctx) => BmkgSheetBody(
      title: a.name,
      children: [
        BmkgListRow(title: 'Ubah Nama', leading: const _ActionIcon(BmkgIcons.pen), onTap: () => Navigator.pop(ctx, 'rename')),
        BmkgListRow(
          title: a.isArchived ? 'Aktifkan Lagi' : 'Arsipkan',
          subtitle: a.isArchived ? null : 'Disembunyikan, riwayat laporan tetap utuh',
          leading: const _ActionIcon(BmkgIcons.archive),
          onTap: () => Navigator.pop(ctx, 'archive'),
        ),
        BmkgListRow(title: 'Hapus', destructive: true, leading: const _ActionIcon(BmkgIcons.trash, destructive: true), onTap: () => Navigator.pop(ctx, 'delete')),
      ],
    ),
  );
  if (!context.mounted) return;
  switch (choice) {
    case 'rename':
      final name = await _promptName(context, a.name);
      if (name != null) await run(() => repo.updateAccount(a.id, name: name), 'Nama dompet diperbarui.');
    case 'archive':
      await run(() => repo.updateAccount(a.id, isArchived: !a.isArchived), a.isArchived ? 'Dompet diaktifkan lagi.' : 'Dompet diarsipkan.');
    case 'delete':
      final ok = await showBmkgConfirmSheet(
        context,
        title: 'Hapus dompet "${a.name}"?',
        message: 'Dompet hanya bisa dihapus jika belum pernah dipakai di transaksi. Kalau sudah, kami tawarkan arsip supaya laporanmu tetap utuh.',
        confirmLabel: 'Hapus',
        destructive: true,
      );
      if (ok) await run(() => repo.deleteAccount(a.id), 'Dompet dihapus.');
  }
}

class _ActionIcon extends StatelessWidget {
  const _ActionIcon(this.icon, {this.destructive = false});
  final String icon;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return BmkgIconBadge(icon: icon, fg: destructive ? c.expenseText : c.brandText, bg: destructive ? c.expenseBg : c.brandSoft, size: 40);
  }
}

Future<String?> _promptName(BuildContext context, String current) => showBmkgBottomSheet<String>(context, builder: (_) => _RenameSheet(current: current));

class _RenameSheet extends StatefulWidget {
  const _RenameSheet({required this.current});
  final String current;

  @override
  State<_RenameSheet> createState() => _RenameSheetState();
}

class _RenameSheetState extends State<_RenameSheet> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    if (_formKey.currentState!.validate()) Navigator.pop(context, _name.text.trim());
  }

  @override
  Widget build(BuildContext context) => BmkgSheetBody(
    title: 'Ubah Nama Dompet',
    formKey: _formKey,
    children: [
      BmkgTextField(
        label: 'Nama Dompet',
        controller: _name,
        autofocus: true,
        maxLength: 60,
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.done,
        validator: (v) => (v == null || v.trim().isEmpty) ? 'Nama dompet wajib diisi.' : null,
        onSubmitted: (_) => _save(),
      ),
      const SizedBox(height: 24),
      BmkgButton(label: 'Simpan', onPressed: _save),
    ],
  );
}

/// Sheet "Tambah Dompet" (juga dipakai CTA empty state Beranda, formulir transaksi, dan Jadwal Rutin).
Future<void> showAccountSheet(BuildContext context) => showBmkgBottomSheet<void>(context, builder: (_) => const _AccountForm());

class _AccountForm extends ConsumerStatefulWidget {
  const _AccountForm();

  @override
  ConsumerState<_AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends ConsumerState<_AccountForm> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _balance = TextEditingController();
  AccountType _type = AccountType.bank;
  bool _saving = false;
  ApiException? _error;

  @override
  void dispose() {
    _name.dispose();
    _balance.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(accountsRepositoryProvider).createAccount(name: _name.text.trim(), type: _type, initialBalance: parseRupiahInput(_balance.text.isEmpty ? '0' : _balance.text)!);
      ref.invalidate(accountsProvider);
      if (mounted) Navigator.pop(context);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    return BmkgSheetBody(
      title: 'Tambah Dompet',
      formKey: _formKey,
      children: [
        if (error != null) ...[
          BmkgCallout(
            tone: BmkgTone.error,
            title: error.isNetwork ? error.displayTitle : 'Gagal menyimpan dompet',
            message: error.message,
            actionLabel: error.isRetryable ? 'Coba Lagi' : null,
            onAction: _save,
          ),
          const SizedBox(height: 16),
        ],
        // Figma SCR-08 Tambah Dompet: Segment control tipe langsung di atas (tanpa label "Tipe"), lalu Nama & Saldo awal.
        BmkgSegmentControl<AccountType>(
          segments: [for (final t in AccountType.values) BmkgSegment(value: t, label: t.label)],
          selected: _type,
          onChanged: (t) => setState(() => _type = t),
        ),
        const SizedBox(height: 16),
        BmkgTextField(
          label: 'Nama dompet',
          controller: _name,
          hint: 'Contoh: BCA, GoPay, Dompet',
          textCapitalization: TextCapitalization.words,
          validator: (v) => (v == null || v.trim().isEmpty) ? 'Nama dompet wajib diisi.' : null,
        ),
        const SizedBox(height: 16),
        BmkgAmountField(
          controller: _balance,
          label: 'Saldo awal',
          validator: (v) => (v == null || v.isEmpty || parseRupiahInput(v) != null) ? null : 'Masukkan saldo awal yang valid, boleh 0.',
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 24),
        BmkgButton(label: 'Simpan Dompet', loading: _saving, onPressed: _save),
      ],
    );
  }
}
