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
import '../pockets/pockets_repository.dart' show pocketsProvider;
import '../transactions/transactions_repository.dart' show refreshAfterWrite;
import 'accounts_repository.dart';

/// SCR-08 · Dompet & Rekening (formerly "Akun & Kategori"; the Categories tab was removed and categories are now read-only system entries).
/// Opened from Settings, the `Dompet` Quick Action, and the `Total Saldo` tile on Home.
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
        AsyncValue(:final value?) => _WalletList(
          data: value,
          showArchived: _showArchived,
          onToggleArchived: () => setState(() => _showArchived = !_showArchived),
        ),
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
          // Figma TotalCard: white card, three vertical lines (label, amount, active wallet count).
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
                const SizedBox(height: 12),
                _totalRow(c, 'Bebas Dipakai', money(data.totalUnallocated)),
                const SizedBox(height: 6),
                _totalRow(c, 'Disisihkan', money(data.totalAllocated)),
              ],
            ),
          ),
          if (active.isEmpty) ...[
            const SizedBox(height: 12),
            const BmkgCallout(
              tone: BmkgTone.warning,
              title: 'Semua dompet diarsipkan',
              message: 'Aktifkan atau tambah minimal 1 dompet sebelum mencatat transaksi.',
            ),
          ],
          for (final type in AccountType.values)
            if (active.any((a) => a.type == type)) ...[
              const SizedBox(height: 12),
              BmkgGroupCard(title: type.label, rows: [for (final a in active.where((a) => a.type == type)) _row(context, ref, a, money)]),
            ],
          if (archived.isNotEmpty) ...[
            const SizedBox(height: 12),
            // Figma `Archived`: 48px flat row (bgSubtle, radius 12): 20px icon + "Diarsipkan (N)" + 20px chevron.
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

  Widget _totalRow(BmkgColors c, String label, String amount) => Row(
    children: [
      Expanded(child: Text(label, style: BmkgText.caption(c.textSecondary))),
      Flexible(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(amount, style: BmkgText.bodyStrong(c.textPrimary, true)),
        ),
      ),
    ],
  );

  Widget _row(BuildContext context, WidgetRef ref, Account a, String Function(String) money) {
    final balanceCents = toCents(a.balance);
    return BmkgAccountCard(
      name: a.name,
      type: a.type.name,
      balanceText: money(a.balance),
      archived: a.isArchived,
      freeText: money(a.unallocatedAmount),
      allocatedText: money(a.allocatedAmount),
      allocatedFraction: balanceCents <= 0 ? (toCents(a.allocatedAmount) > 0 ? 1.0 : 0.0) : (toCents(a.allocatedAmount) / balanceCents).clamp(0.0, 1.0),
      onTap: () => _showWalletActions(context, ref, a),
    );
  }
}

class _LoadError extends ConsumerWidget {
  const _LoadError({required this.error, required this.onRetry});
  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = ApiException.from(error);
    return BmkgLoadError(title: 'Dompet belum bisa dimuat', message: _maskedError(ref.watch(hideBalanceProvider), e.message), onRetry: onRetry);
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

/// Sweep C3: server error text renders masked while Hide Balance is on.
String _maskedError(bool hidden, String message) => hidden ? maskRupiahIn(message) : message;

const _allocationsGuardMessage = 'Dompet ini masih menyimpan alokasi kantong/goal. Tarik atau pindahkan alokasinya dulu, lalu arsipkan lagi.';

/// Wallet detail sheet: Unallocated/Allocated breakdown, linked pockets, then existing actions.
/// Allocated archive/delete guard is checked from the snapshot without calling the API.
Future<void> _showWalletActions(BuildContext context, WidgetRef ref, Account a) async {
  final repo = ref.read(accountsRepositoryProvider);
  final hidden = ref.read(hideBalanceProvider);
  String money(String v) => hidden ? maskedAmount : formatRupiah(v);
  final hasAllocations = toCents(a.allocatedAmount) > 0;

  Future<void> run(Future<void> Function() action, String done) async {
    try {
      await action();
      refreshAfterWrite(ref);
      if (context.mounted) showBmkgToast(context, message: done);
    } on ApiException catch (e) {
      if (!context.mounted) return;
      if (e.code == 'ACCOUNT_HAS_ALLOCATIONS') {
        ref.invalidate(accountsProvider);
        ref.invalidate(pocketsProvider);
        await showBmkgAlertSheet(context, title: 'Dompet masih menyimpan alokasi', message: hidden ? maskRupiahIn(e.message) : e.message);
      } else if (e.code == 'IN_USE' && !hasAllocations) {
        final archive = await showBmkgConfirmSheet(
          context,
          title: _maskedError(hidden, e.title ?? 'Dompet tidak bisa dihapus'),
          message: _maskedError(hidden, e.message),
          confirmLabel: 'Arsipkan',
          icon: BmkgIcons.archive,
        );
        if (archive) await run(() => repo.updateAccount(a.id, isArchived: true), 'Dompet diarsipkan.');
      } else {
        showBmkgToast(context, message: hidden ? maskRupiahIn(e.message) : e.message, tone: BmkgTone.error);
      }
    }
  }

  Future<void> guardAllocations() => showBmkgAlertSheet(context, title: 'Dompet masih menyimpan alokasi', message: _allocationsGuardMessage);

  final typeLabel = switch (a.type) {
    AccountType.bank => 'Rekening Bank',
    AccountType.ewallet => 'E-Wallet',
    AccountType.cash => 'Tunai',
  };
  final choice = await showBmkgBottomSheet<String>(
    context,
    builder: (ctx) {
      final c = ctx.bmkg;
      Widget amountRow(String label, String amount) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Expanded(child: Text(label, style: BmkgText.body(c.textSecondary))),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(money(amount), style: BmkgText.bodyStrong(c.textPrimary, true)),
              ),
            ),
          ],
        ),
      );
      return BmkgSheetBody(
        title: a.name,
        children: [
          Text(a.isArchived ? 'Diarsipkan' : typeLabel, style: BmkgText.caption(c.textSecondary)),
          const SizedBox(height: 8),
          amountRow('Total Saldo', a.balance),
          amountRow('Bebas Dipakai', a.unallocatedAmount),
          amountRow('Disisihkan', a.allocatedAmount),
          const SizedBox(height: 12),
          Text('Disisihkan di', style: BmkgText.bodyStrong(c.textPrimary)),
          const SizedBox(height: 4),
          if (a.pockets.isEmpty)
            Text('Belum ada dana yang disisihkan dari dompet ini.', style: BmkgText.body(c.textSecondary))
          else
            for (final pk in a.pockets)
              BmkgListRow(
                title: pk.name,
                subtitle: pk.kind == 'goal' ? 'Goal' : 'Kantong',
                leading: const _ActionIcon(BmkgIcons.moneyBag),
                trailing: Text(money(pk.allocatedAmount), style: BmkgText.bodyStrong(c.textPrimary, true)),
                chevron: false,
              ),
          const SizedBox(height: 12),
          if (!a.isArchived)
            BmkgListRow(
              title: 'Edit Saldo',
              subtitle: 'Dicatat sebagai transaksi penyesuaian',
              leading: const _ActionIcon(BmkgIcons.wallet),
              onTap: () => Navigator.pop(ctx, 'balance'),
            ),
          BmkgListRow(title: 'Ubah Nama', leading: const _ActionIcon(BmkgIcons.pen), onTap: () => Navigator.pop(ctx, 'rename')),
          BmkgListRow(
            title: a.isArchived ? 'Aktifkan Lagi' : 'Arsipkan',
            subtitle: a.isArchived ? null : 'Disembunyikan, riwayat laporan tetap utuh',
            leading: const _ActionIcon(BmkgIcons.archive),
            onTap: () => Navigator.pop(ctx, 'archive'),
          ),
          BmkgListRow(
            title: 'Hapus',
            destructive: true,
            leading: const _ActionIcon(BmkgIcons.trash, destructive: true),
            onTap: () => Navigator.pop(ctx, 'delete'),
          ),
        ],
      );
    },
  );
  if (!context.mounted) return;
  switch (choice) {
    case 'balance':
      final balance = await _promptBalance(context, a.balance);
      if (balance != null) await run(() => repo.adjustBalance(a.id, balance), 'Saldo dompet disesuaikan.');
    case 'rename':
      final name = await _promptName(context, a.name);
      if (name != null) await run(() => repo.updateAccount(a.id, name: name), 'Nama dompet diperbarui.');
    case 'archive':
      if (!a.isArchived && hasAllocations) {
        await guardAllocations();
      } else {
        await run(() => repo.updateAccount(a.id, isArchived: !a.isArchived), a.isArchived ? 'Dompet diaktifkan lagi.' : 'Dompet diarsipkan.');
      }
    case 'delete':
      if (hasAllocations) {
        await guardAllocations();
        break;
      }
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
  bool _popped = false;
  late final _name = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    // Sibling of C7-iii: one pop only, however the save is triggered.
    if (_popped || !_formKey.currentState!.validate()) return;
    _popped = true;
    Navigator.pop(context, _name.text.trim());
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

/// "Tambah Dompet" sheet (also used by the Home empty-state CTA, transaction form, and Recurring Schedules).
Future<void> showAccountSheet(BuildContext context) => showBmkgFormSheet<void>(context, builder: (_, dirty) => _AccountForm(dirtyState: dirty));

class _AccountForm extends ConsumerStatefulWidget {
  const _AccountForm({this.dirtyState});
  final SheetDirtyState? dirtyState;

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
  late final String _initial = _snapshot();
  String _snapshot() => [_type.name, _name.text, _balance.text].join('|');

  @override
  void initState() {
    super.initState();
    for (final c in [_name, _balance]) {
      c.addListener(() {
        if (mounted) setState(() {});
      });
    }
  }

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
      await ref
          .read(accountsRepositoryProvider)
          .createAccount(name: _name.text.trim(), type: _type, initialBalance: parseRupiahInput(_balance.text.isEmpty ? '0' : _balance.text)!);
      refreshAfterWrite(ref);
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
    final hidden = ref.watch(hideBalanceProvider);
    return DirtyAwareBottomSheet(
      dirty: _snapshot() != _initial,
      state: widget.dirtyState,
      child: BmkgSheetBody(
        title: 'Tambah Dompet',
        formKey: _formKey,
        children: [
          if (error != null) ...[
            BmkgCallout(
              tone: BmkgTone.error,
              title: _maskedError(hidden, error.isNetwork ? error.displayTitle : 'Gagal menyimpan dompet'),
              message: _maskedError(hidden, error.message),
              actionLabel: error.isRetryable ? 'Coba Lagi' : null,
              onAction: _save,
            ),
            const SizedBox(height: 16),
          ],
          // Figma SCR-08 Tambah Dompet: type segment control directly at the top (no "Tipe" label), then Name & Initial Balance.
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
      ),
    );
  }
}

Future<String?> _promptBalance(BuildContext context, String current) => showBmkgBottomSheet<String>(context, builder: (_) => _BalanceSheet(current: current));

/// Edit Saldo: required whole-Rupiah amount, never a silent Rp 0. The server accepts >= 0 with
/// 2 decimals; this field edits whole Rupiah, so stored cents are shown and kept when untouched,
/// and a negative stored balance is shown as-is instead of being quietly flipped.
class _BalanceSheet extends ConsumerStatefulWidget {
  const _BalanceSheet({required this.current});
  final String current;
  @override
  ConsumerState<_BalanceSheet> createState() => _BalanceSheetState();
}

class _BalanceSheetState extends ConsumerState<_BalanceSheet> {
  final _formKey = GlobalKey<FormState>();
  late final bool _negative = toCents(widget.current) < 0;
  late final bool _hasCents = toCents(widget.current) % 100 != 0;
  late final _amount = TextEditingController(text: _negative ? '' : groupThousands(widget.current.split('.').first.replaceFirst('-', '')));
  late String _lastText = _amount.text;
  bool _edited = false;
  bool _popped = false;

  @override
  void initState() {
    super.initState();
    // Text changes only: tapping the field moves the selection and must not count as an edit.
    _amount.addListener(() {
      if (_amount.text != _lastText) {
        _lastText = _amount.text;
        _edited = true;
      }
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _save() {
    // Sweep C7-iii: double-tap / Enter-then-tap pops exactly once with the right value.
    if (_popped || !_formKey.currentState!.validate()) return;
    _popped = true;
    final typed = parseRupiahInput(_amount.text)!;
    // Untouched field keeps the stored cents exactly; any real edit wins, so a stored 0.50 can
    // be zeroed explicitly by clearing the field and typing 0 (its whole part already reads 0).
    Navigator.pop(context, !_negative && !_edited && typed == widget.current.split('.').first ? widget.current : typed);
  }

  @override
  Widget build(BuildContext context) {
    final hidden = ref.watch(hideBalanceProvider);
    String recorded() => hidden ? maskedAmount : formatRupiah(widget.current);
    return BmkgSheetBody(
      title: 'Edit Saldo Dompet',
      formKey: _formKey,
      children: [
        BmkgAmountField(
          controller: _amount,
          label: 'Saldo saat ini',
          validator: (v) => (v == null || v.trim().isEmpty)
              ? 'Saldo wajib diisi. Isi 0 bila dompet memang kosong.'
              : (parseRupiahInput(v) == null ? 'Masukkan saldo yang valid, 0 atau lebih.' : null),
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 8),
        Text(
          _negative
              ? 'Saldo tercatat ${recorded()}. Masukkan saldo yang benar (0 atau lebih) untuk memperbaikinya.'
              : _hasCents
              ? 'Saldo tercatat ${recorded()}. Sen-nya tetap bila kolomnya tidak diubah; nominal yang kamu ketik (termasuk 0) disimpan sebagai Rupiah bulat.'
              : 'Selisihnya dicatat sebagai transaksi penyesuaian, bukan pemasukan atau pengeluaran, jadi laporan tidak berubah.',
        ),
        const SizedBox(height: 24),
        BmkgButton(label: 'Simpan Saldo', onPressed: _save),
      ],
    );
  }
}
