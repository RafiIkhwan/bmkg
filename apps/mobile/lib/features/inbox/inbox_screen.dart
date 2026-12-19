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
import '../accounts/accounts_repository.dart';
import '../accounts/accounts_screen.dart';
import '../transactions/transaction_tile.dart' show historyWhen;
import '../transactions/transactions_repository.dart';
import 'inbox_repository.dart';
import 'receipt_image.dart';

Future<void> openInbox(BuildContext context) => Navigator.push<void>(context, MaterialPageRoute(builder: (_) => const InboxScreen()));

/// SCR-05 filter pills: `Semua`, `Notif`, `Nota`, `Rutin`.
enum _Filter {
  all('Semua', null),
  notification('Notif', InboxSource.notification),
  ocr('Nota', InboxSource.ocr),
  recurring('Rutin', InboxSource.recurring);

  const _Filter(this.label, this.source);
  final String label;
  final InboxSource? source;
}

/// SCR-05 · Inbox Review: candidates from Android notifications, Scan Nota and recurring
/// schedules. Nothing reaches balances or reports until the user approves it.
class InboxScreen extends ConsumerStatefulWidget {
  const InboxScreen({super.key, this.notice});

  /// Toast shown once on open (e.g. after a Scan Nota upload).
  final String? notice;

  @override
  ConsumerState<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends ConsumerState<InboxScreen> {
  final _busy = <int>{};
  ({String message, Future<void> Function() retry})? _actionError;
  _Filter _filter = _Filter.all;

  @override
  void initState() {
    super.initState();
    if (widget.notice case final notice?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showBmkgToast(context, message: notice);
      });
    }
  }

  void _toast(String message) => showBmkgToast(context, message: message);

  Future<void> _run(InboxItem item, Future<void> Function() action, {required String done, required bool wrote}) async {
    setState(() {
      _busy.add(item.id);
      _actionError = null;
    });
    try {
      await action();
      if (!mounted) return;
      // Approving moves balances and reports; rejecting only changes the queue and the badge.
      if (wrote) {
        refreshAfterWrite(ref);
      } else {
        ref
          ..invalidate(inboxProvider)
          ..invalidate(dashboardProvider);
      }
      _toast(done);
    } on ApiException catch (e) {
      if (!mounted || e.status == 401) return;
      if (e.status == 409 || e.status == 404) {
        // FR-005 edge case: another device already approved or rejected it.
        ref
          ..invalidate(inboxProvider)
          ..invalidate(dashboardProvider);
        _toast('Item ini sudah diproses di perangkat lain. Daftar diperbarui.');
      } else if (e.status == 400 && wrote) {
        await _edit(item, error: e.message);
      } else {
        setState(() => _actionError = (message: e.message, retry: () => _run(item, action, done: done, wrote: wrote)));
      }
    } finally {
      if (mounted) setState(() => _busy.remove(item.id));
    }
  }

  Future<void> _approve(InboxItem item, List<Account> accounts, List<Category> categories) async {
    // Missing amount, account or category: Setujui opens "Edit Singkat" instead (FR-005 edge case).
    if (!item.isCompleteWith(accounts, categories)) return _edit(item);
    await _run(item, () => ref.read(inboxRepositoryProvider).approve(item.id), done: 'Transaksi dicatat. Saldo & laporan diperbarui.', wrote: true);
  }

  Future<void> _reject(InboxItem item) async {
    final ok = await showBmkgConfirmSheet(
      context,
      title: 'Tolak kandidat ini?',
      message: 'Item dihapus dari antrean. Saldo dan laporan tidak berubah.',
      confirmLabel: 'Tolak',
      destructive: true,
      icon: BmkgIcons.close,
    );
    if (!ok || !mounted) return;
    await _run(item, () => ref.read(inboxRepositoryProvider).reject(item.id), done: 'Kandidat ditolak. Saldo & laporan tidak berubah.', wrote: false);
  }

  Future<void> _edit(InboxItem item, {String? error}) async {
    final saved = await showBmkgFormSheet<bool>(
      context,
      builder: (_, dirty) => _EditSheet(item: item, initialError: error, dirtyState: dirty),
    );
    if (saved == true && mounted) {
      refreshAfterWrite(ref);
      _toast('Transaksi dicatat. Saldo & laporan diperbarui.');
    } else if (saved == false && mounted) {
      // The sheet hit a 409: someone else processed it.
      ref
        ..invalidate(inboxProvider)
        ..invalidate(dashboardProvider);
      _toast('Item ini sudah diproses di perangkat lain. Daftar diperbarui.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final async = ref.watch(inboxProvider);
    final accounts = ref.watch(accountsProvider).value?.accounts ?? const <Account>[];
    final categories = ref.watch(categoriesProvider).value ?? const <Category>[];
    final items = async.value;
    final actionError = _actionError;
    void retry() => ref.invalidate(inboxProvider);

    return Scaffold(
      backgroundColor: c.bgCanvas,
      appBar: const BmkgTopBar(title: 'Inbox Review'),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(inboxProvider.future),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(BmkgSpace.s16, BmkgSpace.s12, BmkgSpace.s16, BmkgSpace.s24),
          children: [
            if (actionError != null) ...[
              BmkgCallout(tone: BmkgTone.error, title: 'Gagal memproses aksi', message: _privateError(ref, actionError.message), actionLabel: 'Coba Lagi', onAction: actionError.retry),
              const SizedBox(height: BmkgSpace.s16),
            ],
            if (async.hasError && items != null) ...[
              BmkgCallout(tone: BmkgTone.error, title: 'Gagal memuat data terbaru', message: _privateError(ref, ApiException.from(async.error!).message), actionLabel: 'Coba Lagi', onAction: retry),
              const SizedBox(height: BmkgSpace.s16),
            ],
            ...switch (async) {
              AsyncValue(:final value?) when value.isEmpty => [
                BmkgEmptyState(
                  icon: BmkgIcons.checkCircle,
                  title: 'Semua beres!',
                  message: 'Tidak ada transaksi yang perlu ditinjau. Kandidat dari notifikasi, Scan Nota, dan jadwal rutin akan muncul di sini.',
                  actionLabel: 'Kembali ke Beranda',
                  onAction: () => Navigator.maybePop(context),
                  compact: true,
                ),
              ],
              AsyncValue(:final value?) => _queue(c, value, accounts, categories),
              AsyncValue(:final error?) => [BmkgLoadError(compact: true, title: 'Inbox belum bisa dimuat', message: _privateError(ref, ApiException.from(error).message), onRetry: retry)],
              _ => const [_Skeleton()],
            },
          ],
        ),
      ),
    );
  }

  List<Widget> _queue(BmkgColors c, List<InboxItem> all, List<Account> accounts, List<Category> categories) {
    final shown = _filter.source == null ? all : all.where((i) => i.source == _filter.source).toList();
    return [
      Text('${all.length} transaksi menunggu ditinjau', style: BmkgText.body(c.textSecondary)),
      const SizedBox(height: BmkgSpace.s8),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final f in _Filter.values) ...[BmkgPillChip(label: f.label, selected: f == _filter, onTap: () => setState(() => _filter = f)), const SizedBox(width: 8)],
          ],
        ),
      ),
      const SizedBox(height: BmkgSpace.s8),
      if (shown.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: BmkgSpace.s24),
          child: Text('Tidak ada kandidat dari sumber ini.', textAlign: TextAlign.center, style: BmkgText.body(c.textSecondary)),
        ),
      for (final item in shown) ...[
        InboxCandidateCard(
          item: item,
          accounts: accounts,
          categories: categories,
          busy: _busy.contains(item.id),
          onApprove: () => _approve(item, accounts, categories),
          onEdit: () => _edit(item),
          onReject: () => _reject(item),
        ),
        const SizedBox(height: BmkgSpace.s12),
      ],
    ];
  }
}

/// Figma `Inbox Candidate Card` (`BmkgInboxCard`): source tag, duplicate badge, amount, merchant, suggested
/// account/category and the actions. Receipt candidates get a photo button that opens the authorised image.
class InboxCandidateCard extends ConsumerWidget {
  const InboxCandidateCard({super.key, required this.item, required this.accounts, required this.categories, required this.onApprove, required this.onEdit, required this.onReject, this.busy = false});
  final InboxItem item;
  final List<Account> accounts;
  final List<Category> categories;
  final VoidCallback onApprove;
  final VoidCallback onEdit;
  final VoidCallback onReject;
  final bool busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.bmkg;
    final i = item;
    final hidden = ref.watch(hideBalanceProvider);
    final category = categories.where((k) => k.id == i.categoryId).firstOrNull;
    final account = accounts.where((a) => a.id == i.accountId).firstOrNull;
    final title = [i.merchant, i.note, category?.name].firstWhere((s) => s != null && s.trim().isNotEmpty, orElse: () => null) ?? 'Transaksi tanpa nama';
    final missing = [if (!i.hasAmount) 'nominal', if (i.type == null) 'tipe', if (account == null || account.isArchived) 'dompet', if (category == null || category.isArchived) 'kategori'];
    final prefix = switch (i.type) {
      TxType.income => '+',
      TxType.expense => '-',
      _ => '',
    };
    final amountText = !i.hasAmount ? 'Nominal?' : (hidden ? maskedAmount : '$prefix${formatRupiah(i.amount!)}');
    final preview = i.preview == null ? null : '“${hidden ? maskRupiahIn(i.preview!) : i.preview!}”';

    return BmkgInboxCard(
      sourceLabel: i.sourceTag,
      timeText: historyWhen(i.transactedAt),
      title: title,
      subtitle: '${category?.name ?? 'Tanpa kategori'} · ${account?.name ?? 'Tanpa dompet'}',
      amountText: amountText,
      detail: preview,
      warning: missing.isEmpty ? null : 'Lengkapi ${missing.join(', ')} sebelum disetujui',
      duplicate: i.isPossibleDuplicate,
      complete: i.isCompleteWith(accounts, categories),
      busy: busy,
      thumbnail: i.hasReceipt
          ? Semantics(
              button: true,
              label: 'Lihat foto struk',
              excludeSemantics: true,
              onTap: () => _showReceipt(context, i),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _showReceipt(context, i),
                child: SizedBox.square(
                  dimension: BmkgSpace.tap,
                  child: Center(
                    child: BmkgIconBadge(icon: BmkgIcons.gallery, fg: c.transferText, bg: c.transferBg),
                  ),
                ),
              ),
            )
          : null,
      onReject: onReject,
      onEdit: onEdit,
      onApprove: onApprove,
    );
  }

  Future<void> _showReceipt(BuildContext context, InboxItem i) => showBmkgBottomSheet<void>(
    context,
    builder: (_) => Padding(
      padding: const EdgeInsets.fromLTRB(BmkgSpace.s16, 0, BmkgSpace.s16, BmkgSpace.s16),
      child: ReceiptPhotoCard(receipt: (transaction: false, id: i.id), height: 320),
    ),
  );
}

/// "Edit Singkat": complete or change the candidate (including turning it into a Transfer
/// Internal), then approve in one step. Pops true when recorded, false when another device won.
class _EditSheet extends ConsumerStatefulWidget {
  const _EditSheet({required this.item, this.initialError, this.dirtyState});
  final InboxItem item;
  final String? initialError;
  final SheetDirtyState? dirtyState;

  @override
  ConsumerState<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends ConsumerState<_EditSheet> {
  final _formKey = GlobalKey<FormState>();
  late final InboxItem _item = widget.item;
  late TxType _type = _item.type ?? TxType.expense;
  late final _amount = TextEditingController(text: _item.hasAmount ? groupThousands(_item.amount!.split('.').first) : '');
  late final _merchant = TextEditingController(text: _item.merchant ?? '');
  late final _note = TextEditingController(text: _item.note ?? '');
  final _adminFee = TextEditingController();
  int? _accountId;
  int? _destinationId;
  late int? _categoryId = _item.categoryId;
  bool _submitted = false;
  bool _saving = false;
  late String? _error = widget.initialError;
  String? _initial;
  String _snapshot() => [_type.name, _amount.text, _merchant.text, _note.text, _adminFee.text, '$_accountId', '$_destinationId', '$_categoryId'].join('|');

  @override
  void initState() {
    super.initState();
    for (final c in [_amount, _merchant, _note, _adminFee]) {
      c.addListener(() { if (mounted) setState(() {}); });
    }
  }

  @override
  void dispose() {
    _amount.dispose();
    _merchant.dispose();
    _note.dispose();
    _adminFee.dispose();
    super.dispose();
  }

  /// Picker validation errors: only shown after Save is tapped.
  ({String? account, String? destination, String? category}) _pickerErrors() {
    if (!_submitted) return (account: null, destination: null, category: null);
    final transfer = _type == TxType.transfer;
    return (
      account: _accountId == null ? 'Pilih dompet.' : null,
      destination: !transfer ? null : (_destinationId == null ? 'Pilih dompet tujuan.' : (_destinationId == _accountId ? 'Harus beda dari dompet asal.' : null)),
      category: transfer || _categoryId != null ? null : 'Pilih kategori.',
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    final formOk = _formKey.currentState!.validate();
    setState(() => _submitted = true);
    final e = _pickerErrors();
    if (!formOk || e.account != null || e.destination != null || e.category != null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final typed = parseRupiahInput(_amount.text)!;
    final original = _item.amount;
    final approval = InboxApproval(
      type: _type,
      // An untouched amount keeps its stored cents.
      amount: original != null && typed == original.split('.').first ? original : typed,
      accountId: _accountId!,
      destinationAccountId: _destinationId,
      categoryId: _categoryId,
      adminFee: parseRupiahInput(_adminFee.text) ?? '0',
      merchant: _merchant.text,
      note: _note.text,
    );
    try {
      await ref.read(inboxRepositoryProvider).approve(_item.id, approval);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (!mounted || e.status == 401) return;
      if (e.status == 409 || e.status == 404) return Navigator.pop(context, false);
      setState(() => _error = e.isNetwork ? 'Isian kamu masih tersimpan. Periksa koneksi, lalu coba lagi.' : '${e.message} Isian kamu masih tersimpan.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickAccount(List<Account> accounts, {required bool destination}) async {
    final selected = destination ? _destinationId : _accountId;
    final id = await showBmkgBottomSheet<int>(
      context,
      builder: (ctx) => BmkgSheetBody(
        title: destination ? 'Ke Dompet' : (_type == TxType.transfer ? 'Dari Dompet' : 'Pilih Dompet'),
        children: [
          for (final a in accounts)
            BmkgListRow(
              title: a.name,
              subtitle: a.type.label,
              leading: BmkgIconBadge(icon: BmkgIcons.accountType(a.type.name), fg: ctx.bmkg.brandPrimary, bg: ctx.bmkg.brandSoft),
              trailing: a.id == selected ? BmkgIcon(BmkgIcons.checkCircle, role: BmkgIconRole.emphasis, color: ctx.bmkg.brandPrimary) : null,
              chevron: false,
              onTap: () => Navigator.pop(ctx, a.id),
            ),
        ],
      ),
    );
    if (id != null && mounted) setState(() => destination ? _destinationId = id : _accountId = id);
  }

  Future<void> _pickCategory(List<Category> categories) async {
    final id = await showBmkgBottomSheet<int>(
      context,
      builder: (ctx) => BmkgSheetBody(
        title: 'Pilih Kategori',
        children: [
          for (final k in categories)
            BmkgListRow(
              title: k.name,
              leading: BmkgIconBadge.category(ctx, k.icon),
              trailing: k.id == _categoryId ? BmkgIcon(BmkgIcons.checkCircle, role: BmkgIconRole.emphasis, color: ctx.bmkg.brandPrimary) : null,
              chevron: false,
              onTap: () => Navigator.pop(ctx, k.id),
            ),
        ],
      ),
    );
    if (id != null && mounted) setState(() => _categoryId = id);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final accountsAsync = ref.watch(accountsProvider);
    final categoriesAsync = ref.watch(categoriesProvider);
    final accountsData = accountsAsync.value;
    final allCategories = categoriesAsync.value;
    if (accountsData == null || allCategories == null) {
      final error = accountsAsync.error ?? categoriesAsync.error;
      return BmkgSheetBody(
        title: 'Edit Singkat',
        children: [
          if (error != null)
            BmkgCallout(
              tone: BmkgTone.error,
              title: 'Gagal memuat dompet & kategori',
              message: _privateError(ref, ApiException.from(error).message),
              actionLabel: 'Coba Lagi',
              onAction: () => ref
                ..invalidate(accountsProvider)
                ..invalidate(categoriesProvider),
            )
          else
            Semantics(
              label: 'Memuat',
              container: true,
              child: const Column(
                children: [
                  BmkgSkeleton(height: 48),
                  SizedBox(height: BmkgSpace.s12),
                  BmkgSkeleton(height: 48),
                  SizedBox(height: BmkgSpace.s12),
                  BmkgSkeleton(height: 48),
                ],
              ),
            ),
        ],
      );
    }
    final accounts = accountsData.accounts.where((a) => !a.isArchived).toList();
    // Keep the suggestion when it is still active; with a single account there is nothing to choose.
    _accountId ??= accounts.where((a) => a.id == _item.accountId).firstOrNull?.id ?? (accounts.length == 1 ? accounts.single.id : null);
    final transfer = _type == TxType.transfer;
    final categoryType = _type == TxType.income ? CategoryType.income : CategoryType.expense;
    final categories = allCategories.where((k) => k.type == categoryType && !k.isArchived).toList();
    if (!categories.any((k) => k.id == _categoryId)) _categoryId = null;
    final account = accounts.where((a) => a.id == _accountId).firstOrNull;
    final destination = accounts.where((a) => a.id == _destinationId).firstOrNull;
    final category = categories.where((k) => k.id == _categoryId).firstOrNull;
    final errors = _pickerErrors();
    final error = _error;
    const gap = SizedBox(height: BmkgSpace.s16);
    _initial ??= _snapshot(); // after the suggested wallet/category defaults are resolved

    return DirtyAwareBottomSheet(
      dirty: _snapshot() != _initial,
      state: widget.dirtyState,
      child: BmkgSheetBody(
      title: 'Edit Singkat',
      formKey: _formKey,
      children: [
        if (error != null) ...[BmkgCallout(tone: BmkgTone.error, title: 'Gagal menyetujui', message: _privateError(ref, error)), gap],
        BmkgSegmentControl<TxType>(
          segments: [for (final t in TxType.values) BmkgSegment(value: t, label: t.label)],
          selected: _type,
          onChanged: (t) => setState(() => _type = t),
        ),
        gap,
        BmkgAmountField(controller: _amount, validator: (v) => toCents(parseRupiahInput(v ?? '') ?? '0') <= 0 ? 'Masukkan nominal lebih dari 0.' : null),
        gap,
        if (accounts.isEmpty)
          BmkgEmptyState(
            icon: BmkgIcons.wallet,
            title: 'Belum ada dompet',
            message: 'Tambahkan dompet dulu agar transaksi ini bisa dicatat.',
            actionLabel: 'Tambah Dompet & Rekening',
            compact: true,
            onAction: () async {
              await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const AccountsScreen()));
              ref.invalidate(accountsProvider);
            },
          )
        else
          BmkgPickerField(label: transfer ? 'Dari dompet' : 'Dompet', value: account?.name, errorText: errors.account, onTap: _saving ? null : () => _pickAccount(accounts, destination: false)),
        gap,
        if (transfer && accounts.isNotEmpty) ...[
          BmkgPickerField(label: 'Ke dompet', value: destination?.name, errorText: errors.destination, onTap: _saving ? null : () => _pickAccount(accounts, destination: true)),
          gap,
          BmkgAmountField(controller: _adminFee, label: 'Biaya admin (opsional)'),
          const SizedBox(height: 6),
          Text(
            'Transfer Internal tidak dihitung sebagai pemasukan/pengeluaran; hanya biaya admin yang masuk pengeluaran.',
            style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400),
          ),
        ] else if (!transfer) ...[
          BmkgPickerField(
            label: 'Kategori',
            value: category?.name,
            leading: category == null ? null : BmkgIconBadge.category(context, category.icon, size: 24),
            errorText: errors.category,
            onTap: _saving ? null : () => _pickCategory(categories),
          ),
          gap,
          BmkgTextField(label: 'Merchant', controller: _merchant, hint: 'Contoh: Indomaret', textCapitalization: TextCapitalization.words),
        ],
        gap,
        BmkgTextField(label: 'Catatan (opsional)', controller: _note, textInputAction: TextInputAction.done),
        if (_item.hasReceipt) ...[gap, ReceiptPhotoCard(receipt: (transaction: false, id: _item.id), height: 140)],
        const SizedBox(height: BmkgSpace.s24),
        BmkgButton(label: 'Setujui & Catat', loading: _saving, onPressed: _save),
      ],
      ),
    );
  }
}

class _Skeleton extends StatelessWidget {
  const _Skeleton();

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Memuat',
    container: true,
    child: Column(
      children: [
        const _PillsSkeleton(),
        const SizedBox(height: BmkgSpace.s12),
        for (var i = 0; i < 3; i++) ...[const _CardSkeleton(), const SizedBox(height: BmkgSpace.s12)],
      ],
    ),
  );
}

/// Filter pill row skeleton (`Semua`, `Notif`, `Nota`, `Rutin`).
class _PillsSkeleton extends StatelessWidget {
  const _PillsSkeleton();

  @override
  Widget build(BuildContext context) => const Align(
    alignment: Alignment.centerLeft,
    child: Wrap(
      spacing: BmkgSpace.s8,
      children: [
        BmkgSkeleton(height: 36, width: 64, radius: BmkgRadius.full),
        BmkgSkeleton(height: 36, width: 64, radius: BmkgRadius.full),
        BmkgSkeleton(height: 36, width: 64, radius: BmkgRadius.full),
        BmkgSkeleton(height: 36, width: 64, radius: BmkgRadius.full),
      ],
    ),
  );
}

/// Skeleton for a single Inbox card matching `BmkgInboxCard`: source tag, title + subtitle + amount,
/// then Reject (48) + Edit + Approve (1:2) actions. Matches the Figma SCR-05 Loading frame.
class _CardSkeleton extends StatelessWidget {
  const _CardSkeleton();

  @override
  Widget build(BuildContext context) => const BmkgCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BmkgSkeleton(height: 24, width: 72, radius: BmkgRadius.full),
        SizedBox(height: BmkgSpace.s12),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BmkgSkeleton(height: 14, width: 160, radius: BmkgRadius.r8),
                  SizedBox(height: 6),
                  BmkgSkeleton(height: 10, width: 100, radius: BmkgRadius.r8),
                ],
              ),
            ),
            SizedBox(width: BmkgSpace.s12),
            BmkgSkeleton(height: 12, width: 64, radius: BmkgRadius.r8),
          ],
        ),
        SizedBox(height: BmkgSpace.s12),
        Row(
          children: [
            BmkgSkeleton(height: BmkgSpace.tap, width: BmkgSpace.tap),
            SizedBox(width: BmkgSpace.s8),
            Expanded(child: BmkgSkeleton(height: BmkgSpace.tap)),
            SizedBox(width: BmkgSpace.s8),
            Expanded(flex: 2, child: BmkgSkeleton(height: BmkgSpace.tap)),
          ],
        ),
      ],
    ),
  );
}

String _privateError(WidgetRef ref, String message) => ref.watch(hideBalanceProvider) ? maskRupiahIn(message) : message;
