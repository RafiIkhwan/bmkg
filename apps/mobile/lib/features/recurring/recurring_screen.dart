import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/calendar.dart';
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
import '../transactions/transaction_tile.dart' show accountName;
import '../transactions/transactions_repository.dart' show TxType, refreshAfterWrite;
import 'recurring_repository.dart';

/// SCR-09 · Recurring Schedules (opened from Settings). TopBar: `?` explains the feature, `+` adds a schedule.
class RecurringScreen extends ConsumerWidget {
  const RecurringScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.bmkg;
    final async = ref.watch(recurringProvider);
    final rules = async.value;
    void retry() => ref.invalidate(recurringProvider);
    return Scaffold(
      backgroundColor: c.bgCanvas,
      appBar: BmkgTopBar(
        title: 'Jadwal Rutin',
        actions: [
          BmkgTopBarAction(icon: BmkgIcons.questionCircle, label: 'Penjelasan jadwal rutin', onPressed: () => _showHelp(context)),
          BmkgTopBarAction(icon: BmkgIcons.add, label: 'Tambah jadwal', onPressed: () => showRecurringSheet(context)),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(recurringProvider.future),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(BmkgSpace.s16, BmkgSpace.s12, BmkgSpace.s16, BmkgSpace.s24),
          children: [
            if (async.hasError && rules != null) ...[
              BmkgCallout(tone: BmkgTone.error, title: 'Gagal memuat data terbaru', message: _privateError(ref, ApiException.from(async.error!).message), actionLabel: 'Coba Lagi', onAction: retry),
              const SizedBox(height: BmkgSpace.s16),
            ],
            ...switch (async) {
              AsyncValue(:final value?) when value.isEmpty => [const _Empty()],
              AsyncValue(:final value?) => [_RuleList(rules: value)],
              AsyncValue(:final error?) => [BmkgLoadError(compact: true, title: 'Jadwal rutin belum bisa dimuat', message: _privateError(ref, ApiException.from(error).message), onRetry: retry)],
              _ => const [_Skeleton()],
            },
          ],
        ),
      ),
    );
  }
}

/// Formats cadence, e.g. "Tiap tgl 25", "Tiap Senin", "Tiap hari".
String cadence(Frequency f, int anchorDay, DateTime next) => switch (f) {
  Frequency.daily => 'Tiap hari',
  Frequency.weekly => 'Tiap ${weekdaysLong[next.weekday - 1]}',
  Frequency.monthly => 'Tiap tgl $anchorDay',
};

Future<void> _showHelp(BuildContext context) => showBmkgBottomSheet<void>(
  context,
  builder: (ctx) {
    final c = ctx.bmkg;
    return BmkgSheetBody(
      title: 'Inbox vs Otomatis',
      children: [
        Text('Atur sekali, BMKG yang ingat tiap jatuh tempo. Ada dua cara mencatatnya:', style: BmkgText.body(c.textSecondary)),
        const SizedBox(height: BmkgSpace.s12),
        for (final m in ExecutionMode.values) ...[_ModeOption(mode: m, selected: false, onTap: null), const SizedBox(height: 8)],
        const SizedBox(height: 8),
        BmkgButton(label: 'Mengerti', onPressed: () => Navigator.pop(ctx)),
      ],
    );
  },
);

/// Figma SCR-09 `List`: single white card, each schedule is a `Rule` row (badge 40, name + type + mode badge, amount + next
/// date) separated by hairlines. Paused schedules render at 72% opacity.
class _RuleList extends ConsumerWidget {
  const _RuleList({required this.rules});
  final List<RecurringRule> rules;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.bmkg;
    return BmkgCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final (i, r) in rules.indexed) ...[if (i > 0) Divider(height: 1, color: c.borderSubtle), _RuleRow(rule: r)],
        ],
      ),
    );
  }
}

/// "1 Jan" for the current year, "1 Jan 2027" for another year.
String _nextDate(DateTime d) => d.year == jakartaToday().year ? '${d.day} ${monthsShort[d.month - 1]}' : formatDate(d);

class _RuleRow extends ConsumerWidget {
  const _RuleRow({required this.rule});
  final RecurringRule rule;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.bmkg;
    final r = rule;
    final accounts = ref.watch(accountsProvider).value?.accounts ?? const <Account>[];
    final categories = ref.watch(categoriesProvider).value ?? const <Category>[];
    final category = categories.where((k) => k.id == r.categoryId).firstOrNull;
    final income = r.type == TxType.income;
    final badge = !r.isActive ? const BmkgBadge('Dijeda') : BmkgBadge(r.executionMode.label, tone: r.executionMode == ExecutionMode.inbox ? BmkgBadgeTone.warning : BmkgBadgeTone.brand);
    return Semantics(
      button: true,
      label: 'Jadwal ${r.note}',
      child: InkWell(
        onTap: () => _showActions(context, ref, r),
        child: Opacity(
          opacity: r.isActive ? 1 : 0.72,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: BmkgSpace.s16, vertical: BmkgSpace.s12),
            child: Row(
              children: [
                BmkgIconBadge.category(context, category?.icon ?? 'lainnya'),
                const SizedBox(width: BmkgSpace.s12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(r.note, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.bodyStrong(c.textPrimary)),
                      Text(
                        '${cadence(r.frequency, r.anchorDay, r.nextRunDate)} · ${accountName(accounts, r.accountId)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400),
                      ),
                      const SizedBox(height: 4),
                      badge,
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    MoneyText(r.amount, prefix: income ? '+' : '-', style: BmkgText.bodyStrong(!r.isActive ? c.textSecondary : (income ? c.incomeText : c.expenseText), true)),
                    Text(_nextDate(r.nextRunDate), style: BmkgText.caption(c.textSecondary, true).copyWith(fontWeight: FontWeight.w400)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _run(BuildContext context, WidgetRef ref, Future<void> Function(RecurringRepository) action, String done) async {
  try {
    await action(ref.read(recurringRepositoryProvider));
    // A resumed "auto" schedule due today records a transaction right away.
    refreshAfterWrite(ref);
    if (context.mounted) showBmkgToast(context, message: done);
  } on ApiException catch (e) {
    if (e.status != 401 && context.mounted) showBmkgToast(context, message: _privateError(ref, e.message), tone: BmkgTone.error);
  }
}

Future<void> _showActions(BuildContext context, WidgetRef ref, RecurringRule r) async {
  final choice = await showBmkgBottomSheet<String>(
    context,
    builder: (ctx) {
      final c = ctx.bmkg;
      Widget badge(String icon, {bool destructive = false}) => BmkgIconBadge(icon: icon, fg: destructive ? c.expenseText : c.brandPrimary, bg: destructive ? c.expenseBg : c.brandSoft, size: 36);
      return BmkgSheetBody(
        title: r.note,
        children: [
          if (!r.isActive)
            BmkgListRow(leading: badge(BmkgIcons.refresh), title: 'Lanjutkan jadwal', chevron: false, onTap: () => Navigator.pop(ctx, 'resume'))
          else
            BmkgListRow(leading: badge(BmkgIcons.clock), title: 'Jeda jadwal', chevron: false, onTap: () => Navigator.pop(ctx, 'pause')),
          BmkgListRow(leading: badge(BmkgIcons.pen), title: 'Ubah jadwal', chevron: false, onTap: () => Navigator.pop(ctx, 'edit')),
          BmkgListRow(leading: badge(BmkgIcons.trash, destructive: true), title: 'Hapus jadwal', destructive: true, chevron: false, onTap: () => Navigator.pop(ctx, 'delete')),
        ],
      );
    },
  );
  if (!context.mounted) return;
  switch (choice) {
    case 'pause':
      await _run(context, ref, (repo) => repo.setActive(r.id, false), '${r.note} dijeda. Tidak ada transaksi baru sampai dilanjutkan.');
    case 'resume':
      await _run(context, ref, (repo) => repo.setActive(r.id, true), '${r.note} dilanjutkan.');
    case 'edit':
      await showRecurringSheet(context, editing: r);
    case 'delete':
      final ok = await showBmkgConfirmSheet(
        context,
        title: 'Hapus jadwal ${r.note}?',
        message: 'Tidak ada transaksi baru yang dibuat dari jadwal ini. Riwayat transaksi sebelumnya tetap utuh.',
        confirmLabel: 'Hapus',
        destructive: true,
      );
      if (ok && context.mounted) await _run(context, ref, (repo) => repo.delete(r.id), 'Jadwal ${r.note} dihapus.');
  }
}

typedef RecurringPreset = ({String name, TxType type, String categoryIcon});

class _Empty extends StatelessWidget {
  const _Empty();

  static const _examples = <RecurringPreset>[
    (name: 'Uang Kos', type: TxType.expense, categoryIcon: 'kos'),
    (name: 'Internet', type: TxType.expense, categoryIcon: 'kos'),
    (name: 'Uang Saku', type: TxType.income, categoryIcon: 'uang-saku'),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return Column(
      children: [
        const BmkgEmptyState(icon: BmkgIcons.repeat, title: 'Belum ada jadwal rutin', message: 'Atur sekali, BMKG yang ingat tiap jatuh tempo. Tidak perlu ketik ulang tiap bulan.', compact: true),
        Text('Contoh yang sering dipakai:', style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          alignment: WrapAlignment.center,
          children: [
            for (final e in _examples)
              BmkgPillChip(
                label: e.name,
                leadingIcon: BmkgIcons.add,
                onTap: () => showRecurringSheet(context, preset: e),
              ),
          ],
        ),
        const SizedBox(height: BmkgSpace.s24),
        BmkgButton(label: 'Tambah Jadwal', icon: BmkgIcons.add, expand: false, onPressed: () => showRecurringSheet(context)),
      ],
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
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < 3; i++) ...[const BmkgSkeleton(height: 108, radius: BmkgRadius.r16), const SizedBox(height: BmkgSpace.s12)],
      ],
    ),
  );
}

/// Sheet "Jadwal baru" / "Ubah jadwal". [preset] fills an example from the empty state.
Future<void> showRecurringSheet(BuildContext context, {RecurringRule? editing, RecurringPreset? preset}) => showBmkgFormSheet<void>(
  context,
  builder: (_, dirty) => _RuleForm(editing: editing, preset: preset, dirtyState: dirty),
);

class _RuleForm extends ConsumerStatefulWidget {
  const _RuleForm({this.editing, this.preset, this.dirtyState});
  final RecurringRule? editing;
  final RecurringPreset? preset;
  final SheetDirtyState? dirtyState;

  @override
  ConsumerState<_RuleForm> createState() => _RuleFormState();
}

class _RuleFormState extends ConsumerState<_RuleForm> {
  final _formKey = GlobalKey<FormState>();
  late final RecurringRule? _old = widget.editing;
  late TxType _type = _old?.type ?? widget.preset?.type ?? TxType.expense;
  late final _name = TextEditingController(text: _old?.note ?? widget.preset?.name ?? '');
  late final _amount = TextEditingController(text: _old == null ? '' : groupThousands(_old.amount.split('.').first));
  late int? _categoryId = _old?.categoryId;
  bool _categoryError = false;
  int? _accountId;
  late Frequency _frequency = _old?.frequency ?? Frequency.monthly;
  late DateTime _start = _old?.nextRunDate ?? jakartaToday();
  bool _startEdited = false;
  late ExecutionMode _mode = _old?.executionMode ?? ExecutionMode.inbox;
  bool _saving = false;
  ApiException? _error;
  String? _initial;
  String _snapshot() => [_type.name, _name.text, _amount.text, '$_categoryId', '$_accountId', _frequency.name, _start.toIso8601String(), _mode.name].join('|');

  @override
  void initState() {
    super.initState();
    for (final c in [_name, _amount]) {
      c.addListener(() { if (mounted) setState(() {}); });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _pickStart() async {
    final today = jakartaToday();
    final picked = await showDatePicker(
      context: context,
      initialDate: _start.isBefore(today) ? today : _start,
      firstDate: today,
      lastDate: DateTime(today.year + 5, today.month, today.day),
      helpText: _old == null ? 'Mulai tanggal' : 'Jatuh tempo berikutnya',
    );
    if (picked != null && mounted) {
      setState(() {
        _start = DateUtils.dateOnly(picked);
        _startEdited = true;
      });
    }
  }

  Future<void> _pickCategory(List<Category> options) async {
    final id = await showBmkgBottomSheet<int>(
      context,
      builder: (ctx) => BmkgSheetBody(
        title: 'Pilih Kategori',
        children: [
          for (final k in options)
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

  Future<void> _pickAccount(List<Account> options) async {
    final id = await showBmkgBottomSheet<int>(
      context,
      builder: (ctx) => BmkgSheetBody(
        title: 'Pilih Dompet',
        children: [
          for (final a in options)
            BmkgListRow(
              title: a.name,
              subtitle: a.isArchived ? 'Diarsipkan' : a.type.label,
              leading: BmkgIconBadge(icon: BmkgIcons.accountType(a.type.name), fg: ctx.bmkg.brandPrimary, bg: ctx.bmkg.brandSoft),
              trailing: a.id == _accountId ? BmkgIcon(BmkgIcons.checkCircle, role: BmkgIconRole.emphasis, color: ctx.bmkg.brandPrimary) : null,
              chevron: false,
              onTap: () => Navigator.pop(ctx, a.id),
            ),
        ],
      ),
    );
    if (id != null && mounted) setState(() => _accountId = id);
  }

  Future<void> _save() async {
    if (_saving) return;
    final valid = _formKey.currentState!.validate();
    if (_categoryId == null) setState(() => _categoryError = true);
    if (!valid || _categoryId == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final old = _old;
    final typed = parseRupiahInput(_amount.text)!;
    final draft = RecurringDraft(
      type: _type,
      // An untouched amount keeps its stored cents.
      amount: old != null && typed == old.amount.split('.').first ? old.amount : typed,
      accountId: _accountId!,
      categoryId: _categoryId!,
      note: _name.text,
      frequency: _frequency,
      executionMode: _mode,
      startDate: old == null || _startEdited ? _start : null,
    );
    try {
      final repo = ref.read(recurringRepositoryProvider);
      await (old == null ? repo.create(draft) : repo.update(old.id, draft));
      // A schedule due today runs on save: "auto" changes balances, "inbox" queues a candidate.
      refreshAfterWrite(ref);
      if (mounted) Navigator.pop(context);
    } on ApiException catch (e) {
      if (mounted && e.status != 401) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final accountsAsync = ref.watch(accountsProvider);
    final categoriesAsync = ref.watch(categoriesProvider);
    final title = _old == null ? 'Jadwal baru' : 'Ubah jadwal';
    final accountsData = accountsAsync.value;
    final allCategories = categoriesAsync.value;
    if (accountsData == null || allCategories == null) {
      final error = accountsAsync.error ?? categoriesAsync.error;
      return BmkgSheetBody(
        title: title,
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

    // Archived items stay selectable only when this schedule already uses them.
    final accounts = accountsData.accounts.where((a) => !a.isArchived || a.id == _old?.accountId).toList();
    if (!accounts.any((a) => !a.isArchived)) {
      return BmkgSheetBody(
        title: title,
        children: [
          BmkgEmptyState(
            icon: BmkgIcons.wallet,
            title: 'Tambah dompet dulu',
            message: 'Jadwal rutin dicatat ke dompet sumber dana. Tambahkan minimal 1 dompet aktif.',
            actionLabel: 'Tambah Dompet',
            onAction: () => showAccountSheet(context),
            compact: true,
          ),
        ],
      );
    }
    _accountId ??= _old?.accountId ?? accounts.firstWhere((a) => !a.isArchived).id;
    final categoryType = _type == TxType.income ? CategoryType.income : CategoryType.expense;
    final categories = allCategories.where((k) => k.type == categoryType && (!k.isArchived || k.id == _old?.categoryId)).toList();
    // The preset picks its default category by icon ("Kos/Tagihan" for Uang Kos).
    _categoryId ??= categories.where((k) => k.icon == widget.preset?.categoryIcon).firstOrNull?.id;
    final category = categories.where((k) => k.id == _categoryId).firstOrNull;
    final account = accounts.where((a) => a.id == _accountId).firstOrNull;

    final error = _error;
    final repeat = switch (_frequency) {
      Frequency.daily => 'berulang tiap hari',
      Frequency.weekly => 'berulang tiap ${weekdaysLong[_start.weekday - 1]}',
      Frequency.monthly => 'berulang tiap tgl ${_start.day}',
    };
    const gap = SizedBox(height: BmkgSpace.s16);
    _initial ??= _snapshot(); // after wallet/category defaults are resolved

    return DirtyAwareBottomSheet(
      dirty: _snapshot() != _initial,
      state: widget.dirtyState,
      child: BmkgSheetBody(
      title: title,
      formKey: _formKey,
      children: [
        if (error != null) ...[
          BmkgCallout(
            tone: BmkgTone.error,
            title: 'Gagal menyimpan jadwal',
            message: error.isNetwork ? 'Isian kamu masih tersimpan di form. Periksa koneksi, lalu coba lagi.' : '${_privateError(ref, error.message)} Isian kamu masih tersimpan di form.',
            actionLabel: error.isNetwork ? 'Coba Lagi' : null,
            onAction: _save,
          ),
          gap,
        ],
        BmkgSegmentControl<TxType>(
          segments: const [
            BmkgSegment(value: TxType.expense, label: 'Keluar'),
            BmkgSegment(value: TxType.income, label: 'Masuk'),
          ],
          selected: _type,
          onChanged: (t) => setState(() {
            _type = t;
            _categoryId = _old?.type == t ? _old?.categoryId : null;
            _categoryError = false;
          }),
        ),
        gap,
        BmkgTextField(
          label: 'Nama',
          controller: _name,
          hint: 'Contoh: Internet',
          textCapitalization: TextCapitalization.words,
          validator: (v) => (v ?? '').trim().isEmpty ? 'Nama jadwal wajib diisi.' : ((v ?? '').trim().length > 120 ? 'Maksimal 120 karakter.' : null),
        ),
        gap,
        BmkgAmountField(controller: _amount, validator: (v) => toCents(parseRupiahInput(v ?? '') ?? '0') <= 0 ? 'Masukkan nominal lebih dari 0.' : null),
        gap,
        BmkgPickerField(
          label: 'Kategori',
          value: category?.name,
          leading: category == null ? null : BmkgIconBadge.category(context, category.icon, size: 24),
          errorText: _categoryError && _categoryId == null ? 'Pilih kategori.' : null,
          onTap: _saving ? null : () => _pickCategory(categories),
        ),
        gap,
        BmkgPickerField(label: 'Dompet', value: account?.name, onTap: _saving ? null : () => _pickAccount(accounts)),
        gap,
        Text('Frekuensi', style: BmkgText.caption(c.textSecondary)),
        const SizedBox(height: 8),
        BmkgSegmentControl<Frequency>(
          segments: [for (final f in Frequency.values) BmkgSegment(value: f, label: f.label)],
          selected: _frequency,
          onChanged: (f) => setState(() => _frequency = f),
        ),
        gap,
        BmkgPickerField(
          label: _old == null ? 'Mulai tanggal' : 'Jatuh tempo berikutnya',
          value: '${formatDate(_start)} · $repeat',
          leading: BmkgIcon(BmkgIcons.calendar, size: 20, color: c.textSecondary),
          onTap: _saving ? null : _pickStart,
        ),
        if (_frequency == Frequency.monthly && _start.day > 28) ...[
          const SizedBox(height: 6),
          Text('Di bulan yang lebih pendek, jatuh pada hari terakhir bulan itu.', style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400)),
        ],
        gap,
        Text('Saat jatuh tempo', style: BmkgText.caption(c.textSecondary)),
        const SizedBox(height: 8),
        for (final m in ExecutionMode.values) ...[_ModeOption(mode: m, selected: _mode == m, onTap: () => setState(() => _mode = m)), const SizedBox(height: 8)],
        const SizedBox(height: 8),
        BmkgButton(label: 'Simpan Jadwal', loading: _saving, onPressed: _save),
      ],
      ),
    );
  }
}

/// Execution mode option (radio). When [onTap] is null, the card is informational only (`?` sheet).
class _ModeOption extends StatelessWidget {
  const _ModeOption({required this.mode, required this.selected, required this.onTap});
  final ExecutionMode mode;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final inbox = mode == ExecutionMode.inbox;
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: onTap != null,
      child: Container(
        decoration: BoxDecoration(
          color: selected ? c.brandSoft : c.bgSurface,
          borderRadius: BorderRadius.circular(BmkgRadius.r12),
          border: Border.all(color: selected ? c.brandPrimary : c.borderSubtle, width: selected ? 2 : 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(BmkgRadius.r12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(BmkgSpace.s12),
            child: Row(
              children: [
                onTap == null
                    ? BmkgIconBadge(icon: inbox ? BmkgIcons.inbox : BmkgIcons.bolt, fg: inbox ? c.warningText : c.brandPrimary, bg: inbox ? c.warningBg : c.brandSoft, size: 36)
                    : selected
                    ? BmkgIcon(BmkgIcons.checkCircle, role: BmkgIconRole.emphasis, color: c.brandPrimary)
                    : Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: c.borderControl, width: 2),
                        ),
                      ),
                const SizedBox(width: BmkgSpace.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(mode.label, style: BmkgText.bodyStrong(c.textPrimary)),
                      Text(mode.description, style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _privateError(WidgetRef ref, String message) => ref.watch(hideBalanceProvider) ? maskRupiahIn(message) : message;
