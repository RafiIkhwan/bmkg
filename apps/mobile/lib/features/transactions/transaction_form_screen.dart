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
import '../pockets/pockets_repository.dart';
import '../pockets/pocket_logic.dart' show categoryForPocket;
import '../pockets/spending_impact.dart';
import '../scan/scan_screen.dart';
import 'transactions_repository.dart';

/// Opens SCR-03. Pass [editing] to change an existing transaction. New entries are Expense/Income only;
/// [initialType] transfer on a new entry falls back to Expense.
/// Resolves to true when saved or deleted.
Future<bool?> openTransactionForm(BuildContext context, {Txn? editing, int? lastAccountId, TxType? initialType, int? presetPocketId, int? presetAccountId}) =>
    Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => TransactionFormScreen(
          editing: editing,
          lastAccountId: lastAccountId,
          initialType: initialType,
          presetPocketId: presetPocketId,
          presetAccountId: presetAccountId,
        ),
      ),
    );

/// Sweep C5: state-conflict codes that refresh pocket/account data behind the open form.
const _conflictCodes = {
  'POCKET_INACTIVE',
  'INVALID_POCKET',
  'INSUFFICIENT_BALANCE',
  'ALLOCATION_CONFLICT',
  'EXCEEDS_ACCOUNT_FREE_BALANCE',
  'EXCEEDS_POCKET',
  'GOAL_LOCKED',
  'ACCOUNT_HAS_ALLOCATIONS',
};

/// Sweep C3: server error text renders masked while Hide Balance is on.
String _maskedError(bool hidden, String message) => hidden ? maskRupiahIn(message) : message;

/// Keypad/keyboard state for `SCR-03`. Only one is active at a time; `collapsed` means both are dismissed.
enum FormPad { amount, adminFee, note, collapsed }

/// SCR-03 · Quick-Add & Edit Transaction Form (Expense / Income; Transfer only when editing a legacy transfer).
class TransactionFormScreen extends ConsumerStatefulWidget {
  const TransactionFormScreen({super.key, this.editing, this.lastAccountId, this.initialType, this.presetPocketId, this.presetAccountId});
  final Txn? editing;

  /// Use preset: pocket + wallet preselected on the Expense tab.
  final int? presetPocketId;
  final int? presetAccountId;

  /// Preset for the account field: the account of the user's latest transaction.
  final int? lastAccountId;
  final TxType? initialType;

  @override
  ConsumerState<TransactionFormScreen> createState() => _TransactionFormScreenState();
}

class _TransactionFormScreenState extends ConsumerState<TransactionFormScreen> with SingleTickerProviderStateMixin {
  late final Txn? _old = widget.editing;
  late TxType _type = _old?.type ?? (widget.initialType == TxType.transfer ? TxType.expense : widget.initialType) ?? TxType.expense;
  // Whole Rupiah typed on the keypad. An untouched edit sends the stored amount so cents survive.
  late String _digits = _old == null ? '' : _old.amount.split('.').first;
  late String _feeDigits = _old == null || toCents(_old.adminFee) == 0 ? '' : _old.adminFee.split('.').first;
  late final _amountCtl = TextEditingController(text: groupThousands(_digits));
  late final _feeCtl = TextEditingController(text: groupThousands(_feeDigits));
  final _amountFocus = FocusNode();
  final _feeFocus = FocusNode();
  bool _amountEdited = false;
  int? _accountId;

  /// Selected allocation source; null = Free Balance.
  late int? _pocketId = widget.presetPocketId ?? (_old?.type == TxType.expense ? _old?.pocketId : null);
  late final int? _initialPocketId = _pocketId;
  bool _presetChecked = false;
  List<Pocket>? _pocketsCache;
  bool _pocketsLoaded = false;

  /// Exact amount override from "Habiskan Semua", including cents.
  String? _exactAmount;
  late int? _destinationId = _old?.destinationAccountId;

  /// Manual choice (or legacy transaction category). While [_categoryManuallyPicked] is false, the category is derived from
  /// the note by the auto-categorizer so guesses never overwrite user choices.
  late int? _categoryId = _old?.type == TxType.transfer ? null : _old?.categoryId;
  late bool _categoryManuallyPicked = _old != null && _old.type != TxType.transfer;
  late final _note = TextEditingController(text: _old?.note ?? '');
  final _noteFocus = FocusNode();
  late DateTime _when = _old?.transactedAt ?? DateTime.now();
  FormPad _pad = FormPad.amount;
  bool _saving = false;
  bool _deleting = false;
  bool _saveBusy = false;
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

  /// Native OS keyboard: the focused field determines keyboard type (numeric for amount/admin fee, text for Note).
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

  /// Tap outside / open picker: dismiss the OS keyboard.
  void _fold() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_pad != FormPad.collapsed) setState(() => _pad = FormPad.collapsed);
  }

  void _focusAmount() => _amountFocus.requestFocus();

  void _focusAdminFee() => _feeFocus.requestFocus();

  /// Writes whole Rupiah digits into state + controller (used by quick chips and clear button).
  void _setAmount(String digits) {
    _amountEdited = true;
    _digits = digits;
    _amountCtl.value = TextEditingValue(
      text: groupThousands(digits),
      selection: TextSelection.collapsed(offset: groupThousands(digits).length),
    );
  }

  int get _amountCents => _exactAmount != null ? toCents(_exactAmount!) : (_digits.isEmpty ? 0 : toCents(_digits));
  String get _amountString => _exactAmount ?? (_old != null && !_amountEdited ? _old.amount : _digits);

  void _setFee(int rupiah) {
    _feeDigits = rupiah == 0 ? '' : '$rupiah';
    _feeCtl.value = TextEditingValue(
      text: groupThousands(_feeDigits),
      selection: TextSelection.collapsed(offset: groupThousands(_feeDigits).length),
    );
  }

  void _clear() => setState(() {
    _exactAmount = null;
    _setAmount('');
  });

  void _addPreset(int rupiah) => setState(() {
    _exactAmount = null;
    final sum = '${(int.tryParse(_digits) ?? 0) + rupiah}';
    if (sum.length <= 13) _setAmount(sum);
  });

  /// Habiskan Semua: exact allocation incl. cents; manual typing or another chip cancels it.
  void _useAll(int effectiveCents) => setState(() {
    _amountEdited = true;
    _exactAmount = fromCents(effectiveCents);
    _digits = '${effectiveCents ~/ 100}';
    final cents = effectiveCents % 100;
    final text = '${groupThousands(_digits)}${cents == 0 ? '' : ',${cents.toString().padLeft(2, '0')}'}';
    _amountCtl.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  });

  /// Uniform purple focus color (`brand/primary`) across all transaction types (Expense, Income, Transfer)
  /// to stay consistent with other text fields in BMKG & Figma SCR-03.
  Color _typeColor(BmkgColors c) => c.brandPrimary;

  String get _adminFeeDigits => _feeDigits.isEmpty ? '0' : _feeDigits;

  // ------------------------------------------------------------------ Allocation Source

  bool get _isAdjustment => _old?.source == TxSource.adjustment;

  Pocket? _pocketById(int? id) => id == null ? null : _pocketsCache?.where((p) => p.id == id).firstOrNull;

  /// Allocation available to this form: current row plus the old deduction returned on edit.
  int _effectiveAllocCents(Pocket pocket, int? accountId) {
    if (accountId == null) return 0;
    var cents = toCents(pocket.allocationFor(accountId));
    if (_old != null && _old.pocketId == pocket.id && _old.accountId == accountId) cents += toCents(_old.pocketDeductionAmount);
    return cents;
  }

  /// Eligible pockets hold money on the account. For the edited transaction's own pocket on its
  /// original account the effective allocation counts: a "Habiskan Semua" expense
  /// drained the current row to 0, but the old deduction is returned before re-deducting, so the
  /// pocket stays eligible while it is a regular active pocket. Other pockets/accounts still
  /// need a current allocation above 0; completed/archived/goal pockets are never eligible.
  bool _isEligible(Pocket pocket, int? accountId) =>
      pocket.kind == PocketKind.pocket && pocket.status == PocketStatus.active && accountId != null && _effectiveAllocCents(pocket, accountId) > 0;

  /// Cash-out edit: pocket locked (or gone) -> read-only source, pocketId omitted from draft.
  bool get _readOnlySource {
    if (_old?.pocketId == null || !_pocketsLoaded) return false;
    final pocket = _pocketById(_old!.pocketId);
    return pocket == null || pocket.isLocked;
  }

  bool get _pocketUnverified => _pocketId != null && !_pocketsLoaded && _type == TxType.expense && !_isAdjustment;

  int get _deductCents {
    if (_type != TxType.expense || _pocketId == null) return 0;
    final pocket = _pocketById(_pocketId);
    if (pocket == null) return 0;
    return math.min(_amountCents, _effectiveAllocCents(pocket, _accountId));
  }

  /// Editing with a now-ineligible pocket: only note/category/date edits may keep it.
  bool get _ineligibleBlock {
    final old = _old;
    if (old == null || _pocketId == null || _pocketId != old.pocketId || !_pocketsLoaded || _readOnlySource) return false;
    final pocket = _pocketById(_pocketId);
    if (pocket == null || _isEligible(pocket, _accountId)) return false;
    return _type != old.type || _accountId != old.accountId || _amountCents != toCents(old.amount);
  }

  // ------------------------------------------------------------------ derived values

  /// Source wallet balance before this transaction applies (on edit, the old effect is reversed first).
  int _available(Account acc) => toCents(acc.balance) - (_old?.effectOn(acc.id) ?? 0);

  /// Projected balance of the paying account after saving, in cents (null when nothing is paid out).
  int? _projected(Account? acc) {
    if (acc == null || _type == TxType.income || _amountCents <= 0) return null;
    final spend = _amountCents + (_type == TxType.transfer ? toCents(_adminFeeDigits) : 0);
    return _available(acc) - spend;
  }

  /// Spending Impact (FR-003): local math on the last loaded Beranda summary, so it updates on
  /// every keypad tap. Only for money leaving Total Saldo: expenses and transfer admin fees.
  SpendingImpact? _impact(bool amountOk) {
    final summary = ref.watch(dashboardProvider).value?.summary;
    final fee = _type == TxType.transfer ? toCents(_adminFeeDigits) : 0;
    if (summary == null || !(_type == TxType.expense ? amountOk : fee > 0)) return null;
    // Free-balance change: pocket-covered part does not touch Free Balance.
    int freeChange(TxType t, int amountCents, int feeCents, int deductCents) => switch (t) {
      TxType.income => amountCents,
      TxType.expense => -(amountCents - deductCents),
      TxType.transfer => -feeCents,
    };
    final oldChange = _old == null
        ? 0
        : freeChange(_old.type, toCents(_old.amount), toCents(_old.adminFee), _old.type == TxType.expense ? toCents(_old.pocketDeductionAmount) : 0);
    final spend = oldChange - freeChange(_type, _amountCents, fee, _deductCents);
    return spendingImpact(spendCents: spend, freeBalance: summary.freeBalance, priorityGoal: summary.priorityGoal, monthlySurplus: summary.monthlySurplus);
  }

  /// Impact banner body (Figma): "Goal Laptop tetap tercapai ~Mei 2027" / "Goal Laptop mundur ke ~Jun 2027".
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

  /// An explicit choice wins; otherwise the selected pocket supplies the category.
  Category? _effectiveCategory(List<Category> all) {
    if (_type == TxType.transfer) return null;
    if (_categoryManuallyPicked) return all.where((k) => k.id == _categoryId).firstOrNull;
    final pocket = _type == TxType.expense ? _pocketById(_pocketId) : null;
    return pocket == null ? autoCategoryFor(_categoryType, _note.text, all) : categoryForPocket(pocket.name, all);
  }

  // ------------------------------------------------------------------ actions

  Future<void> _save({required bool amountOk, Account? account, int? projected}) async {
    // Direct sibling of C7-ii: a double-tap cannot stack the insufficient-balance sheet
    // or send two saves while validation/alerts are still running.
    if (_saveBusy) return;
    _saveBusy = true;
    try {
      await _saveInner(amountOk: amountOk, account: account, projected: projected);
    } finally {
      _saveBusy = false;
    }
  }

  Future<void> _saveInner({required bool amountOk, Account? account, int? projected}) async {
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
    if (_pocketUnverified || _ineligibleBlock) {
      HapticFeedback.heavyImpact();
      showBmkgToast(
        context,
        message: _ineligibleBlock
            ? 'Kantong ini sudah tidak aktif. Pilih Saldo Bebas atau kantong aktif lain untuk mengubah nominal atau dompet.'
            : 'Kantong belum bisa dimuat. Coba lagi sebentar lagi.',
        tone: BmkgTone.error,
      );
      return;
    }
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
        message:
            'Saldo saat ini ${fmt(available)}, sedangkan transaksi ini membutuhkan ${fmt(needed)}. Kurangi nominal atau pilih dompet lain agar saldo tidak minus.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final category = _effectiveCategory(ref.read(categoriesProvider).value ?? const []);
    final omitPocket = _isAdjustment || _readOnlySource;
    final draft = TxnDraft(
      type: _type,
      amount: _amountString,
      accountId: _accountId!,
      destinationAccountId: _type == TxType.transfer ? _destinationId : null,
      categoryId: category?.id,
      adminFee: _type == TxType.transfer ? _adminFeeDigits : '0',
      note: _note.text,
      transactedAt: _when,
      pocketId: _type == TxType.expense ? _pocketId : null,
      includePocketId: !omitPocket,
    );
    try {
      final repo = ref.read(transactionsRepositoryProvider);
      await (_old == null ? repo.create(draft) : repo.update(_old.id, draft));
      refreshAfterWrite(ref);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      // Sweep C5: a state conflict refreshes pockets/accounts behind the still-open form
      // so the next attempt sees current limits; network/validation errors do not.
      if (_conflictCodes.contains(e.code)) refreshAfterWrite(ref);
      // 401 is handled by the session-expired prompt; the input stays as typed either way.
      if (mounted && e.status != 401) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    // Sweep C7-ii: guard from the first tap, before the confirmation sheet opens.
    if (_deleting || _saving) return;
    _deleting = true;
    if (mounted) setState(() {});
    try {
      await _deleteInner();
    } finally {
      _deleting = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _deleteInner() async {
    final hidden = ref.read(hideBalanceProvider);
    final old = _old!;
    final pocket = _pocketById(old.pocketId);
    final deduction = toCents(old.pocketDeductionAmount);
    final returnsToPocket = deduction > 0 && pocket != null && pocket.kind == PocketKind.pocket && !pocket.isLocked && pocket.status != PocketStatus.archived;
    final message = deduction <= 0
        ? 'Saldo dompet akan dikembalikan seperti sebelum transaksi dicatat.'
        : returnsToPocket
        ? 'Saldo dompet dikembalikan dan ${hidden ? maskedAmount : formatRupiah(old.pocketDeductionAmount)} kembali ke kantong ${pocket.name}.'
        : 'Saldo dompet dikembalikan sebagai saldo bebas. Kantong terkait tidak diisi lagi.';
    final ok = await showBmkgConfirmSheet(context, title: 'Hapus transaksi ini?', message: message, confirmLabel: 'Hapus', destructive: true);
    if (!ok || !mounted) return;
    setState(() => _saving = true);
    try {
      await ref.read(transactionsRepositoryProvider).delete(old.id);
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
    final date = await showDatePicker(
      context: context,
      initialDate: _when.isAfter(now) ? now : _when,
      firstDate: DateTime(2000),
      lastDate: now,
      helpText: 'Tanggal transaksi',
    );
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
    if (destination) {
      setState(() => _destinationId = id);
      return;
    }
    final pocket = _pocketById(_pocketId);
    final keepPocket =
        pocket == null ||
        _isEligible(pocket, id) ||
        (_old != null && _pocketId == _old.pocketId && id == _old.accountId && _effectiveAllocCents(pocket, id) > 0);
    setState(() {
      _accountId = id;
      if (!keepPocket) {
        _pocketId = null;
        _exactAmount = null;
      }
    });
    if (!keepPocket) {
      final accountName = accounts.where((a) => a.id == id).firstOrNull?.name ?? 'dompet itu';
      showBmkgToast(context, message: 'Kantong ${pocket.name} tidak menyimpan saldo di $accountName. Sumber alokasi kembali ke Saldo Bebas.');
    }
  }

  Future<void> _pickSource(Account account) async {
    _fold();
    final hidden = ref.read(hideBalanceProvider);
    String rp(String v) => hidden ? maskedAmount : formatRupiah(v);
    final pockets = _pocketsCache ?? const <Pocket>[];
    final pocketsAsync = ref.read(pocketsProvider);
    final pocketsError = !pocketsAsync.hasValue && pocketsAsync.hasError ? pocketsAsync.error : null;
    final eligible = pockets.where((p) => _isEligible(p, account.id)).toList();
    final current = _pocketById(_pocketId);
    final currentIneligible = current != null && !eligible.any((p) => p.id == current.id) && _old != null && _pocketId == _old.pocketId;
    var freeCents = toCents(account.unallocatedAmount);
    if (_old != null && _old.type == TxType.expense && _old.accountId == account.id) {
      freeCents += toCents(_old.amount) - toCents(_old.pocketDeductionAmount);
    }
    // -1 sentinel = Saldo Bebas (pocket ids are positive).
    final picked = await showBmkgBottomSheet<int>(
      context,
      builder: (ctx) => BmkgSheetBody(
        title: 'Sumber Alokasi',
        children: [
          if (pocketsError != null) ...[
            BmkgCallout(
              tone: BmkgTone.warning,
              title: 'Kantong belum bisa dimuat',
              message: _maskedError(hidden, ApiException.from(pocketsError).message),
              actionLabel: 'Coba Lagi',
              onAction: () {
                ref.invalidate(pocketsProvider);
                Navigator.pop(ctx);
              },
            ),
            const SizedBox(height: 12),
          ],
          BmkgListRow(
            title: 'Saldo Bebas',
            subtitle: 'Saldo bebas ${account.name}: ${rp(fromCents(freeCents))}',
            leading: const _SourceIcon(BmkgIcons.wallet),
            trailing: _pocketId == null ? BmkgIcon(BmkgIcons.checkCircle, role: BmkgIconRole.emphasis, color: ctx.bmkg.brandPrimary) : null,
            chevron: false,
            onTap: () => Navigator.pop(ctx, -1),
          ),
          if (currentIneligible)
            BmkgListRow(
              title: current.name,
              subtitle:
                  'Tersimpan di ${account.name}: ${rp(fromCents(_effectiveAllocCents(current, account.id)))} · ${current.isGoal ? 'Goal' : switch (current.status) {
                          PocketStatus.active => 'Aktif',
                          PocketStatus.completed => 'Selesai',
                          PocketStatus.archived => 'Diarsipkan',
                        }}',
              leading: const _SourceIcon(BmkgIcons.moneyBag),
              trailing: BmkgIcon(BmkgIcons.checkCircle, role: BmkgIconRole.emphasis, color: ctx.bmkg.brandPrimary),
              chevron: false,
              onTap: () => Navigator.pop(ctx, current.id),
            ),
          for (final pocket in eligible)
            BmkgListRow(
              title: pocket.name,
              subtitle: 'Tersimpan di ${account.name}: ${rp(fromCents(_effectiveAllocCents(pocket, account.id)))}',
              leading: const _SourceIcon(BmkgIcons.moneyBag),
              trailing: pocket.id == _pocketId ? BmkgIcon(BmkgIcons.checkCircle, role: BmkgIconRole.emphasis, color: ctx.bmkg.brandPrimary) : null,
              chevron: false,
              onTap: () => Navigator.pop(ctx, pocket.id),
            ),
          if (eligible.isEmpty && !currentIneligible && pocketsError == null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Tidak ada kantong aktif yang menyimpan saldo di dompet ini.', style: BmkgText.body(ctx.bmkg.textSecondary)),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      final next = picked == -1 ? null : picked;
      if (next != _pocketId) {
        _categoryManuallyPicked = false;
        _categoryId = null;
      }
      _pocketId = next;
      _exactAmount = null;
    });
  }

  Future<void> _pickCategory(List<Category> all) async {
    _fold();
    // "Biaya Admin" is reserved for transfer fees: hidden from manual picker unless a legacy transaction uses it.
    final options = all
        .where((k) => k.type == _categoryType && !k.isArchived && (k.icon != 'admin' || k.id == _old?.categoryId) || k.id == _old?.categoryId)
        .toList();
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
    final hidden = ref.watch(hideBalanceProvider);
    final accountsAsync = ref.watch(accountsProvider);
    final categoriesAsync = ref.watch(categoriesProvider);
    final Widget body;
    if (accountsAsync.value case final data? when categoriesAsync.hasValue) {
      body = _form(data.accounts, categoriesAsync.requireValue);
    } else if (accountsAsync.error ?? categoriesAsync.error case final error?) {
      body = BmkgLoadError(
        title: 'Dompet & kategori belum bisa dimuat',
        message: _maskedError(hidden, ApiException.from(error).message),
        onRetry: () => ref
          ..invalidate(accountsProvider)
          ..invalidate(categoriesProvider),
      );
    } else {
      body = const _FormSkeleton();
    }
    // Back with typed input asks first; Navigator.pop after save/delete bypasses this.
    final dirty = _amountEdited || _pocketId != _initialPocketId || _note.text.trim() != (_old?.note ?? '');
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
            if (_old != null) BmkgTopBarAction(icon: BmkgIcons.trash, label: 'Hapus transaksi', onPressed: _saving || _deleting ? null : _delete),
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
    _accountId ??=
        _old?.accountId ??
        (active.any((a) => a.id == widget.presetAccountId)
            ? widget.presetAccountId
            : (active.any((a) => a.id == widget.lastAccountId) ? widget.lastAccountId : active.first.id));
    final pocketsAsync = ref.watch(pocketsProvider);
    _pocketsLoaded = pocketsAsync.hasValue;
    if (pocketsAsync.hasValue) _pocketsCache = pocketsAsync.requireValue.pockets;
    // Stale Use preset: fall back to Free Balance with an explanation.
    if (!_presetChecked && widget.presetPocketId != null && _pocketsLoaded) {
      _presetChecked = true;
      final preset = _pocketById(widget.presetPocketId);
      if (preset == null || !_isEligible(preset, _accountId)) {
        final accountName = accounts.where((a) => a.id == _accountId).firstOrNull?.name ?? 'dompet itu';
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          setState(() => _pocketId = null);
          showBmkgToast(
            context,
            message: 'Kantong ${preset?.name ?? 'terpilih'} tidak menyimpan saldo di $accountName. Sumber alokasi kembali ke Saldo Bebas.',
          );
        });
      }
    }
    final account = accounts.where((a) => a.id == _accountId).firstOrNull;
    final destination = accounts.where((a) => a.id == _destinationId).firstOrNull;
    final category = _effectiveCategory(allCategories);

    final isTransfer = _type == TxType.transfer;
    final hidden = ref.watch(hideBalanceProvider);
    final availableCents = account == null ? 0 : _available(account);
    final projected = _projected(account);
    final goesNegative = projected != null && projected < 0;
    final amountOk = _amountCents > 0;
    final error = _error;
    final impact = _impact(amountOk);
    final overFree = impact?.tone == ImpactTone.overFree;
    String amt(int cents) => hidden ? maskedAmount : formatRupiah(fromCents(cents));
    final submitLabel = !goesNegative && overFree ? 'Tetap Simpan' : (isTransfer ? 'Simpan Transfer' : 'Simpan');
    final destinationError = _submitted && isTransfer
        ? (_destinationId == null ? 'Pilih dompet tujuan.' : (_destinationId == _accountId ? 'Harus beda dari dompet asal.' : null))
        : null;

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
                    segments: [
                      const BmkgSegment(value: TxType.expense, label: 'Keluar'),
                      const BmkgSegment(value: TxType.income, label: 'Masuk'),
                      // Compatibility: editing a legacy transfer keeps its tab so it can be fixed as-is.
                      if (_old?.type == TxType.transfer) const BmkgSegment(value: TxType.transfer, label: 'Transfer'),
                    ],
                    selected: _type,
                    onChanged: (t) {
                      if (_saving) return;
                      setState(() {
                        _type = t;
                        if (t != TxType.expense) {
                          _pocketId = null;
                          _exactAmount = null;
                        }
                        _categoryManuallyPicked = _old != null && _old.type == t && t != TxType.transfer;
                        _categoryId = _categoryManuallyPicked ? _old!.categoryId : null;
                        _destinationId ??= active.where((a) => a.id != _accountId).firstOrNull?.id;
                        if (_pad == FormPad.adminFee && t != TxType.transfer) _focusAmount();
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  _heroAmount(c, isTransfer, amountOk, goesNegative: goesNegative),
                  // Intentional Figma deviation (shake + border only): keep text message for accessibility.
                  if (_submitted && !amountOk) BmkgFieldError('Masukkan nominal lebih dari 0.'),
                  // Presets right below Amount (48dp tall = 36dp chip hit area), stay visible while Note keyboard is open.
                  // Transfers don't use them (Figma): admin fee chips sit below the Admin Fee row.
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
                      title: _maskedError(hidden, error.title ?? (error.isNetwork ? 'Server tidak terjangkau' : 'Gagal menyimpan transaksi')),
                      message: '${_maskedError(hidden, error.message)} Isianmu tetap tersimpan di form ini.',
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
                  ] else if (_type == TxType.expense &&
                      _pocketId != null &&
                      _pocketById(_pocketId) != null &&
                      _amountCents > _effectiveAllocCents(_pocketById(_pocketId)!, _accountId)) ...[
                    const SizedBox(height: 12),
                    BmkgCallout(
                      tone: BmkgTone.warning,
                      title: 'Melebihi saldo kantong ${_pocketById(_pocketId)!.name}',
                      message:
                          '${amt(_deductCents)} dari kantong, selisih ${amt(_amountCents - _deductCents)} memotong Saldo Bebas ${account?.name ?? 'dompet'}.',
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
                  // Transfer: From/To with SwapBadge 28 centered in the gap (Figma); otherwise Category/Wallet.
                  Stack(
                    alignment: Alignment.topCenter,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: isTransfer
                                ? BmkgSelectorCard(
                                    label: 'Dari',
                                    value: account?.name ?? 'Pilih',
                                    onTap: _saving ? null : () => _pickAccount(accounts, destination: false),
                                  )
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
                                ? BmkgSelectorCard(
                                    label: 'Ke',
                                    value: destination?.name ?? 'Pilih',
                                    onTap: _saving ? null : () => _pickAccount(accounts, destination: true),
                                  )
                                : BmkgSelectorCard(
                                    label: 'Dompet',
                                    value: account?.name ?? 'Pilih',
                                    onTap: _saving ? null : () => _pickAccount(accounts, destination: false),
                                  ),
                          ),
                        ],
                      ),
                      if (isTransfer) Positioned(top: 4, child: _swapBadge(c)),
                    ],
                  ),
                  if (destinationError != null) BmkgFieldError(destinationError),
                  if (_type == TxType.expense && !_isAdjustment && account != null) ...[
                    const SizedBox(height: 12),
                    if (_readOnlySource)
                      BmkgSelectorCard(
                        label: 'Sumber Alokasi',
                        value: _pocketById(_old!.pocketId) == null
                            ? 'Goal terkait (sudah dicairkan)'
                            : 'Goal ${_pocketById(_old.pocketId)!.name} (sudah dicairkan)',
                        onTap: null,
                      )
                    else
                      BmkgSelectorCard(
                        label: 'Sumber Alokasi',
                        // Sweep C6: on provider error the selector stays tappable so the old
                        // pocket choice can be released to Saldo Bebas; loading stays Memuat….
                        value: _pocketsLoaded
                            ? (_pocketById(_pocketId)?.name ?? 'Saldo Bebas')
                            : (pocketsAsync.hasError ? (_pocketId != null ? 'Kantong terpilih · belum terverifikasi' : 'Saldo Bebas') : 'Memuat…'),
                        onTap: _saving || (!_pocketsLoaded && !pocketsAsync.hasError) ? null : () => _pickSource(account),
                      ),
                    if (pocketsAsync.hasError && !pocketsAsync.hasValue) ...[
                      const SizedBox(height: 8),
                      BmkgCallout(
                        tone: BmkgTone.warning,
                        title: 'Kantong belum bisa dimuat',
                        message: _maskedError(hidden, ApiException.from(pocketsAsync.error!).message),
                        actionLabel: 'Coba Lagi',
                        onAction: () => ref.invalidate(pocketsProvider),
                      ),
                    ],
                    if (_ineligibleBlock) ...[
                      const SizedBox(height: 8),
                      const BmkgCallout(
                        tone: BmkgTone.warning,
                        title: 'Kantong tidak aktif',
                        message: 'Kantong ini sudah tidak aktif. Pilih Saldo Bebas atau kantong aktif lain untuk mengubah nominal atau dompet.',
                      ),
                    ],
                  ],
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
        // No background: Save floats above the keyboard (Scaffold resizes body), with a 12dp gap to the keyboard.
        BmkgActionBar(
          child: BmkgButton(
            label: submitLabel,
            loading: _saving,
            loadingLabel: 'Menyimpan…',
            onPressed: () => _save(amountOk: amountOk, account: account, projected: projected),
          ),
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
        // Figma HeroAmount: 328x64, r16, 2px type-colored border, "Rp" 15/22, amount 32/40, cursor 2x32, no "Nominal" caption.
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
              ExcludeSemantics(
                child: Text('Rp', style: BmkgText.headingSection(c.textSecondary).copyWith(fontWeight: FontWeight.w400)),
              ),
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
                    keyboardType: TextInputType.number, // digits only: numeric OS keyboard, distinct from the Note text keyboard
                    textInputAction: TextInputAction.done,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, ThousandsFormatter()],
                    style: BmkgText.amountHero(c.textPrimary),
                    cursorColor: _typeColor(c),
                    cursorWidth: 2,
                    cursorHeight: 32,
                    onChanged: (v) => setState(() {
                      _amountEdited = true;
                      _exactAmount = null;
                      _digits = v.replaceAll('.', '').split(',').first;
                    }),
                    onSubmitted: (_) => _fold(),
                    decoration: bmkgBareInputDecoration('0', BmkgText.amountHero(c.textMuted)),
                  ),
                ),
              ),
              if (_digits.isNotEmpty || _exactAmount != null)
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

  /// Quick amount chips `+10rb ...` (additive) right below the Amount field.
  Widget _presets(BmkgColors c) {
    final pocket = _type == TxType.expense ? _pocketById(_pocketId) : null;
    final effective = pocket == null ? 0 : _effectiveAllocCents(pocket, _accountId);
    return _chipRow([
      if (pocket != null && effective > 0) ('Habiskan Semua', () => _useAll(effective)),
      for (final (label, value) in [('+10rb', 10000), ('+20rb', 20000), ('+50rb', 50000), ('+100rb', 100000)]) (label, () => _addPreset(value)),
    ]);
  }

  /// Transfer admin fee chips `Gratis 2.500 6.500` (replaces value, not additive) below the Admin Fee row.
  Widget _feePresets(BmkgColors c) => _chipRow([
    for (final (label, value) in [('Gratis', 0), ('2.500', 2500), ('6.500', 6500)]) (label, () => setState(() => _setFee(value))),
  ]);

  Widget _chipRow(List<(String, VoidCallback)> chips) => SizedBox(
    height: BmkgSpace.tap,
    child: ListView(
      scrollDirection: Axis.horizontal,
      children: [
        for (final (label, onTap) in chips) ...[BmkgPillChip(label: label, onTap: _saving ? null : onTap), const SizedBox(width: 8)],
      ],
    ),
  );

  /// SwapBadge 28 centered between From/To: swaps source and destination wallets (44dp hit target).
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
              decoration: BoxDecoration(
                color: c.bgSurface,
                shape: BoxShape.circle,
                border: Border.all(color: c.borderSubtle),
              ),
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
        // Typing a note triggers auto-categorization (while category isn't manually picked) and updates the discard guard.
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
          // 48dp height aligned with BmkgDatePill (Figma NoteField); focused = 2px purple brand/primary border.
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          border: border(c.borderSubtle),
          enabledBorder: border(c.borderSubtle),
          focusedBorder: border(_typeColor(c), 2),
        ),
      ),
    );
  }
}

class _SourceIcon extends StatelessWidget {
  const _SourceIcon(this.icon);
  final String icon;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return BmkgIconBadge(icon: icon, fg: c.brandPrimary, bg: c.brandSoft, size: 40);
  }
}

/// Shape-matched placeholder while wallets & categories load: segment, amount, two selectors, note (12dp spacing like the form).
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

/// "Hari ini" / "Kemarin" / "4 Des" (with year when not current year) for the 48dp date pill.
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
