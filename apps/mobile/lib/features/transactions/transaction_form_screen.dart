import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/auto_category.dart';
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
import '../accounts/accounts_screen.dart' show showAccountSheet;
import '../pockets/spending_impact.dart';
import '../scan/scan_screen.dart';
import 'transactions_repository.dart';

/// Opens SCR-03. Pass [editing] to change an existing transaction, [initialType] to start on Transfer (Quick Action).
/// Resolves to true when saved or deleted.
Future<bool?> openTransactionForm(BuildContext context, {Txn? editing, int? lastAccountId, TxType? initialType}) => Navigator.push<bool>(
  context,
  MaterialPageRoute(
    builder: (_) => TransactionFormScreen(editing: editing, lastAccountId: lastAccountId, initialType: initialType),
  ),
);

/// Keadaan keypad/keyboard `SCR-03` (REVAMP-PLAN §6.1). Hanya satu yang aktif; `collapsed` = keduanya terlipat.
enum FormPad { amount, adminFee, note, collapsed }

/// SCR-03 · Form Quick-Add & Edit Transaksi (Keluar / Masuk / Transfer).
class TransactionFormScreen extends ConsumerStatefulWidget {
  const TransactionFormScreen({super.key, this.editing, this.lastAccountId, this.initialType});
  final Txn? editing;

  /// Preset for the account field: the account of the user's latest transaction.
  final int? lastAccountId;
  final TxType? initialType;

  @override
  ConsumerState<TransactionFormScreen> createState() => _TransactionFormScreenState();
}

class _TransactionFormScreenState extends ConsumerState<TransactionFormScreen> with SingleTickerProviderStateMixin {
  late final Txn? _old = widget.editing;
  late TxType _type = _old?.type ?? widget.initialType ?? TxType.expense;
  // Whole Rupiah typed on the keypad. An untouched edit sends the stored amount so cents survive.
  late String _digits = _old == null ? '' : _old.amount.split('.').first;
  late String _feeDigits = _old == null || toCents(_old.adminFee) == 0 ? '' : _old.adminFee.split('.').first;
  late final _amountCtl = TextEditingController(text: groupThousands(_digits));
  late final _feeCtl = TextEditingController(text: groupThousands(_feeDigits));
  final _amountFocus = FocusNode();
  final _feeFocus = FocusNode();
  bool _amountEdited = false;
  int? _accountId;
  late int? _destinationId = _old?.destinationAccountId;

  /// Pilihan manual (atau kategori transaksi lama). Selama [_categoryManuallyPicked] false, kategori diturunkan dari
  /// Catatan oleh mesin otomatis, jadi tebakan tidak pernah menimpa pilihan pengguna.
  late int? _categoryId = _old?.type == TxType.transfer ? null : _old?.categoryId;
  late bool _categoryManuallyPicked = _old != null && _old.type != TxType.transfer;
  late final _note = TextEditingController(text: _old?.note ?? '');
  final _noteFocus = FocusNode();
  late DateTime _when = _old?.transactedAt ?? DateTime.now();
  FormPad _pad = FormPad.amount;
  bool _saving = false;
  bool _submitted = false;
  ApiException? _error;
  late final AnimationController _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 360));

  @override
  void initState() {
    super.initState();
    for (final f in [_amountFocus, _feeFocus, _noteFocus]) {
      f.addListener(_syncPad);
    }
  }

  /// Keyboard bawaan HP: field yang sedang fokus menentukan jenis keyboard (angka untuk nominal/biaya admin, teks untuk Catatan).
  void _syncPad() {
    final next = _amountFocus.hasFocus
        ? FormPad.amount
        : _feeFocus.hasFocus
        ? FormPad.adminFee
        : _noteFocus.hasFocus
        ? FormPad.note
        : FormPad.collapsed;
    if (next != _pad && mounted) setState(() => _pad = next);
  }

  @override
  void dispose() {
    _shake.dispose();
    _note.dispose();
    _amountCtl.dispose();
    _feeCtl.dispose();
    for (final f in [_amountFocus, _feeFocus, _noteFocus]) {
      f.dispose();
    }
    super.dispose();
  }

  // ------------------------------------------------------------------ state machine

  /// Tap area luar / buka picker: keyboard HP terlipat.
  void _fold() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_pad != FormPad.collapsed) setState(() => _pad = FormPad.collapsed);
  }

  void _focusAmount() => _amountFocus.requestFocus();

  void _focusAdminFee() => _feeFocus.requestFocus();

  /// Menulis angka bulat Rupiah ke state + field (dipakai chip cepat dan tombol hapus).
  void _setAmount(String digits) {
    _amountEdited = true;
    _digits = digits;
    _amountCtl.value = TextEditingValue(
      text: groupThousands(digits),
      selection: TextSelection.collapsed(offset: groupThousands(digits).length),
    );
  }

  void _setFee(int rupiah) {
    _feeDigits = rupiah == 0 ? '' : '$rupiah';
    _feeCtl.value = TextEditingValue(
      text: groupThousands(_feeDigits),
      selection: TextSelection.collapsed(offset: groupThousands(_feeDigits).length),
    );
  }

  void _clear() => setState(() => _setAmount(''));

  void _addPreset(int rupiah) => setState(() {
    final sum = '${(int.tryParse(_digits) ?? 0) + rupiah}';
    if (sum.length <= 13) _setAmount(sum);
  });

  /// Warna fokus seragam ungu (`brand/primary`) untuk seluruh jenis transaksi (Keluar, Masuk, Transfer)
  /// agar konsisten dengan field teks lainnya di BMKG & Figma SCR-03.
  Color _typeColor(BmkgColors c) => c.brandPrimary;

  String get _adminFeeDigits => _feeDigits.isEmpty ? '0' : _feeDigits;

  // ------------------------------------------------------------------ derived values

  /// Saldo dompet sumber sebelum transaksi ini berlaku (jika edit, efek lama dikembalikan lebih dulu).
  int _available(Account acc) => toCents(acc.balance) - (_old?.effectOn(acc.id) ?? 0);

  /// Projected balance of the paying account after saving, in cents (null when nothing is paid out).
  int? _projected(Account? acc) {
    if (acc == null || _type == TxType.income || _digits.isEmpty) return null;
    final spend = toCents(_digits) + (_type == TxType.transfer ? toCents(_adminFeeDigits) : 0);
    return _available(acc) - spend;
  }

  /// Spending Impact (FR-003): local math on the last loaded Beranda summary, so it updates on
  /// every keypad tap. Only for money leaving Total Saldo: expenses and transfer admin fees.
  SpendingImpact? _impact(bool amountOk) {
    final summary = ref.watch(dashboardProvider).value?.summary;
    final fee = _type == TxType.transfer ? toCents(_adminFeeDigits) : 0;
    if (summary == null || !(_type == TxType.expense ? amountOk : fee > 0)) return null;
    int change(TxType t, String amount, String adminFee) => switch (t) {
      TxType.income => toCents(amount),
      TxType.expense => -toCents(amount),
      TxType.transfer => -toCents(adminFee),
    };
    final amount = _old != null && !_amountEdited ? _old.amount : _digits;
    // Editing: the old effect is already inside Aman Dipakai, so only the difference counts.
    final spend = (_old == null ? 0 : change(_old.type, _old.amount, _old.adminFee)) - change(_type, amount, _adminFeeDigits);
    return spendingImpact(spendCents: spend, freeBalance: summary.freeBalance, priorityGoal: summary.priorityGoal, monthlySurplus: summary.monthlySurplus);
  }

  /// Isi banner dampak (Figma): "Goal Laptop tetap tercapai ~Mei 2027" / "Goal Laptop mundur ke ~Jun 2027".
  String? _impactBody(SpendingImpact i) {
    final goal = switch (i.goalShift) {
      _ when i.goalName == null || i.goalMonth == null => null,
      0 => 'Goal ${i.goalName} tetap tercapai ~${i.goalMonth}',
      > 0 => 'Goal ${i.goalName} mundur ke ~${i.goalMonth}',
      _ => 'Goal ${i.goalName} maju ke ~${i.goalMonth}',
    };
    if (i.tone == ImpactTone.safe) return goal;
    return goal ?? 'Memakai dana Kantong & Goals.';
  }

  CategoryType get _categoryType => _type == TxType.income ? CategoryType.income : CategoryType.expense;

  /// Kategori yang akan disimpan: pilihan manual, atau hasil mesin otomatis dari Catatan (jatuh ke "Lainnya").
  Category? _effectiveCategory(List<Category> all) {
    if (_type == TxType.transfer) return null;
    if (_categoryManuallyPicked) return all.where((k) => k.id == _categoryId).firstOrNull;
    return autoCategoryFor(_categoryType, _note.text, all);
  }

  // ------------------------------------------------------------------ actions

  Future<void> _save({required bool amountOk, Account? account, int? projected}) async {
    setState(() => _submitted = true);
    final destinationOk = _type != TxType.transfer || (_destinationId != null && _destinationId != _accountId);
    if (_saving) return;
    if (!amountOk) {
      HapticFeedback.heavyImpact();
      _focusAmount();
      if (!MediaQuery.disableAnimationsOf(context)) _shake.forward(from: 0);
      return;
    }
    if (!destinationOk) return;
    if (account != null && projected != null && projected < 0) {
      HapticFeedback.heavyImpact();
      _focusAmount();
      if (!MediaQuery.disableAnimationsOf(context)) _shake.forward(from: 0);
      final hidden = ref.read(hideBalanceProvider);
      final available = _available(account);
      final needed = available - projected;
      String fmt(int cents) => hidden ? maskedAmount : formatRupiah(fromCents(cents));
      await showBmkgAlertSheet(
        context,
        title: 'Saldo ${account.name} tidak cukup',
        message: 'Saldo saat ini ${fmt(available)}, sedangkan transaksi ini membutuhkan ${fmt(needed)}. Kurangi nominal atau pilih dompet lain agar saldo tidak minus.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final category = _effectiveCategory(ref.read(categoriesProvider).value ?? const []);
    final draft = TxnDraft(
      type: _type,
      amount: _old != null && !_amountEdited ? _old.amount : _digits,
      accountId: _accountId!,
      destinationAccountId: _type == TxType.transfer ? _destinationId : null,
      categoryId: category?.id,
      adminFee: _type == TxType.transfer ? _adminFeeDigits : '0',
      note: _note.text,
      transactedAt: _when,
    );
    try {
      final repo = ref.read(transactionsRepositoryProvider);
      await (_old == null ? repo.create(draft) : repo.update(_old.id, draft));
      refreshAfterWrite(ref);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      // 401 is handled by the session-expired prompt; the input stays as typed either way.
      if (mounted && e.status != 401) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showBmkgConfirmSheet(
      context,
      title: 'Hapus transaksi ini?',
      message: 'Saldo dompet akan dikembalikan seperti sebelum transaksi dicatat.',
      confirmLabel: 'Hapus',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _saving = true);
    try {
      await ref.read(transactionsRepositoryProvider).delete(_old!.id);
      refreshAfterWrite(ref);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted && e.status != 401) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickWhen() async {
    _fold();
    final now = DateTime.now();
    final date = await showDatePicker(context: context, initialDate: _when.isAfter(now) ? now : _when, firstDate: DateTime(2000), lastDate: now, helpText: 'Tanggal transaksi');
    if (date == null || !mounted) return;
    setState(() => _when = DateTime(date.year, date.month, date.day, _when.hour, _when.minute));
  }

  Future<void> _pickAccount(List<Account> accounts, {required bool destination}) async {
    _fold();
    final selected = destination ? _destinationId : _accountId;
    final id = await showBmkgBottomSheet<int>(
      context,
      builder: (ctx) => BmkgSheetBody(
        title: destination ? 'Ke Dompet' : (_type == TxType.transfer ? 'Dari Dompet' : 'Pilih Dompet'),
        children: [
          for (final a in accounts)
            BmkgListRow(
              title: a.name,
              subtitle: a.isArchived ? 'Diarsipkan' : a.type.label,
              leading: BmkgIconBadge(icon: BmkgIcons.accountType(a.type.name), fg: ctx.bmkg.brandPrimary, bg: ctx.bmkg.brandSoft),
              trailing: a.id == selected ? BmkgIcon(BmkgIcons.checkCircle, role: BmkgIconRole.emphasis, color: ctx.bmkg.brandPrimary) : null,
              chevron: false,
              onTap: () => Navigator.pop(ctx, a.id),
            ),
        ],
      ),
    );
    if (id == null || !mounted) return;
    setState(() => destination ? _destinationId = id : _accountId = id);
  }

  Future<void> _pickCategory(List<Category> all) async {
    _fold();
    // "Biaya Admin" khusus biaya transfer: disembunyikan dari picker manual kecuali transaksi lama memakainya.
    final options = all.where((k) => k.type == _categoryType && !k.isArchived && (k.icon != 'admin' || k.id == _old?.categoryId) || k.id == _old?.categoryId).toList();
    final current = _effectiveCategory(all)?.id;
    final id = await showBmkgBottomSheet<int>(
      context,
      builder: (ctx) => BmkgSheetBody(
        title: 'Pilih Kategori',
        children: [
          for (final k in options)
            BmkgListRow(
              title: k.name,
              leading: BmkgIconBadge.category(ctx, k.icon),
              trailing: k.id == current ? BmkgIcon(BmkgIcons.checkCircle, role: BmkgIconRole.emphasis, color: ctx.bmkg.brandPrimary) : null,
              chevron: false,
              onTap: () => Navigator.pop(ctx, k.id),
            ),
        ],
      ),
    );
    if (id == null || !mounted) return;
    setState(() {
      _categoryId = id;
      _categoryManuallyPicked = true;
    });
  }

  Future<void> _scan() async {
    _fold();
    await openScanScreen(context);
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final accountsAsync = ref.watch(accountsProvider);
    final categoriesAsync = ref.watch(categoriesProvider);
    final Widget body;
    if (accountsAsync.value case final data? when categoriesAsync.hasValue) {
      body = _form(data.accounts, categoriesAsync.requireValue);
    } else if (accountsAsync.error ?? categoriesAsync.error case final error?) {
      body = BmkgLoadError(
        title: 'Dompet & kategori belum bisa dimuat',
        message: ApiException.from(error).message,
        onRetry: () => ref
          ..invalidate(accountsProvider)
          ..invalidate(categoriesProvider),
      );
    } else {
      body = const _FormSkeleton();
    }
    // Back with typed input asks first; Navigator.pop after save/delete bypasses this.
    final dirty = _amountEdited || _note.text.trim() != (_old?.note ?? '');
    return PopScope(
      canPop: !dirty || _saving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final discard = await showBmkgConfirmSheet(
          context,
          title: 'Buang isian?',
          message: 'Nominal dan catatan yang sudah kamu isi belum disimpan.',
          confirmLabel: 'Buang',
          cancelLabel: 'Lanjut Mengisi',
          destructive: true,
        );
        if (discard && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        backgroundColor: c.bgCanvas,
        appBar: BmkgTopBar(
          title: _old == null ? 'Catat Transaksi' : 'Ubah Transaksi',
          type: BmkgTopBarType.modal,
          actions: [
            if (_old == null) BmkgTopBarAction(icon: BmkgIcons.camera, label: 'Scan Nota', onPressed: _saving ? null : _scan),
            if (_old != null) BmkgTopBarAction(icon: BmkgIcons.trash, label: 'Hapus transaksi', onPressed: _saving ? null : _delete),
          ],
        ),
        body: body,
      ),
    );
  }

  Widget _form(List<Account> allAccounts, List<Category> allCategories) {
    final c = context.bmkg;
    // Archived items stay selectable only when this transaction already uses them.
    bool keep(int id) => id == _old?.accountId || id == _old?.destinationAccountId;
    final accounts = allAccounts.where((a) => !a.isArchived || keep(a.id)).toList();
    if (!accounts.any((a) => !a.isArchived)) {
      return BmkgEmptyState(
        icon: BmkgIcons.wallet,
        title: 'Tambah dompet dulu',
        message: 'Transaksi dicatat pada dompet sumber dana. Tambahkan minimal 1 dompet aktif untuk mulai mencatat.',
        actionLabel: 'Tambah Dompet',
        onAction: () => showAccountSheet(context),
      );
    }
    final active = accounts.where((a) => !a.isArchived).toList();
    _accountId ??= _old?.accountId ?? (active.any((a) => a.id == widget.lastAccountId) ? widget.lastAccountId : active.first.id);
    final account = accounts.where((a) => a.id == _accountId).firstOrNull;
    final destination = accounts.where((a) => a.id == _destinationId).firstOrNull;
    final category = _effectiveCategory(allCategories);

    final isTransfer = _type == TxType.transfer;
    final hidden = ref.watch(hideBalanceProvider);
    final availableCents = account == null ? 0 : _available(account);
    final projected = _projected(account);
    final goesNegative = projected != null && projected < 0;
    final amountOk = _digits.isNotEmpty && toCents(_digits) > 0;
    final error = _error;
    final impact = _impact(amountOk);
    final overFree = impact?.tone == ImpactTone.overFree;
    String amt(int cents) => hidden ? maskedAmount : formatRupiah(fromCents(cents));
    final submitLabel = !goesNegative && overFree ? 'Tetap Simpan' : (isTransfer ? 'Simpan Transfer' : 'Simpan');
    final destinationError = _submitted && isTransfer ? (_destinationId == null ? 'Pilih dompet tujuan.' : (_destinationId == _accountId ? 'Harus beda dari dompet asal.' : null)) : null;

    return Column(
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _fold,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  BmkgSegmentControl<TxType>(
                    segments: const [
                      BmkgSegment(value: TxType.expense, label: 'Keluar'),
                      BmkgSegment(value: TxType.income, label: 'Masuk'),
                      BmkgSegment(value: TxType.transfer, label: 'Transfer'),
                    ],
                    selected: _type,
                    onChanged: (t) {
                      if (_saving) return;
                      setState(() {
                        _type = t;
                        _categoryManuallyPicked = _old != null && _old.type == t && t != TxType.transfer;
                        _categoryId = _categoryManuallyPicked ? _old!.categoryId : null;
                        _destinationId ??= active.where((a) => a.id != _accountId).firstOrNull?.id;
                        if (_pad == FormPad.adminFee && t != TxType.transfer) _focusAmount();
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  _heroAmount(c, isTransfer, amountOk, goesNegative: goesNegative),
                  // Deviasi sadar dari Figma (hanya getar + border): pesan teks dipertahankan untuk aksesibilitas.
                  if (_submitted && !amountOk) BmkgFieldError('Masukkan nominal lebih dari 0.'),
                  // Preset tepat di bawah Nominal (tinggi 48 = area sentuh chip 36), tetap tampil saat keyboard Catatan terbuka.
                  // Transfer tidak memakainya (Figma): chip biaya admin ada di bawah baris Biaya Admin.
                  AnimatedSize(
                    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: isTransfer ? const SizedBox.shrink() : Padding(padding: const EdgeInsets.only(top: 6), child: _presets(c)),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    BmkgCallout(
                      tone: BmkgTone.error,
                      title: error.title ?? (error.isNetwork ? 'Server tidak terjangkau' : 'Gagal menyimpan transaksi'),
                      message: '${error.message} Isianmu tetap tersimpan di form ini.',
                      actionLabel: error.isRetryable ? 'Coba Lagi' : null,
                      onAction: () => _save(amountOk: amountOk, account: account, projected: projected),
                    ),
                  ],
                  // One callout, most severe first: insufficient balance > past Aman Dipakai > safe.
                  if (goesNegative) ...[
                    const SizedBox(height: 12),
                    BmkgCallout(
                      tone: BmkgTone.error,
                      title: 'Saldo ${account!.name} tidak cukup (kurang ${amt(-projected)})',
                      message: 'Saldo saat ini ${amt(availableCents)}. Kurangi nominal atau pilih dompet lain agar saldo tidak minus.',
                    ),
                  ] else if (impact != null) ...[
                    const SizedBox(height: 12),
                    BmkgCallout(
                      tone: overFree ? BmkgTone.warning : BmkgTone.success,
                      title: overFree ? 'Melebihi Aman Dipakai ${amt(-impact.freeAfterCents)}' : 'Sisa Aman Dipakai ${amt(impact.freeAfterCents)}',
                      message: _impactBody(impact) ?? '',
                    ),
                  ],
                  const SizedBox(height: 12),
                  // Transfer: Dari/Ke dengan SwapBadge 28 di tengah celah (Figma); selain itu Kategori/Dompet.
                  Stack(
                    alignment: Alignment.topCenter,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: isTransfer
                                ? BmkgSelectorCard(label: 'Dari', value: account?.name ?? 'Pilih', onTap: _saving ? null : () => _pickAccount(accounts, destination: false))
                                : BmkgSelectorCard(
                                    label: 'Kategori',
                                    value: category?.name ?? 'Lainnya',
                                    auto: !_categoryManuallyPicked && category != null,
                                    leading: category == null ? null : BmkgIconBadge.category(context, category.icon, size: 20),
                                    onTap: _saving ? null : () => _pickCategory(allCategories),
                                  ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: isTransfer
                                ? BmkgSelectorCard(label: 'Ke', value: destination?.name ?? 'Pilih', onTap: _saving ? null : () => _pickAccount(accounts, destination: true))
                                : BmkgSelectorCard(label: 'Dompet', value: account?.name ?? 'Pilih', onTap: _saving ? null : () => _pickAccount(accounts, destination: false)),
                          ),
                        ],
                      ),
                      if (isTransfer) Positioned(top: 4, child: _swapBadge(c)),
                    ],
                  ),
                  if (destinationError != null) BmkgFieldError(destinationError),
                  AnimatedSize(
                    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: isTransfer
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [const SizedBox(height: 12), _adminFeeBox(c), const SizedBox(height: 6), _feePresets(c)],
                          )
                        : const SizedBox.shrink(),
                  ),
                  SizedBox(height: isTransfer ? 6 : 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: _noteField(c)),
                      const SizedBox(width: 8),
                      BmkgDatePill(label: datePillLabel(_when), onTap: _saving ? null : _pickWhen),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        // Tanpa latar: Simpan melayang di atas keyboard (Scaffold menyusutkan body), dengan jarak 12 ke keyboard.
        BmkgActionBar(
          child: BmkgButton(label: submitLabel, loading: _saving, loadingLabel: 'Menyimpan…', onPressed: () => _save(amountOk: amountOk, account: account, projected: projected)),
        ),
      ],
    );
  }

  Widget _heroAmount(BmkgColors c, bool isTransfer, bool amountOk, {bool goesNegative = false}) {
    final active = _pad == FormPad.amount;
    final invalid = (_submitted && !amountOk) || goesNegative;
    final label = isTransfer ? 'Nominal transfer' : 'Nominal';
    return AnimatedBuilder(
      animation: _shake,
      builder: (_, child) => Transform.translate(offset: Offset(math.sin(_shake.value * math.pi * 6) * 8 * (1 - _shake.value), 0), child: child),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _focusAmount,
        // Figma HeroAmount: 328x64, r16, border 2px warna jenis, "Rp" 15/22, nominal 32/40, kursor 2x32, tanpa caption "Nominal".
        child: Container(
          height: 64,
          padding: const EdgeInsets.only(left: 16, right: 8),
          decoration: BoxDecoration(
            color: c.bgSurface,
            borderRadius: BorderRadius.circular(BmkgRadius.r16),
            border: Border.all(color: invalid ? c.expenseFg : (active ? _typeColor(c) : c.borderSubtle), width: active || invalid ? 2 : 1),
          ),
          child: Row(
            children: [
              ExcludeSemantics(child: Text('Rp', style: BmkgText.headingSection(c.textSecondary).copyWith(fontWeight: FontWeight.w400))),
              const SizedBox(width: 6),
              Expanded(
                child: Semantics(
                  label: label,
                  textField: true,
                  child: TextField(
                    key: const ValueKey('amount-field'),
                    controller: _amountCtl,
                    focusNode: _amountFocus,
                    autofocus: true,
                    enabled: !_saving,
                    keyboardType: TextInputType.number, // angka saja: keyboard numerik HP, beda dari keyboard teks Catatan
                    textInputAction: TextInputAction.done,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, ThousandsFormatter()],
                    style: BmkgText.amountHero(c.textPrimary),
                    cursorColor: _typeColor(c),
                    cursorWidth: 2,
                    cursorHeight: 32,
                    onChanged: (v) => setState(() {
                      _amountEdited = true;
                      _digits = v.replaceAll('.', '');
                    }),
                    onSubmitted: (_) => _fold(),
                    decoration: bmkgBareInputDecoration('0', BmkgText.amountHero(c.textMuted)),
                  ),
                ),
              ),
              if (_digits.isNotEmpty)
                Semantics(
                  button: true,
                  label: 'Hapus nominal',
                  excludeSemantics: true,
                  onTap: _saving ? null : _clear,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _saving ? null : _clear,
                    child: SizedBox.square(
                      dimension: BmkgSpace.tap,
                      child: Center(
                        child: Container(
                          width: 40,
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: c.bgSubtle, borderRadius: BorderRadius.circular(BmkgRadius.r12)),
                          child: BmkgIcon(BmkgIcons.closeCircle, size: 20, color: c.textSecondary),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _adminFeeBox(BmkgColors c) {
    final active = _pad == FormPad.adminFee;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _focusAdminFee,
      child: Container(
        height: BmkgSpace.tap,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: c.bgSurface,
          borderRadius: BorderRadius.circular(BmkgRadius.r12),
          border: Border.all(color: active ? _typeColor(c) : c.borderSubtle, width: active ? 2 : 1),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text('Biaya admin (opsional)', maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.body(c.textSecondary)),
            ),
            SizedBox(
              width: 132,
              child: Semantics(
                label: 'Biaya admin',
                textField: true,
                child: TextField(
                  key: const ValueKey('fee-field'),
                  controller: _feeCtl,
                  focusNode: _feeFocus,
                  enabled: !_saving,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  textAlign: TextAlign.end,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, ThousandsFormatter()],
                  style: BmkgText.bodyStrong(c.textPrimary, true),
                  cursorColor: _typeColor(c),
                  onChanged: (v) => setState(() => _feeDigits = v.replaceAll('.', '')),
                  onSubmitted: (_) => _fold(),
                  decoration: bmkgBareInputDecoration('Gratis', BmkgText.bodyStrong(c.textMuted, true)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Chip cepat nominal `+10rb ...` (menambah ke nominal) tepat di bawah field Nominal.
  Widget _presets(BmkgColors c) => _chipRow([for (final (label, value) in [('+10rb', 10000), ('+20rb', 20000), ('+50rb', 50000), ('+100rb', 100000)]) (label, () => _addPreset(value))]);

  /// Chip biaya admin Transfer `Gratis 2.500 6.500` (mengisi, bukan menambah) di bawah baris Biaya Admin.
  Widget _feePresets(BmkgColors c) => _chipRow([for (final (label, value) in [('Gratis', 0), ('2.500', 2500), ('6.500', 6500)]) (label, () => setState(() => _setFee(value)))]);

  Widget _chipRow(List<(String, VoidCallback)> chips) => SizedBox(
    height: BmkgSpace.tap,
    child: ListView(
      scrollDirection: Axis.horizontal,
      children: [
        for (final (label, onTap) in chips) ...[BmkgPillChip(label: label, onTap: _saving ? null : onTap), const SizedBox(width: 8)],
      ],
    ),
  );

  /// SwapBadge 28 di tengah celah Dari/Ke: menukar dompet asal dan tujuan (area sentuh 44).
  Widget _swapBadge(BmkgColors c) {
    void swap() => setState(() {
      final from = _accountId;
      _accountId = _destinationId ?? from;
      _destinationId = from;
    });
    return Semantics(
      button: true,
      label: 'Tukar dompet asal dan tujuan',
      excludeSemantics: true,
      onTap: _saving || _destinationId == null ? null : swap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _saving || _destinationId == null ? null : swap,
        child: SizedBox.square(
          dimension: 44,
          child: Center(
            child: Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: c.bgSurface, shape: BoxShape.circle, border: Border.all(color: c.borderSubtle)),
              child: BmkgIcon(BmkgIcons.transfer, size: 16, color: c.textSecondary),
            ),
          ),
        ),
      ),
    );
  }

  Widget _noteField(BmkgColors c) {
    OutlineInputBorder border(Color color, [double w = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(BmkgRadius.r12),
      borderSide: BorderSide(color: color, width: w),
    );
    return Semantics(
      label: 'Catatan',
      child: TextField(
        key: const ValueKey('note-field'),
        controller: _note,
        focusNode: _noteFocus,
        enabled: !_saving,
        minLines: 1,
        maxLines: _noteFocus.hasFocus ? 2 : 1,
        maxLength: 255,
        textInputAction: TextInputAction.done,
        textCapitalization: TextCapitalization.sentences,
        style: BmkgText.body(c.textPrimary),
        cursorColor: _typeColor(c),
        // Mengetik Catatan menjalankan mesin otomatis (selama kategori belum dipilih manual) dan menjaga guard "buang isian".
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _fold(),
        decoration: InputDecoration(
          hintText: switch (_type) {
            TxType.expense => 'Contoh: Kopi susu + roti bakar',
            TxType.income => 'Contoh: Gaji bulan Desember',
            TxType.transfer => 'Contoh: Pindah ke tabungan',
          },
          hintStyle: BmkgText.body(c.textMuted),
          counterText: '',
          isDense: true,
          filled: true,
          fillColor: c.bgSurface,
          // Tinggi 48 sejajar BmkgDatePill (Figma NoteField); fokus = border 2px ungu brand/primary.
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          border: border(c.borderSubtle),
          enabledBorder: border(c.borderSubtle),
          focusedBorder: border(_typeColor(c), 2),
        ),
      ),
    );
  }
}

/// Placeholder bentuk-asli saat dompet & kategori dimuat: segmen, nominal, dua selektor, catatan (jarak 12 seperti form).
class _FormSkeleton extends StatelessWidget {
  const _FormSkeleton();

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: 'Memuat',
    child: const Padding(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BmkgSkeleton(height: 48, radius: BmkgRadius.r16),
          SizedBox(height: 12),
          BmkgSkeleton(height: 64, radius: BmkgRadius.r16),
          SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: BmkgSkeleton(height: 52)),
              SizedBox(width: 8),
              Expanded(child: BmkgSkeleton(height: 52)),
            ],
          ),
          SizedBox(height: 12),
          BmkgSkeleton(height: 52),
        ],
      ),
    ),
  );
}

/// "Hari ini" / "Kemarin" / "4 Des" (dengan tahun bila bukan tahun ini) untuk pil tanggal 48dp.
String datePillLabel(DateTime t, {DateTime? now}) {
  final today = DateUtils.dateOnly(now ?? DateTime.now());
  return switch (today.difference(DateUtils.dateOnly(t)).inDays) {
    0 => 'Hari ini',
    1 => 'Kemarin',
    _ => t.year == today.year ? '${t.day} ${monthsShort[t.month - 1]}' : '${t.day} ${monthsShort[t.month - 1]} ${t.year}',
  };
}

/// "Hari ini, 12.30" / "Kemarin, 08.05" / "28 Nov 2026, 19.00".
String formatWhen(DateTime t, {DateTime? now}) {
  final today = DateUtils.dateOnly(now ?? DateTime.now());
  final day = DateUtils.dateOnly(t);
  final hm = '${t.hour.toString().padLeft(2, '0')}.${t.minute.toString().padLeft(2, '0')}';
  final date = switch (today.difference(day).inDays) {
    0 => 'Hari ini',
    1 => 'Kemarin',
    _ => '${t.day} ${monthsShort[t.month - 1]} ${t.year}',
  };
  return '$date, $hm';
}
