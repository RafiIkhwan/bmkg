import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/auto_category.dart';
import '../../core/calendar.dart';
import '../../core/money.dart';
import '../../core/privacy.dart';
import '../../design_system/buttons.dart';
import '../../design_system/cards.dart';
import '../../design_system/charts.dart';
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
import '../transactions/transaction_form_screen.dart' show openTransactionForm;
import '../transactions/transactions_repository.dart' show dashboardProvider, ledgerRevisionProvider, refreshAfterWrite;
import 'pocket_logic.dart';
import 'pockets_repository.dart';

enum _PocketAction { topUp, withdraw, use, edit, complete, cashOut, activate, archive }

String _actionLabel(_PocketAction a) => switch (a) {
  _PocketAction.topUp => 'Isi',
  _PocketAction.withdraw => 'Tarik',
  _PocketAction.use => 'Pakai',
  _PocketAction.edit => 'Ubah',
  _PocketAction.complete => 'Tandai sebagai Selesai',
  _PocketAction.cashOut => 'Cairkan',
  _PocketAction.activate => 'Aktifkan Lagi',
  _PocketAction.archive => 'Arsipkan',
};

/// Action matrix per state; locked Goals offer no mutation at all.
List<_PocketAction> _actionsFor(Pocket p) {
  if (p.isLocked) return const [];
  final canWithdraw = toCents(p.allocated) > 0 && p.ownAccounts.isNotEmpty;
  final canUse = p.kind == PocketKind.pocket && p.status == PocketStatus.active && p.ownAccounts.isNotEmpty;
  return switch ((p.kind, p.status)) {
    (PocketKind.pocket, PocketStatus.active) => [
      _PocketAction.topUp,
      if (canWithdraw) _PocketAction.withdraw,
      if (canUse) _PocketAction.use,
      _PocketAction.edit,
      _PocketAction.archive,
    ],
    (PocketKind.pocket, PocketStatus.completed) => [if (canWithdraw) _PocketAction.withdraw, _PocketAction.edit, _PocketAction.activate, _PocketAction.archive],
    (PocketKind.pocket, PocketStatus.archived) => [_PocketAction.edit, _PocketAction.activate],
    (PocketKind.goal, PocketStatus.active) => [
      _PocketAction.topUp,
      if (canWithdraw) _PocketAction.withdraw,
      _PocketAction.edit,
      _PocketAction.complete,
      _PocketAction.cashOut,
      _PocketAction.archive,
    ],
    (PocketKind.goal, PocketStatus.completed) => [
      if (canWithdraw) _PocketAction.withdraw,
      _PocketAction.edit,
      _PocketAction.cashOut,
      _PocketAction.activate,
      _PocketAction.archive,
    ],
    (PocketKind.goal, PocketStatus.archived) => [_PocketAction.edit, _PocketAction.activate],
  };
}

({String text, BmkgBadgeTone tone, String? icon})? _statusBadge(Pocket p) {
  if (p.isLocked) return (text: 'Dicairkan', tone: BmkgBadgeTone.neutral, icon: BmkgIcons.lock);
  if (p.status == PocketStatus.archived) return (text: 'Diarsipkan', tone: BmkgBadgeTone.neutral, icon: null);
  if (p.status == PocketStatus.completed) return (text: 'Selesai', tone: BmkgBadgeTone.neutral, icon: null);
  if (p.reached) return (text: 'Tercapai', tone: BmkgBadgeTone.income, icon: BmkgIcons.checkCircle);
  return null;
}

const _conflictCodes = {
  'ACCOUNT_HAS_ALLOCATIONS',
  'GOAL_LOCKED',
  'INSUFFICIENT_BALANCE',
  'EXCEEDS_ACCOUNT_FREE_BALANCE',
  'EXCEEDS_POCKET',
  'EXCEEDS_FREE_BALANCE',
  'POCKET_INACTIVE',
  'INVALID_POCKET',
  'ALLOCATION_CONFLICT',
  'KIND_IMMUTABLE',
};

/// Sweep C3: server error text renders masked while Hide Balance is on, everywhere.
String _maskedError(bool hidden, String message) => hidden ? maskRupiahIn(message) : message;

String _amountString(int cents) => cents % 100 == 0 ? '${cents ~/ 100}' : fromCents(cents);

/// SCR-06 · Pockets & Goals. Allocated funds are virtual: wallet balances do not move.
class PocketsScreen extends ConsumerStatefulWidget {
  const PocketsScreen({super.key, this.goalsRequest = 0});

  /// Incremented whenever Home opens a Goal or the Goal prompt: switches directly to the `Goals` tab.
  final int goalsRequest;

  @override
  ConsumerState<PocketsScreen> createState() => _PocketsScreenState();
}

class _PocketsScreenState extends ConsumerState<PocketsScreen> {
  late PocketTab _tab = widget.goalsRequest > 0 ? PocketTab.goal : PocketTab.pocket;
  final _sub = <PocketTab, PocketSubTab>{PocketTab.pocket: PocketSubTab.active, PocketTab.goal: PocketSubTab.active};

  @override
  void didUpdateWidget(PocketsScreen old) {
    super.didUpdateWidget(old);
    if (widget.goalsRequest != old.goalsRequest) {
      setState(() {
        _tab = PocketTab.goal;
        _sub[PocketTab.goal] = PocketSubTab.active;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final hidden = ref.watch(hideBalanceProvider);
    final async = ref.watch(pocketsProvider);
    final data = async.value;
    void retry() => ref.invalidate(pocketsProvider);
    return Scaffold(
      backgroundColor: c.bgCanvas,
      appBar: BmkgTopBar(
        title: 'Kantong & Goals',
        type: BmkgTopBarType.root,
        actions: [
          BmkgTopBarAction(
            icon: BmkgIcons.add,
            label: _tab == PocketTab.pocket ? 'Buat Kantong' : 'Buat Goal',
            onPressed: data == null
                ? null
                : () => showPocketSheet(context, kind: _tab == PocketTab.pocket ? PocketKind.pocket : PocketKind.goal, summary: data.summary),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(pocketsProvider.future),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            if (async.hasError && data != null) ...[
              BmkgCallout(
                tone: BmkgTone.error,
                title: 'Gagal memuat data terbaru',
                message: _maskedError(hidden, ApiException.from(async.error!).message),
                actionLabel: 'Coba Lagi',
                onAction: retry,
              ),
              const SizedBox(height: 16),
            ],
            ...switch (async) {
              AsyncValue(:final value?) => _content(context, value),
              AsyncValue(:final error?) => [
                BmkgLoadError(
                  compact: true,
                  title: 'Kantong belum bisa dimuat',
                  message: _maskedError(hidden, ApiException.from(error).message),
                  onRetry: retry,
                ),
              ],
              _ => const [_Skeleton()],
            },
          ],
        ),
      ),
    );
  }

  List<Widget> _content(BuildContext context, PocketsData d) {
    final c = context.bmkg;
    final free = toCents(d.summary.freeBalance);
    final hidden = ref.watch(hideBalanceProvider);
    final sub = _sub[_tab]!;
    final shown = pocketsFor(d.pockets, _tab, sub);
    final priority = _tab == PocketTab.goal && sub == PocketSubTab.active ? shown.where((p) => p.isPriority).firstOrNull : null;
    final ordered = [?priority, ...shown.where((p) => p.id != priority?.id)];
    final isGoalTab = _tab == PocketTab.goal;
    void create() => showPocketSheet(context, kind: isGoalTab ? PocketKind.goal : PocketKind.pocket, summary: d.summary);
    return [
      BmkgSegmentControl<PocketTab>(
        segments: const [
          BmkgSegment(value: PocketTab.pocket, label: 'Kantong'),
          BmkgSegment(value: PocketTab.goal, label: 'Goals'),
        ],
        selected: _tab,
        onChanged: (t) => setState(() => _tab = t),
      ),
      const SizedBox(height: 12),
      if (free < 0) ...[
        BmkgStatusBanner(
          kind: BmkgBannerKind.deficit,
          margin: EdgeInsets.zero,
          title: 'Kantong Melebihi Saldo ${hidden ? maskedAmount : formatRupiah(fromCents(-free))}',
          message: 'Total dana yang disisihkan melebihi Total Saldo setelah pengeluaran darurat.',
          actionLabel: 'Sesuaikan',
          onAction: () => _adjustDeficit(context, d),
        ),
        const SizedBox(height: 12),
      ],
      _SummaryCard(
        summary: d.summary,
        pockets: d.pockets,
        activeTab: _tab,
        onSelectTab: (t) => setState(() => _tab = t),
      ),
      const SizedBox(height: 8),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            BmkgPillChip(label: 'Aktif', selected: sub == PocketSubTab.active, onTap: () => setState(() => _sub[_tab] = PocketSubTab.active)),
            if (isGoalTab) ...[
              const SizedBox(width: 8),
              BmkgPillChip(
                label: 'Selesai',
                selected: sub == PocketSubTab.completed,
                badgeCount: badgeCountFor(d.pockets, _tab, PocketSubTab.completed),
                onTap: () => setState(() => _sub[_tab] = PocketSubTab.completed),
              ),
            ],
            const SizedBox(width: 8),
            BmkgPillChip(
              label: 'Arsip',
              selected: sub == PocketSubTab.archived,
              badgeCount: badgeCountFor(d.pockets, _tab, PocketSubTab.archived),
              onTap: () => setState(() => _sub[_tab] = PocketSubTab.archived),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 2, bottom: 10),
        child: Text(
          isGoalTab
              ? 'Target tabungan impian dengan pantauan progres & estimasi waktu tercapai.'
              : 'Pos anggaran belanja (Makan, Kos, Transport) yang siap dipakai saat mencatat pengeluaran.',
          style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400),
        ),
      ),
      if (d.pockets.isEmpty)
        BmkgEmptyState(
          compact: true,
          icon: isGoalTab ? BmkgIcons.target : BmkgIcons.moneyBag,
          title: isGoalTab ? 'Belum ada Goal tabungan' : 'Belum ada Kantong atau Goal',
          message: isGoalTab
              ? 'Tentukan target barang impian atau Dana Darurat, kami bantu hitung estimasi kapan tercapai.'
              : 'Sisihkan dana untuk pos anggaran belanja atau target tabunganmu. Penyisihan bersifat virtual, saldo dompet tidak berpindah.',
          actionLabel: isGoalTab ? 'Buat Goal Pertama' : 'Buat Kantong Pertama',
          onAction: create,
        )
      else if (shown.isEmpty)
        _emptyFor(sub, create)
      else
        for (final (i, p) in ordered.indexed) ...[
          if (i == 1 && priority != null) ...[
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: Text('Goal lainnya', style: BmkgText.headingSection(c.textPrimary)),
            ),
          ],
          PocketTile(
            pocket: p,
            hero: p.id == priority?.id,
            onTap: () => showPocketDetailSheet(context, p, d.summary),
            onTopUp: _actionsFor(p).contains(_PocketAction.topUp) ? () => showAllocationSheet(context, p, d.summary) : null,
            onWithdraw: _actionsFor(p).contains(_PocketAction.withdraw) ? () => showAllocationSheet(context, p, d.summary, withdraw: true) : null,
            onUse: _actionsFor(p).contains(_PocketAction.use) ? () => _usePocket(context, p) : null,
            onCashOut: p.reached ? () => showCashOutSheet(context, p, d.summary) : null,
            onComplete: p.reached ? () => _completeGoal(context, p) : null,
          ),
          const SizedBox(height: 12),
        ],
    ];
  }

  Widget _emptyFor(PocketSubTab sub, VoidCallback create) {
    final isGoalTab = _tab == PocketTab.goal;
    final (title, message, cta) = switch ((_tab, sub)) {
      (PocketTab.pocket, PocketSubTab.active) => ('Tidak ada kantong aktif', 'Buat kantong untuk menyisihkan dana belanja dari dompetmu.', 'Buat Kantong'),
      (PocketTab.pocket, _) => ('Belum ada kantong diarsipkan', 'Kantong yang kamu arsipkan muncul di sini.', null),
      (PocketTab.goal, PocketSubTab.active) => ('Tidak ada Goal aktif', 'Buat Goal untuk target tabungan berikutnya.', 'Buat Goal'),
      (PocketTab.goal, PocketSubTab.completed) => ('Belum ada Goal selesai', 'Goal yang ditandai selesai atau dicairkan muncul di sini.', null),
      (PocketTab.goal, _) => ('Belum ada Goal diarsipkan', 'Goal yang kamu arsipkan muncul di sini.', null),
    };
    return BmkgEmptyState(
      compact: true,
      icon: isGoalTab ? BmkgIcons.target : BmkgIcons.moneyBag,
      title: title,
      message: message,
      actionLabel: cta,
      onAction: cta == null ? null : create,
    );
  }
}

/// Sweep C2: status actions in flight per pocket; a double-tap from card/menu/detail/form
/// (including a second archive confirmation sheet) can never send a second request.
final _statusInFlight = <int>{};

Future<bool> _guardStatus(Pocket p, Future<bool> Function() body) async {
  if (!_statusInFlight.add(p.id)) return false;
  try {
    return await body();
  } finally {
    _statusInFlight.remove(p.id);
  }
}

void _refreshAll(ProviderContainer container) {
  container.invalidate(accountsProvider);
  container.invalidate(dashboardProvider);
  container.invalidate(pocketsProvider);
  container.read(ledgerRevisionProvider.notifier).bump();
}

/// Runs a pocket write, refreshes every balance view, and reports the outcome in a toast
/// (or via [onError] when the caller is a form that stays open, sweep C4).
/// Uses [ProviderContainer] from the caller [context] so popping a detail sheet never
/// invalidates an unmounted sheet [WidgetRef].
Future<bool> _run(
  BuildContext context,
  Future<void> Function(PocketsRepository) action,
  String done, {
  void Function(ApiException)? onError,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  try {
    await action(container.read(pocketsRepositoryProvider));
    _refreshAll(container);
    if (context.mounted) showBmkgToast(context, message: done);
    return true;
  } on ApiException catch (e) {
    if (_conflictCodes.contains(e.code)) _refreshAll(container);
    if (e.status != 401 && context.mounted) {
      if (onError != null) {
        onError(e);
      } else {
        final hidden = container.read(hideBalanceProvider);
        showBmkgToast(context, message: _maskedError(hidden, e.message), tone: BmkgTone.error);
      }
    }
    return false;
  }
}

Future<bool> _completeGoal(BuildContext context, Pocket p) => _guardStatus(
  p,
  () => _run(
    context,
    (r) async => r.setStatus(p.id, PocketStatus.completed),
    '${p.name} ditandai selesai. Saldo tetap tersisih dan masih bisa diubah atau ditarik.',
  ),
);

Future<bool> _activatePocket(BuildContext context, Pocket p, {void Function(ApiException)? onError}) =>
    _guardStatus(p, () => _run(context, (r) async => r.setStatus(p.id, PocketStatus.active), '${p.name} aktif lagi.', onError: onError));

/// Archive auto-withdraw: confirm with per-wallet breakdown only when funded.
Future<bool> _archivePocket(BuildContext context, Pocket p, {void Function(ApiException)? onError}) =>
    _guardStatus(p, () => _archivePocketInner(context, p, onError: onError));

Future<bool> _archivePocketInner(BuildContext context, Pocket p, {void Function(ApiException)? onError}) async {
  final hidden = ProviderScope.containerOf(context, listen: false).read(hideBalanceProvider);
  String rp(String v) => hidden ? maskedAmount : formatRupiah(v);
  if (toCents(p.allocated) > 0) {
    final kindLabel = p.isGoal ? 'goal' : 'kantong';
    final lines = [for (final a in p.accounts) '• ${a.accountName}: ${rp(a.allocatedAmount)}'].join('\n');
    final ok = await showBmkgConfirmSheet(
      context,
      title: 'Arsipkan ${p.name}?',
      message:
          'Saldo ${rp(p.allocated)} akan dikembalikan ke saldo bebas pada dompet asal dan $kindLabel dipindahkan ke Arsip.${lines.isEmpty ? '' : '\n$lines'}',
      confirmLabel: 'Arsipkan',
      destructive: true,
      icon: BmkgIcons.archive,
    );
    if (!ok || !context.mounted) return false;
  }
  return _run(
    context,
    (r) async => r.setStatus(p.id, PocketStatus.archived),
    p.isGoal ? 'Goal dipindahkan ke Arsip.' : 'Kantong dipindahkan ke Arsip.',
    onError: onError,
  );
}

/// Use: pick the source wallet first when the pocket stores in more than one.
Future<void> _usePocket(BuildContext context, Pocket p) async {
  final rows = p.ownAccounts;
  if (rows.isEmpty) return;
  int? accountId = rows.length == 1 ? rows.single.accountId : null;
  accountId ??= await showBmkgBottomSheet<int>(
    context,
    builder: (ctx) => Consumer(
      builder: (ctx, ref, _) {
        final hidden = ref.watch(hideBalanceProvider);
        final c = ctx.bmkg;
        return BmkgSheetBody(
          title: 'Pakai dari dompet mana?',
          children: [
            for (final a in rows)
              BmkgListRow(
                title: a.accountName,
                leading: BmkgIconBadge(icon: BmkgIcons.wallet, fg: c.brandPrimary, bg: c.brandSoft),
                trailing: Text(hidden ? maskedAmount : formatRupiah(a.allocatedAmount), style: BmkgText.bodyStrong(c.textPrimary, true)),
                chevron: false,
                onTap: () => Navigator.pop(ctx, a.accountId),
              ),
          ],
        );
      },
    ),
  );
  if (accountId == null || !context.mounted) return;
  await openTransactionForm(context, presetPocketId: p.id, presetAccountId: accountId);
}

Future<void> _dispatch(BuildContext context, _PocketAction action, Pocket p, PocketsSummary summary) async {
  switch (action) {
    case _PocketAction.topUp:
      await showAllocationSheet(context, p, summary);
    case _PocketAction.withdraw:
      await showAllocationSheet(context, p, summary, withdraw: true);
    case _PocketAction.use:
      await _usePocket(context, p);
    case _PocketAction.edit:
      await showPocketSheet(context, editing: p, summary: summary);
    case _PocketAction.complete:
      await _completeGoal(context, p);
    case _PocketAction.cashOut:
      await showCashOutSheet(context, p, summary);
    case _PocketAction.activate:
      await _activatePocket(context, p);
    case _PocketAction.archive:
      await _archivePocket(context, p);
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

/// "Sesuaikan" on allocation deficit: withdraw from a funded pocket, auto-split for the deficit.
Future<void> _adjustDeficit(BuildContext context, PocketsData d) async {
  final deficit = -toCents(d.summary.freeBalance);
  final funded = d.pockets.where((p) => p.ownAccounts.isNotEmpty && toCents(p.allocated) >= 100).toList();
  if (funded.isEmpty) return;
  final pick = funded.length == 1
      ? funded.first
      : await showBmkgBottomSheet<Pocket>(
          context,
          builder: (c) => _PocketChooser(pockets: funded, deficit: fromCents(deficit)),
        );
  if (pick == null || !context.mounted) return;
  final rupiah = math.min((deficit + 99) ~/ 100, toCents(pick.allocated) ~/ 100);
  await showAllocationSheet(context, pick, d.summary, withdraw: true, amount: '$rupiah');
}

class _PocketChooser extends ConsumerWidget {
  const _PocketChooser({required this.pockets, required this.deficit});
  final List<Pocket> pockets;
  final String deficit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.bmkg;
    final hidden = ref.watch(hideBalanceProvider);
    return BmkgSheetBody(
      title: 'Tarik dana dari kantong mana?',
      children: [
        Text(
          'Kantong Melebihi Saldo ${hidden ? maskedAmount : formatRupiah(deficit)}. Tarik dari kantong untuk menutupnya.',
          style: BmkgText.body(c.textSecondary),
        ),
        const SizedBox(height: 12),
        for (final p in pockets)
          BmkgListRow(
            title: p.name,
            leading: BmkgIconBadge(icon: BmkgIcons.moneyBag, fg: c.brandPrimary, bg: c.brandSoft),
            trailing: Text(hidden ? maskedAmount : formatRupiah(p.allocated), style: BmkgText.bodyStrong(c.textPrimary, true)),
            chevron: false,
            onTap: () => Navigator.pop(context, p),
          ),
      ],
    );
  }
}

/// Summary: 10dp segmented bar `Disisihkan | Aman Dipakai`, plus interactive breakdown between
/// active `Kantong` (budget envelopes) and active `Goals` (target savings).
class _SummaryCard extends ConsumerWidget {
  const _SummaryCard({
    required this.summary,
    required this.pockets,
    required this.activeTab,
    required this.onSelectTab,
  });
  final PocketsSummary summary;
  final List<Pocket> pockets;
  final PocketTab activeTab;
  final ValueChanged<PocketTab> onSelectTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.bmkg;
    final hidden = ref.watch(hideBalanceProvider);
    String money(String v) => hidden ? maskedAmount : formatRupiah(v);
    final total = toCents(summary.totalBalance);
    final allocated = toCents(summary.allocated);
    final deficit = toCents(summary.freeBalance) < 0;
    final percent = total <= 0 ? (allocated > 0 ? 100 : 0) : (allocated * 100 + total ~/ 2) ~/ total;
    final over = total <= 0 ? 100 : math.max(1, percent - 100);
    final activePockets = pocketsFor(pockets, PocketTab.pocket, PocketSubTab.active);
    final activeGoals = pocketsFor(pockets, PocketTab.goal, PocketSubTab.active);
    final pocketCents = activePockets.fold<int>(0, (s, p) => s + toCents(p.allocated));
    final goalCents = activeGoals.fold<int>(0, (s, p) => s + toCents(p.allocated));
    final shownPercent = percent.clamp(0, 100);

    Widget metric(String label, String? pct, String amount, {required Color dot, Color? color}) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Flexible(child: Text(pct == null ? label : '$label · $pct', style: BmkgText.caption(c.textSecondary))),
            ],
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Semantics(
              label: hidden ? 'Nominal disembunyikan' : null,
              excludeSemantics: hidden,
              child: Text(money(amount), style: BmkgText.headingSection(color ?? c.textPrimary)),
            ),
          ),
        ],
      ),
    );

    Widget splitTile({
      required PocketTab tab,
      required String icon,
      required String title,
      required int count,
      required int cents,
    }) {
      final selected = activeTab == tab;
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onSelectTab(tab),
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: selected ? c.brandSoft : c.bgSubtle,
              borderRadius: BorderRadius.circular(BmkgRadius.r12),
              border: Border.all(color: selected ? c.brandPrimary.withValues(alpha: 0.35) : Colors.transparent),
            ),
            child: Row(
              children: [
                BmkgIcon(icon, role: BmkgIconRole.content, size: 18, color: selected ? c.brandPrimary : c.textSecondary),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$title ($count)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BmkgText.caption(selected ? c.brandText : c.textSecondary).copyWith(fontWeight: FontWeight.w600),
                      ),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          hidden ? maskedAmount : formatRupiah(fromCents(cents)),
                          style: BmkgText.caption(c.textPrimary, true).copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return BmkgCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              metric('Disisihkan', deficit ? null : '$shownPercent%', summary.allocated, dot: c.brandPrimary),
              const SizedBox(width: 12),
              metric(
                'Aman Dipakai',
                deficit ? null : '${100 - shownPercent}%',
                summary.freeBalance,
                dot: deficit ? c.expenseFg : c.incomeFg,
                color: deficit ? c.expenseText : null,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Semantics(
            label: deficit ? 'Dana disisihkan melebihi saldo $over persen' : 'Porsi Total Saldo yang disisihkan $shownPercent persen',
            child: SizedBox(
              height: 10,
              child: deficit
                  ? DecoratedBox(
                      decoration: BoxDecoration(color: c.expenseFg, borderRadius: BorderRadius.circular(BmkgRadius.full)),
                      child: const SizedBox.expand(),
                    )
                  : Row(
                      children: [
                        if (shownPercent > 0)
                          Expanded(
                            flex: shownPercent,
                            child: DecoratedBox(
                              decoration: BoxDecoration(color: c.brandPrimary, borderRadius: BorderRadius.circular(BmkgRadius.full)),
                              child: const SizedBox.expand(),
                            ),
                          ),
                        if (shownPercent > 0 && shownPercent < 100) const SizedBox(width: 4),
                        if (shownPercent < 100)
                          Expanded(
                            flex: 100 - shownPercent,
                            child: DecoratedBox(
                              decoration: BoxDecoration(color: c.incomeFg, borderRadius: BorderRadius.circular(BmkgRadius.full)),
                              child: const SizedBox.expand(),
                            ),
                          ),
                      ],
                    ),
            ),
          ),
          if (deficit) ...[const SizedBox(height: 6), Text('Melebihi saldo $over%', style: BmkgText.caption(c.expenseText, true))],
          const SizedBox(height: 12),
          Row(
            children: [
              splitTile(tab: PocketTab.pocket, icon: BmkgIcons.moneyBag, title: 'Pos Kantong', count: activePockets.length, cents: pocketCents),
              const SizedBox(width: 8),
              splitTile(tab: PocketTab.goal, icon: BmkgIcons.target, title: 'Tabungan Goal', count: activeGoals.length, cents: goalCents),
            ],
          ),
        ],
      ),
    );
  }
}

/// Pocket/Goal card (SCR-06, also Goal highlight on SCR-02). Pockets use [BmkgPocketCard];
/// Goals use [BmkgGoalCard] (hero for priority). Actions with null callbacks are omitted.
class PocketTile extends ConsumerWidget {
  const PocketTile({
    super.key,
    required this.pocket,
    this.hero = false,
    this.onTap,
    this.onTopUp,
    this.onWithdraw,
    this.onUse,
    this.onCashOut,
    this.onComplete,
  });
  final Pocket pocket;
  final bool hero;
  final VoidCallback? onTap;
  final VoidCallback? onTopUp;
  final VoidCallback? onWithdraw;
  final VoidCallback? onUse;
  final VoidCallback? onCashOut;
  final VoidCallback? onComplete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.bmkg;
    final p = pocket;
    final hidden = ref.watch(hideBalanceProvider);
    String rp(String v) => hidden ? maskedAmount : formatRupiah(v);
    final badge = _statusBadge(p);
    final accountBadge = pocketAccountBadgeText(p.ownAccounts.map((a) => a.accountName).toList());

    if (!p.isGoal) {
      return BmkgPocketCard(
        name: p.name,
        amountText: rp(p.allocated),
        accountBadgeText: accountBadge,
        statusBadgeText: badge?.text,
        statusBadgeTone: badge?.tone ?? BmkgBadgeTone.neutral,
        statusBadgeIcon: badge?.icon,
        onTap: onTap,
        onTopUp: onTopUp,
        onWithdraw: onWithdraw,
        onUse: onUse,
      );
    }

    if (p.target == null) {
      return BmkgCard(
        onTap: onTap,
        semanticLabel: '${p.name}, ${rp(p.allocated)}',
        child: Row(
          children: [
            BmkgIconBadge(icon: BmkgIcons.target, fg: c.brandPrimary, bg: c.brandSoft),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.bodyStrong(c.textPrimary)),
                      ),
                      if (badge != null) ...[
                        const SizedBox(width: 8),
                        Flexible(
                          child: BmkgBadge(badge.text, tone: badge.tone, icon: badge.icon),
                        ),
                      ],
                      if (p.isPriority) ...[const SizedBox(width: 8), const BmkgBadge('Prioritas', tone: BmkgBadgeTone.brand, icon: BmkgIcons.star)],
                      if (accountBadge != null) ...[const SizedBox(width: 8), Flexible(child: BmkgBadge(accountBadge))],
                    ],
                  ),
                  Text('Goal · tanpa target nominal', style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(rp(p.allocated), style: BmkgText.bodyStrong(c.textPrimary, true)),
          ],
        ),
      );
    }

    final estimate = estimateText(p.estimate);
    final card = BmkgGoalCard(
      name: p.name,
      progress: p.percent / 100,
      amountText: rp(p.allocated),
      targetText: rp(p.target!),
      estimateText: hero ? null : estimate,
      insightText: hero ? estimate : null,
      insightTone: p.estimate?.status == EstimateStatus.insufficient ? BmkgInsightTone.warning : BmkgInsightTone.onTrack,
      isPriority: p.isPriority,
      compact: !hero,
      onTap: onTap,
      accountBadgeText: accountBadge,
      statusBadgeText: badge?.text,
      statusBadgeTone: badge?.tone ?? BmkgBadgeTone.neutral,
      statusBadgeIcon: badge?.icon,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card,
        if (p.reached && onCashOut != null && onComplete != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: BmkgButton(label: 'Cairkan', variant: BmkgButtonVariant.secondary, size: BmkgButtonSize.sm, onPressed: onCashOut),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: BmkgButton(label: 'Tandai sebagai Selesai', size: BmkgButtonSize.sm, onPressed: onComplete),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _Skeleton extends StatelessWidget {
  const _Skeleton();

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Memuat',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const BmkgSkeleton(height: 140, radius: BmkgRadius.r16),
        const SizedBox(height: 24),
        const BmkgSkeleton(height: 20, width: 160),
        const SizedBox(height: 12),
        for (var i = 0; i < 3; i++) ...[const BmkgSkeleton(height: 88, radius: BmkgRadius.r16), const SizedBox(height: 12)],
      ],
    ),
  );
}

// ------------------------------------------------------------------ Pocket Detail Sheet

/// Tapping the card opens detail: header, stored-in wallets, action matrix, allocation history.
Future<void> showPocketDetailSheet(BuildContext context, Pocket pocket, PocketsSummary summary) async {
  final action = await showBmkgBottomSheet<_PocketAction>(
    context,
    builder: (_) => _PocketDetail(pocket: pocket),
  );
  if (action != null && context.mounted) {
    await _dispatch(context, action, pocket, summary);
  }
}

class _PocketDetail extends ConsumerWidget {
  const _PocketDetail({required this.pocket});
  final Pocket pocket;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.bmkg;
    final p = pocket;
    final hidden = ref.watch(hideBalanceProvider);
    String rp(String v) => hidden ? maskedAmount : formatRupiah(v);
    final history = ref.watch(pocketAllocationsProvider(p.id));
    final estimate = estimateText(p.estimate);
    final isGoal = p.isGoal && p.target != null;
    final badge = _statusBadge(p);
    final actions = _actionsFor(p);
    final primary = actions.where((a) => a == _PocketAction.topUp || a == _PocketAction.withdraw || a == _PocketAction.use).toList();
    final secondary = actions.where((a) => !primary.contains(a)).toList();
    return BmkgSheetBody(
      title: p.name,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (isGoal)
              BmkgProgressRing(progress: p.percent / 100, size: 78, strokeWidth: 7)
            else
              BmkgIconBadge(icon: p.isGoal ? BmkgIcons.target : BmkgIcons.moneyBag, fg: c.brandPrimary, bg: c.brandSoft, size: 56),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(rp(p.allocated), style: BmkgText.amountDisplay(c.textPrimary)),
                  ),
                  const SizedBox(height: 2),
                  if (isGoal) ...[
                    Text('dari target ${rp(p.target!)}', style: BmkgText.caption(c.textSecondary, true)),
                  ] else
                    Text(p.isGoal ? 'Goal · tanpa target nominal' : 'Kantong Biasa · tanpa target', style: BmkgText.caption(c.textSecondary)),
                  if (badge != null || p.isPriority)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          if (badge != null) BmkgBadge(badge.text, tone: badge.tone, icon: badge.icon),
                          if (p.isPriority) const BmkgBadge('Prioritas', tone: BmkgBadgeTone.brand, icon: BmkgIcons.star),
                        ],
                      ),
                    ),
                  if (estimate != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(estimate, style: BmkgText.caption(p.estimate?.status == EstimateStatus.insufficient ? c.warningText : c.brandText)),
                    ),
                  if (p.isGoal && p.monthlyTarget != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text('Target per Bulan ${hidden ? maskedAmount : formatRupiah(p.monthlyTarget!)}', style: BmkgText.caption(c.textSecondary, true)),
                    ),
                  if (p.isGoal && p.targetDate != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        'Tanggal target ${p.targetDate!.day} ${monthsShort[p.targetDate!.month - 1]} ${p.targetDate!.year}',
                        style: BmkgText.caption(c.textSecondary),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text('Tersimpan di', style: BmkgText.bodyStrong(c.textPrimary)),
        const SizedBox(height: 4),
        if (p.accounts.isEmpty)
          Text('Belum ada dana tersisih.', style: BmkgText.body(c.textSecondary))
        else
          for (final a in p.accounts)
            BmkgListRow(
              title: a.accountName,
              leading: const _ActionIcon(BmkgIcons.wallet),
              trailing: Text(rp(a.allocatedAmount), style: BmkgText.bodyStrong(c.textPrimary, true)),
              chevron: false,
            ),
        const SizedBox(height: 16),
        if (p.isLocked)
          const BmkgCallout(
            tone: BmkgTone.info,
            title: 'Goal terkunci',
            message: 'Goal ini sudah dicairkan dan terkunci. Riwayatnya tetap bisa dilihat, tetapi tidak bisa diubah lagi.',
          )
        else ...[
          if (primary.isNotEmpty)
            Row(
              children: [
                for (var i = 0; i < primary.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: BmkgButton(
                      label: _actionLabel(primary[i]),
                      variant: primary[i] == _PocketAction.topUp ? BmkgButtonVariant.primary : BmkgButtonVariant.secondary,
                      onPressed: () => Navigator.pop(context, primary[i]),
                    ),
                  ),
                ],
              ],
            ),
          for (final a in secondary)
            BmkgListRow(
              title: _actionLabel(a),
              destructive: a == _PocketAction.archive,
              leading: _ActionIcon(switch (a) {
                _PocketAction.edit => BmkgIcons.pen,
                _PocketAction.complete => BmkgIcons.checkCircle,
                _PocketAction.cashOut => BmkgIcons.moneyBag,
                _PocketAction.activate => BmkgIcons.refresh,
                _ => BmkgIcons.archive,
              }, destructive: a == _PocketAction.archive),
              onTap: () => Navigator.pop(context, a),
            ),
        ],
        const SizedBox(height: 16),
        Text('Riwayat alokasi', style: BmkgText.caption(c.textSecondary)),
        const SizedBox(height: 8),
        switch (history) {
          AsyncValue(:final value?) when value.isEmpty => Text('Belum ada alokasi.', style: BmkgText.body(c.textSecondary)),
          AsyncValue(:final value?) => Column(
            children: [
              for (final a in value.take(5))
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 36),
                  child: Row(
                    children: [
                      BmkgIcon(a.allocate ? BmkgIcons.arrowRightUp : BmkgIcons.arrowLeftDown, size: 16, color: a.allocate ? c.incomeFg : c.expenseFg),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(a.allocate ? 'Diisi' : 'Ditarik', style: BmkgText.body(c.textPrimary)),
                            if (a.note != null && a.note!.isNotEmpty)
                              Text(
                                a.note!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400),
                              ),
                          ],
                        ),
                      ),
                      Text('${a.allocate ? '+' : '-'}${rp(a.amount)}', style: BmkgText.bodyStrong(a.allocate ? c.incomeText : c.expenseText, true)),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 48,
                        child: Text(
                          '${a.createdAt.day} ${monthsShort[a.createdAt.month - 1]}',
                          textAlign: TextAlign.end,
                          style: BmkgText.caption(c.textSecondary, true),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          AsyncValue(:final error?) => Text(_maskedError(hidden, ApiException.from(error).message), style: BmkgText.body(c.textSecondary)),
          _ => const BmkgSkeleton(height: 56),
        },
      ],
    );
  }
}

// ------------------------------------------------------------------ Multi-wallet picker

/// Picker state shared by create/top-up (source wallets) and withdraw (storing wallets).
class _PickerState {
  _PickerState() {
    total.addListener(() => onChanged?.call());
  }
  VoidCallback? onChanged;
  bool auto = false;
  final selected = <int>{};
  final _amounts = <int, TextEditingController>{};
  final total = TextEditingController();

  /// Exact stored amounts (Tarik Semua with cents); cleared when the row text is edited away.
  final exact = <int, String>{};

  TextEditingController controllerFor(int id) => _amounts.putIfAbsent(id, () {
    final ctl = TextEditingController();
    ctl.addListener(() {
      final ex = exact[id];
      if (ex != null && ctl.text != groupThousands(ex.split('.').first)) exact.remove(id);
      onChanged?.call();
    });
    return ctl;
  });

  int typedCents(int id) => exact.containsKey(id) ? toCents(exact[id]!) : toCents(parseRupiahInput(_amounts[id]?.text ?? '') ?? '0');
  int get totalTypedCents => toCents(parseRupiahInput(total.text) ?? '0');
  bool get hasInput => totalTypedCents > 0 || selected.any((id) => typedCents(id) > 0);
  String snapshot() =>
      '${auto ? 'auto' : 'per'}|${(selected.toList()..sort()).join(',')}|${total.text}|${_amounts.entries.map((e) => '${e.key}:${e.value.text}').join(',')}|$exact';

  void dispose() {
    total.dispose();
    for (final c in _amounts.values) {
      c.dispose();
    }
  }
}

typedef _PickerResult = ({List<({int accountId, String amount})> rows, int totalCents, bool valid});

_PickerResult _splitResult(_PickerState state, List<({int id, int capCents})> caps) {
  // Sweep C7-i: a selected wallet that vanished from the eligible list (archived/removed
  // after a refresh) makes the result invalid instead of dropping silently from the save.
  final capIds = caps.map((c) => c.id).toSet();
  final hasStaleSelection = state.selected.any((id) => !capIds.contains(id));
  if (state.auto) {
    final chosen = caps.where((c) => state.selected.contains(c.id)).toList();
    final total = state.totalTypedCents;
    final capSum = chosen.fold(0, (sum, c) => sum + math.max(0, c.capCents));
    final parts = splitAllocation(total, [for (final c in chosen) c.capCents]);
    return (
      rows: [
        for (var i = 0; i < chosen.length; i++)
          if (parts[i] > 0) (accountId: chosen[i].id, amount: _amountString(parts[i])),
      ],
      totalCents: total,
      valid: total <= capSum && !hasStaleSelection,
    );
  }
  var valid = true;
  var total = 0;
  final rows = <({int accountId, String amount})>[];
  for (final c in caps) {
    if (!state.selected.contains(c.id)) continue;
    final typed = state.typedCents(c.id);
    total += typed;
    if (typed <= 0 || typed > c.capCents) valid = false;
    if (typed > 0) rows.add((accountId: c.id, amount: state.exact[c.id] ?? _amountString(typed)));
  }
  return (rows: rows, totalCents: total, valid: valid && !hasStaleSelection);
}

Widget _modeChips(_PickerState state, VoidCallback onChanged) => BmkgSegmentControl<bool>(
  segments: const [
    BmkgSegment(value: false, label: 'Per Dompet'),
    BmkgSegment(value: true, label: 'Bagi Otomatis'),
  ],
  selected: state.auto,
  onChanged: (v) {
    state.auto = v;
    onChanged();
  },
);

Widget _walletCheckRow(
  BuildContext context, {
  required String name,
  required String subtitle,
  required bool selected,
  required bool enabled,
  required ValueChanged<bool> onToggle,
}) {
  final c = context.bmkg;
  return Semantics(
    checked: selected,
    enabled: enabled,
    label: '$name, $subtitle',
    excludeSemantics: true,
    onTap: enabled ? () => onToggle(!selected) : null,
    child: InkWell(
      onTap: enabled ? () => onToggle(!selected) : null,
      borderRadius: BorderRadius.circular(BmkgRadius.r12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Checkbox(value: selected, onChanged: enabled ? (v) => onToggle(v ?? false) : null),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.bodyStrong(enabled ? c.textPrimary : c.textMuted)),
                  Text(subtitle, style: BmkgText.caption(c.textSecondary, true).copyWith(fontWeight: FontWeight.w400)),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Source wallet picker for create/top-up. Parent watches accountsProvider too for save gating.
Widget _walletPickerSection({
  required BuildContext context,
  required WidgetRef ref,
  required _PickerState state,
  required String label,
  required String totalLabel,
  required bool hidden,
  required bool submitted,
  required VoidCallback onChanged,
}) {
  state.onChanged = onChanged;
  final c = context.bmkg;
  String rp(String v) => hidden ? maskedAmount : formatRupiah(v);
  String rpCents(int cents) => hidden ? maskedAmount : formatRupiah(fromCents(cents));
  final accountsAsync = ref.watch(accountsProvider);
  final allAccounts = accountsAsync.value?.accounts;
  final accounts = allAccounts?.where((a) => !a.isArchived).toList();
  // Sweep C7-i: selected wallets that became archived stay visible (deselectable) and a
  // selected wallet that disappeared entirely is called out with a way to clear it.
  final archivedSelected = allAccounts?.where((a) => a.isArchived && state.selected.contains(a.id)).toList() ?? const <Account>[];
  final unknownSelected = allAccounts == null ? const <int>{} : state.selected.where((id) => !allAccounts.any((a) => a.id == id)).toSet();
  final result = accounts == null ? null : _splitResult(state, [for (final a in accounts) (id: a.id, capCents: toCents(a.unallocatedAmount))]);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label, style: BmkgText.bodyStrong(c.textPrimary)),
      const SizedBox(height: 8),
      _modeChips(state, onChanged),
      const SizedBox(height: 8),
      if (accountsAsync.hasError && accounts == null)
        BmkgCallout(
          tone: BmkgTone.error,
          title: 'Dompet belum bisa dimuat',
          message: _maskedError(hidden, ApiException.from(accountsAsync.error!).message),
          actionLabel: 'Coba Lagi',
          onAction: () => ref.invalidate(accountsProvider),
        )
      else if (accounts == null)
        const BmkgSkeleton(height: 96)
      else if (accounts.isEmpty && archivedSelected.isEmpty && unknownSelected.isEmpty) ...[
        const BmkgCallout(tone: BmkgTone.warning, title: 'Belum ada dompet aktif', message: 'Belum ada dompet aktif untuk menyimpan alokasi.'),
        const SizedBox(height: 8),
        BmkgButton(label: 'Tambah Dompet', variant: BmkgButtonVariant.secondary, onPressed: () => showAccountSheet(context)),
      ] else ...[
        if (state.auto) ...[
          BmkgAmountField(key: const ValueKey('picker-total'), controller: state.total, label: totalLabel, onChanged: (_) => onChanged()),
          const SizedBox(height: 8),
        ],
        if (unknownSelected.isNotEmpty) ...[
          BmkgCallout(
            tone: BmkgTone.warning,
            title: 'Dompet terpilih tidak tersedia',
            message: 'Dompet yang kamu pilih sudah tidak tersedia dan tidak ikut disimpan. Batalkan pilihannya untuk melanjutkan.',
            actionLabel: 'Batalkan Pilihan',
            onAction: () {
              state.selected.removeAll(unknownSelected);
              onChanged();
            },
          ),
          const SizedBox(height: 8),
        ],
        for (final a in archivedSelected) ...[
          _walletCheckRow(
            context,
            name: a.name,
            subtitle: 'Diarsipkan · tidak ikut disimpan, batalkan pilihannya',
            selected: true,
            enabled: true,
            onToggle: (v) {
              if (!v) state.selected.remove(a.id);
              onChanged();
            },
          ),
        ],
        for (final a in accounts) ...[
          Builder(
            builder: (_) {
              final free = toCents(a.unallocatedAmount);
              final selectedNow = state.selected.contains(a.id);
              // Sweep C7-i: a selected wallet whose free balance fell to <= 0 can always be deselected.
              final enabled = free > 0 || selectedNow;
              final selected = state.selected.contains(a.id);
              final typed = state.typedCents(a.id);
              final error = !state.auto && selected
                  ? (typed > free
                        ? 'Melebihi saldo bebas ${a.name} (maks. ${rpCents(math.max(0, free))}).'
                        : (submitted && typed <= 0 ? 'Isi nominal untuk ${a.name} atau batalkan pilihannya.' : null))
                  : null;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _walletCheckRow(
                    context,
                    name: a.name,
                    subtitle: 'Saldo bebas ${free <= 0 && !hidden ? formatRupiah(a.unallocatedAmount) : rp(a.unallocatedAmount)}',
                    selected: selected,
                    enabled: enabled,
                    onToggle: (v) {
                      v ? state.selected.add(a.id) : state.selected.remove(a.id);
                      onChanged();
                    },
                  ),
                  if (selected && !state.auto)
                    Padding(
                      padding: const EdgeInsets.only(left: 48, bottom: 8),
                      child: BmkgAmountField(
                        key: ValueKey('picker-amount-${a.id}'),
                        controller: state.controllerFor(a.id),
                        label: 'Nominal dari ${a.name}',
                        errorText: error,
                        onChanged: (_) => onChanged(),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
        if (state.auto && result != null) ...[
          for (final row in result.rows)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('${accounts.where((a) => a.id == row.accountId).first.name} — ${rp(row.amount)}', style: BmkgText.caption(c.textSecondary, true)),
            ),
          if (!result.valid)
            BmkgFieldError(
              'Total saldo bebas dompet terpilih hanya ${rpCents(accounts.where((a) => state.selected.contains(a.id)).fold(0, (s, a) => s + math.max(0, toCents(a.unallocatedAmount))))}. Kurangi nominal atau pilih dompet lain.',
            ),
        ],
      ],
      const SizedBox(height: 8),
      Text('Total disisihkan ${rpCents(result?.totalCents ?? 0)}', style: BmkgText.bodyStrong(c.textPrimary, true)),
    ],
  );
}

/// Withdraw rows: wallets storing this pocket, placeholder shown disabled.
Widget _withdrawSection({
  required BuildContext context,
  required Pocket pocket,
  required _PickerState state,
  required bool hidden,
  required bool submitted,
  required VoidCallback onChanged,
}) {
  state.onChanged = onChanged;
  final c = context.bmkg;
  String rp(String v) => hidden ? maskedAmount : formatRupiah(v);
  String rpCents(int cents) => hidden ? maskedAmount : formatRupiah(fromCents(cents));
  final result = _splitResult(state, [for (final a in pocket.ownAccounts) (id: a.accountId, capCents: toCents(a.allocatedAmount))]);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('Dompet Sumber', style: BmkgText.bodyStrong(c.textPrimary)),
      const SizedBox(height: 8),
      _modeChips(state, onChanged),
      const SizedBox(height: 8),
      if (state.auto) ...[
        BmkgAmountField(key: const ValueKey('picker-total'), controller: state.total, label: 'Nominal ditarik', onChanged: (_) => onChanged()),
        const SizedBox(height: 8),
      ],
      for (final a in pocket.accounts) ...[
        if (a.accountId <= 0)
          _walletCheckRow(
            context,
            name: a.accountName,
            subtitle: 'Tidak tersedia · ${rp(a.allocatedAmount)}',
            selected: false,
            enabled: false,
            onToggle: (_) {},
          )
        else
          Builder(
            builder: (_) {
              final cap = toCents(a.allocatedAmount);
              final selected = state.selected.contains(a.accountId);
              final typed = state.typedCents(a.accountId);
              final error = !state.auto && selected
                  ? (typed > cap
                        ? 'Melebihi isi kantong di ${a.accountName} (maks. ${rpCents(cap)}).'
                        : (submitted && typed <= 0 ? 'Isi nominal untuk ${a.accountName} atau batalkan pilihannya.' : null))
                  : null;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _walletCheckRow(
                    context,
                    name: a.accountName,
                    subtitle: 'Tersimpan ${rp(a.allocatedAmount)}',
                    selected: selected,
                    enabled: true,
                    onToggle: (v) {
                      v ? state.selected.add(a.accountId) : state.selected.remove(a.accountId);
                      onChanged();
                    },
                  ),
                  if (selected && !state.auto)
                    Padding(
                      padding: const EdgeInsets.only(left: 48, bottom: 8),
                      child: BmkgAmountField(
                        key: ValueKey('picker-amount-${a.accountId}'),
                        controller: state.controllerFor(a.accountId),
                        label: 'Nominal dari ${a.accountName}',
                        errorText: error,
                        onChanged: (_) => onChanged(),
                      ),
                    ),
                ],
              );
            },
          ),
      ],
      if (state.auto) ...[
        for (final row in result.rows)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '${pocket.ownAccounts.where((a) => a.accountId == row.accountId).first.accountName} — ${rp(row.amount)}',
              style: BmkgText.caption(c.textSecondary, true),
            ),
          ),
        if (!result.valid)
          BmkgFieldError(
            'Total saldo bebas dompet terpilih hanya ${rpCents(pocket.ownAccounts.where((a) => state.selected.contains(a.accountId)).fold(0, (s, a) => s + toCents(a.allocatedAmount)))}. Kurangi nominal atau pilih dompet lain.',
          ),
      ],
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(child: Text('Total ditarik ${rpCents(result.totalCents)}', style: BmkgText.bodyStrong(c.textPrimary, true))),
          BmkgButton(
            label: 'Tarik Semua',
            variant: BmkgButtonVariant.secondary,
            size: BmkgButtonSize.sm,
            expand: false,
            onPressed: () {
              state.auto = false;
              for (final a in pocket.ownAccounts) {
                state.selected.add(a.accountId);
                state.controllerFor(a.accountId).text = groupThousands(a.allocatedAmount.split('.').first);
                state.exact[a.accountId] = a.allocatedAmount;
              }
              onChanged();
            },
          ),
        ],
      ),
    ],
  );
}

// ------------------------------------------------------------------ Isi / Tarik

/// Multi-wallet top-up/withdraw sheet; direction is fixed by the opening button.
Future<void> showAllocationSheet(BuildContext context, Pocket pocket, PocketsSummary summary, {bool withdraw = false, String? amount}) =>
    showBmkgBottomSheet<void>(
      context,
      builder: (_) => _AllocationForm(pocket: pocket, summary: summary, withdraw: withdraw, amount: amount),
    );

class _AllocationForm extends ConsumerStatefulWidget {
  const _AllocationForm({required this.pocket, required this.summary, required this.withdraw, this.amount});
  final Pocket pocket;
  final PocketsSummary summary;
  final bool withdraw;
  final String? amount;

  @override
  ConsumerState<_AllocationForm> createState() => _AllocationFormState();
}

class _AllocationFormState extends ConsumerState<_AllocationForm> {
  final _picker = _PickerState();
  final _note = TextEditingController();
  bool _saving = false;
  bool _submitted = false;
  ApiException? _error;
  List<Account>? _accountsCache;

  @override
  void initState() {
    super.initState();
    if (widget.withdraw && widget.amount != null) {
      _picker.auto = true;
      _picker.total.text = groupThousands(widget.amount!);
      _picker.selected.addAll(widget.pocket.ownAccounts.map((a) => a.accountId));
    }
  }

  @override
  void dispose() {
    _picker.dispose();
    _note.dispose();
    super.dispose();
  }

  _PickerResult? _result() {
    if (widget.withdraw) {
      return _splitResult(_picker, [for (final a in widget.pocket.ownAccounts) (id: a.accountId, capCents: toCents(a.allocatedAmount))]);
    }
    final accounts = _accountsCache?.where((a) => !a.isArchived).toList();
    if (accounts == null) return null;
    return _splitResult(_picker, [for (final a in accounts) (id: a.id, capCents: toCents(a.unallocatedAmount))]);
  }

  Future<void> _save() async {
    if (_saving) return;
    final result = _result();
    setState(() => _submitted = true);
    if (result == null || !result.valid || result.totalCents <= 0 || result.rows.isEmpty) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(pocketsRepositoryProvider).move(widget.pocket.id, allocate: !widget.withdraw, allocations: result.rows, note: _note.text);
      refreshAfterWrite(ref);
      if (!mounted) return;
      final p = widget.pocket;
      final toast = !widget.withdraw
          ? '${p.name} berhasil diisi.'
          : (p.isGoal && p.status == PocketStatus.completed ? '${p.name} kembali aktif.' : 'Dana ditarik dari ${p.name}.');
      Navigator.pop(context);
      showBmkgToast(context, message: toast);
    } on ApiException catch (e) {
      if (_conflictCodes.contains(e.code)) refreshAfterWrite(ref);
      if (mounted && e.status != 401) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final p = widget.pocket;
    final hidden = ref.watch(hideBalanceProvider);
    String rp(String v) => hidden ? maskedAmount : formatRupiah(v);
    if (!widget.withdraw) _accountsCache = ref.watch(accountsProvider).value?.accounts ?? _accountsCache;
    final accountsAsync = widget.withdraw ? null : ref.watch(accountsProvider);
    final result = _result();
    final total = result?.totalCents ?? 0;
    final freeAfter = toCents(widget.summary.freeBalance) + (widget.withdraw ? total : -total);
    final error = _error;
    final blocked = !widget.withdraw && accountsAsync != null && accountsAsync.value == null;
    void changed() {
      if (mounted) setState(() {});
    }

    return BmkgSheetBody(
      title: widget.withdraw ? 'Tarik dari ${p.name}' : 'Isi ${p.name}',
      children: [
        Text(
          widget.withdraw ? 'Isi kantong saat ini ${rp(p.allocated)}' : 'Aman Dipakai saat ini ${rp(widget.summary.freeBalance)}',
          style: BmkgText.caption(c.textSecondary, true),
        ),
        const SizedBox(height: 12),
        if (error != null) ...[
          BmkgCallout(
            tone: BmkgTone.error,
            title: _maskedError(hidden, error.title ?? (error.isNetwork ? 'Server tidak terjangkau' : 'Gagal menyimpan alokasi')),
            message: hidden ? maskRupiahIn(error.message) : error.message,
            actionLabel: error.isRetryable ? 'Coba Lagi' : null,
            onAction: _save,
          ),
          const SizedBox(height: 16),
        ],
        if (widget.withdraw)
          _withdrawSection(context: context, pocket: p, state: _picker, hidden: hidden, submitted: _submitted, onChanged: changed)
        else
          _walletPickerSection(
            context: context,
            ref: ref,
            state: _picker,
            label: 'Dompet Sumber',
            totalLabel: 'Nominal diisi',
            hidden: hidden,
            submitted: _submitted,
            onChanged: changed,
          ),
        if (_submitted && (result == null || result.totalCents <= 0)) BmkgFieldError('Masukkan nominal lebih dari 0.'),
        const SizedBox(height: 12),
        BmkgTextField(
          key: const ValueKey('allocation-note'),
          label: 'Catatan (opsional)',
          controller: _note,
          maxLength: 255,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (_) => changed(),
        ),
        const SizedBox(height: 12),
        Text(
          'Aman Dipakai jadi ${rp(fromCents(freeAfter))}. Saldo dompet tidak berubah (penyisihan virtual).',
          style: BmkgText.caption(c.textSecondary, true).copyWith(fontWeight: FontWeight.w400),
        ),
        if (widget.withdraw && p.isGoal && p.status == PocketStatus.completed && !p.isLocked) ...[
          const SizedBox(height: 12),
          const BmkgCallout(tone: BmkgTone.warning, title: 'Goal selesai', message: 'Menarik dana akan mengaktifkan Goal ini lagi.'),
        ],
        const SizedBox(height: 24),
        BmkgButton(label: widget.withdraw ? 'Tarik Dana' : 'Isi Kantong', loading: _saving, onPressed: blocked ? null : _save),
      ],
    );
  }
}

// ------------------------------------------------------------------ Cash out Goal

Future<void> showCashOutSheet(BuildContext context, Pocket pocket, PocketsSummary summary) =>
    showBmkgBottomSheet<void>(context, builder: (_) => _CashOutForm(pocket: pocket));

class _CashOutForm extends ConsumerStatefulWidget {
  const _CashOutForm({required this.pocket});
  final Pocket pocket;

  @override
  ConsumerState<_CashOutForm> createState() => _CashOutFormState();
}

class _CashOutFormState extends ConsumerState<_CashOutForm> {
  late final _note = TextEditingController(text: 'Pencairan Goal: ${widget.pocket.name}');
  int? _categoryId;
  bool _categoryInit = false;
  bool _saving = false;
  ApiException? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickCategory(List<Category> all) async {
    final options = all.where((k) => k.type == CategoryType.expense && !k.isArchived && k.icon != 'admin').toList();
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

  Future<void> _save({required bool zero}) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await ref.read(pocketsRepositoryProvider).cashOut(widget.pocket.id, categoryId: zero ? null : _categoryId, note: zero ? null : _note.text);
      refreshAfterWrite(ref);
      if (!mounted) return;
      Navigator.pop(context);
      showBmkgToast(
        context,
        message: zero ? 'Goal dicairkan dan terkunci.' : 'Goal dicairkan. ${result.createdTransactionIds.length} transaksi keluar dicatat.',
      );
    } on ApiException catch (e) {
      if (_conflictCodes.contains(e.code)) refreshAfterWrite(ref);
      if (mounted && e.status != 401) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final p = widget.pocket;
    final hidden = ref.watch(hideBalanceProvider);
    String rp(String v) => hidden ? maskedAmount : formatRupiah(v);
    final accountsAsync = ref.watch(accountsProvider);
    final categoriesAsync = ref.watch(categoriesProvider);
    final categories = categoriesAsync.value ?? const <Category>[];
    if (!_categoryInit && categoriesAsync.hasValue) {
      _categoryInit = true;
      _categoryId = autoCategoryFor(CategoryType.expense, p.name, categories)?.id;
    }
    final zero = toCents(p.allocated) <= 0;
    final hasPlaceholder = p.accounts.any((a) => a.accountId <= 0);
    final accounts = accountsAsync.value?.accounts;
    ({PocketAccountAllocation row, Account? account})? shortfall;
    if (!zero && accounts != null) {
      for (final row in p.ownAccounts) {
        final account = accounts.where((a) => a.id == row.accountId).firstOrNull;
        if (account == null || toCents(account.balance) < toCents(row.allocatedAmount)) {
          shortfall = (row: row, account: account);
          break;
        }
      }
    }
    final loading = accountsAsync.value == null || (!zero && categoriesAsync.value == null);
    final loadError = accountsAsync.hasError && accounts == null
        ? accountsAsync.error
        : (!zero && categoriesAsync.hasError && categoriesAsync.value == null ? categoriesAsync.error : null);
    final canSave = !loading && loadError == null && !hasPlaceholder && shortfall == null && (zero || _categoryId != null);
    final error = _error;
    final category = categories.where((k) => k.id == _categoryId).firstOrNull;
    return BmkgSheetBody(
      title: 'Cairkan ${p.name}?',
      children: [
        Text(rp(p.allocated), style: BmkgText.amountDisplay(c.textPrimary)),
        const SizedBox(height: 8),
        for (final a in p.ownAccounts)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text('• ${a.accountName}: ${rp(a.allocatedAmount)}', style: BmkgText.body(c.textSecondary, true)),
          ),
        const SizedBox(height: 16),
        if (error != null) ...[
          BmkgCallout(
            tone: BmkgTone.error,
            title: _maskedError(hidden, error.title ?? 'Gagal mencairkan Goal'),
            message: hidden ? maskRupiahIn(error.message) : error.message,
            actionLabel: error.isRetryable ? 'Coba Lagi' : null,
            onAction: () => _save(zero: zero),
          ),
          const SizedBox(height: 16),
        ],
        if (hasPlaceholder) ...[
          const BmkgCallout(
            tone: BmkgTone.error,
            title: 'Alokasi tidak terhubung',
            message: 'Sebagian alokasi tidak terhubung ke dompetmu, jadi dana itu belum bisa dicairkan.',
          ),
          const SizedBox(height: 16),
        ],
        if (loadError != null) ...[
          BmkgCallout(
            tone: BmkgTone.error,
            title: 'Data belum bisa dimuat',
            message: _maskedError(hidden, ApiException.from(loadError).message),
            actionLabel: 'Coba Lagi',
            onAction: () {
              ref.invalidate(accountsProvider);
              ref.invalidate(categoriesProvider);
            },
          ),
          const SizedBox(height: 16),
        ],
        if (shortfall != null) ...[
          BmkgCallout(
            tone: BmkgTone.warning,
            title: 'Saldo tidak cukup',
            message:
                'Saldo ${shortfall.row.accountName} tidak cukup untuk mencairkan alokasi ${rp(shortfall.row.allocatedAmount)}. Tambah saldo atau tarik sebagian alokasi dulu, lalu coba lagi.',
          ),
          const SizedBox(height: 16),
        ],
        if (!zero) ...[
          BmkgSelectorCard(label: 'Kategori', value: category?.name ?? 'Pilih', onTap: _saving ? null : () => _pickCategory(categories)),
          const SizedBox(height: 12),
          BmkgTextField(label: 'Catatan', controller: _note, maxLength: 255, textCapitalization: TextCapitalization.sentences),
          const SizedBox(height: 12),
          Text(
            'Transaksi keluar akan dicatat otomatis per dompet sumber, saldo dompet berkurang, dan Goal pindah ke Selesai dalam kondisi terkunci. Aman Dipakai tidak terpotong dua kali.',
            style: BmkgText.body(c.textSecondary),
          ),
        ] else
          Text('Tidak ada transaksi yang dicatat. Goal pindah ke Selesai dalam kondisi terkunci.', style: BmkgText.body(c.textSecondary)),
        const SizedBox(height: 24),
        BmkgButton(
          label: 'Cairkan',
          loading: _saving,
          onPressed: canSave ? () => _save(zero: zero) : null,
        ),
        const SizedBox(height: 8),
        BmkgButton(label: 'Batal', variant: BmkgButtonVariant.secondary, onPressed: _saving ? null : () => Navigator.pop(context)),
      ],
    );
  }
}

// ------------------------------------------------------------------ Create / Edit Pocket & Goal

/// Create/Edit with locked [kind]: from the active tab when creating, from existing data when editing.
Future<void> showPocketSheet(BuildContext context, {Pocket? editing, PocketKind kind = PocketKind.pocket, PocketsSummary? summary}) {
  if (editing != null && editing.isLocked) return Future.value();
  return showBmkgFormSheet<void>(
    context,
    builder: (_, dirty) => _PocketForm(editing: editing, kind: editing?.kind ?? kind, summary: summary, dirtyState: dirty),
  );
}

class _PocketForm extends ConsumerStatefulWidget {
  const _PocketForm({this.editing, required this.kind, this.summary, this.dirtyState});
  final Pocket? editing;
  final PocketKind kind;
  final PocketsSummary? summary;
  final SheetDirtyState? dirtyState;

  @override
  ConsumerState<_PocketForm> createState() => _PocketFormState();
}

class _PocketFormState extends ConsumerState<_PocketForm> {
  final _formKey = GlobalKey<FormState>();
  late final Pocket? _old = widget.editing;
  late final PocketKind _kind = widget.kind;
  late final _name = TextEditingController(text: _old?.name ?? '');
  late final _target = TextEditingController(text: _old?.target == null ? '' : groupThousands(_old!.target!.split('.').first));
  late final _monthly = TextEditingController(text: _old?.monthlyTarget == null ? '' : groupThousands(_old!.monthlyTarget!.split('.').first));
  bool _targetEdited = false;
  bool _monthlyEdited = false;
  late String _targetLastText = _target.text;
  late String _monthlyLastText = _monthly.text;
  late DateTime? _manualDate = _old?.targetDate;
  DateTime? _lastAutoDate;
  bool _wasLocked = false;
  late bool _priority = _old?.isPriority ?? false;
  final _picker = _PickerState();
  // Edit absolute rows.
  final _editAmounts = <int, TextEditingController>{};
  final _editEdited = <int>{};
  final _editLastText = <int, String>{};
  bool _saving = false;
  bool _submitted = false;
  ApiException? _error;
  List<Account>? _accountsCache;
  late final String _initial;

  bool get _isGoal => _kind == PocketKind.goal;
  bool get _editing => _old != null;

  String _snapshot() => [
    _name.text,
    _target.text,
    _monthly.text,
    _manualDate?.toIso8601String() ?? '',
    '$_priority',
    _editing ? _editEdited.map((id) => '$id:${_editAmounts[id]?.text}').join(',') : _picker.snapshot(),
  ].join('|');
  bool get _dirty => _snapshot() != _initial;

  @override
  void initState() {
    super.initState();
    _picker.onChanged = _syncAutoDate;
    for (final ctl in [_name, _target, _monthly]) {
      ctl.addListener(_syncAutoDate);
    }
    // Text changes only: tapping the field (selection change) must not count as an edit,
    // so stored cents survive untouched.
    _target.addListener(() {
      if (_target.text != _targetLastText) {
        _targetLastText = _target.text;
        _targetEdited = true;
      }
    });
    _monthly.addListener(() {
      if (_monthly.text != _monthlyLastText) {
        _monthlyLastText = _monthly.text;
        _monthlyEdited = true;
      }
    });
    _syncAutoDate(notify: false);
    _initial = _snapshot();
  }

  @override
  void dispose() {
    _name.dispose();
    _target.dispose();
    _monthly.dispose();
    _picker.dispose();
    for (final c in _editAmounts.values) {
      c.dispose();
    }
    super.dispose();
  }

  int get _targetCents => toCents(parseRupiahInput(_target.text) ?? '0');
  int get _monthlyCents => toCents(parseRupiahInput(_monthly.text) ?? '0');

  /// Allocation total after this form: picker total (create) or absolute rows sum (edit).
  int get _allocatedFormCents {
    if (!_editing) {
      final accounts = _accountsCache?.where((a) => !a.isArchived).toList();
      if (accounts == null) {
        return _picker.auto ? _picker.totalTypedCents : _picker.selected.fold(0, (s, id) => s + _picker.typedCents(id));
      }
      return _splitResult(_picker, [for (final a in accounts) (id: a.id, capCents: toCents(a.unallocatedAmount))]).totalCents;
    }
    var sum = 0;
    for (final row in _old!.accounts.where((a) => a.accountId > 0)) {
      sum += _editRowCents(row.accountId);
    }
    // Rows for wallets without a stored allocation yet.
    for (final id in _editAmounts.keys) {
      if (!_old.accounts.any((a) => a.accountId == id)) sum += _editRowCents(id);
    }
    return sum;
  }

  ({DateTime? date, int months, bool tooSmall})? get _auto {
    if (!_isGoal || _monthlyCents <= 0 || _targetCents <= 0) return null;
    return autoTargetDate(targetCents: _targetCents, allocatedCents: _allocatedFormCents, monthlyCents: _monthlyCents, today: jakartaToday());
  }

  bool get _dateLocked => _auto != null && !_auto!.tooSmall;

  void _syncAutoDate({bool notify = true}) {
    final auto = _auto;
    if (auto != null && !auto.tooSmall) {
      _lastAutoDate = auto.date;
      _wasLocked = true;
    } else if (_wasLocked && _monthlyCents <= 0) {
      // Unlocking keeps the last auto date as a manual date.
      _manualDate = _lastAutoDate ?? _manualDate;
      _wasLocked = false;
    }
    if (notify && mounted) setState(() {});
  }

  TextEditingController _editController(int accountId) => _editAmounts.putIfAbsent(accountId, () {
    final stored = _old!.allocationFor(accountId);
    final ctl = TextEditingController(text: groupThousands(stored.split('.').first));
    _editLastText[accountId] = ctl.text;
    ctl.addListener(() {
      if (ctl.text != _editLastText[accountId]) {
        _editLastText[accountId] = ctl.text;
        _editEdited.add(accountId);
      }
      _syncAutoDate();
    });
    return ctl;
  });

  int _editRowCents(int accountId) {
    if (!_editEdited.contains(accountId)) return toCents(_old!.allocationFor(accountId));
    return toCents(parseRupiahInput(_editAmounts[accountId]?.text ?? '') ?? '0');
  }

  String? _editRowError(Account a) {
    final initial = toCents(_old!.allocationFor(a.id));
    final value = _editRowCents(a.id);
    if (value <= initial) return null;
    if (a.isArchived) return 'Dompet ini sudah diarsipkan. Alokasinya hanya bisa dikurangi.';
    if (_old.status != PocketStatus.active) return 'Aktifkan lagi untuk menambah dana.';
    final max = initial + math.max<int>(0, toCents(a.unallocatedAmount));
    if (value > max) {
      final hidden = ref.read(hideBalanceProvider);
      return 'Melebihi saldo bebas ${a.name} (maks. ${hidden ? maskedAmount : formatRupiah(fromCents(max))}).';
    }
    return null;
  }

  Future<void> _pickDate() async {
    final today = jakartaToday();
    final manual = _manualDate;
    // Sweep C1: the picker range always covers a stored date beyond +50 years / before 2000,
    // and the stored date itself is the initial value (never silently clamped).
    final first = manual != null && manual.isBefore(DateTime(2000)) ? DateTime(manual.year, 1, 1) : DateTime(2000);
    final last = manual != null && manual.isAfter(DateTime(today.year + 50, 12, 31)) ? DateTime(manual.year, 12, 31) : DateTime(today.year + 50, 12, 31);
    final picked = await showDatePicker(
      context: context,
      initialDate: manual ?? today,
      firstDate: first,
      lastDate: last,
      helpText: 'Tanggal Target',
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(iconTheme: const IconThemeData(size: 24)),
        child: child!,
      ),
    );
    if (picked != null && mounted) setState(() => _manualDate = picked);
  }

  String? _storedOrTyped(String? stored, TextEditingController ctl, bool edited) {
    final typed = parseRupiahInput(ctl.text);
    if (typed == null || typed == '0') return null;
    if (!edited && stored != null) return stored;
    return typed;
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _submitted = true);
    if (!_formKey.currentState!.validate()) return;
    if (_auto?.tooSmall ?? false) return;
    final accounts = _accountsCache;
    List<({int accountId, String amount})> allocations = const [];
    if (!_editing) {
      if (accounts != null) {
        final active = accounts.where((a) => !a.isArchived).toList();
        final result = _splitResult(_picker, [for (final a in active) (id: a.id, capCents: toCents(a.unallocatedAmount))]);
        if (!result.valid) return;
        allocations = result.rows;
      } else if (_picker.hasInput) {
        return; // accounts failed to load with allocation input: never drop it silently
      }
    } else {
      if (accounts == null) return;
      final rows = _editRows(accounts);
      if (rows.any((a) => _editRowError(a) != null)) return;
      allocations = [
        for (final a in rows)
          if (_editRowCents(a.id) != toCents(_old!.allocationFor(a.id)))
            (accountId: a.id, amount: _editEdited.contains(a.id) ? (parseRupiahInput(_editAmounts[a.id]!.text) ?? '0') : _old.allocationFor(a.id)),
      ];
    }
    final wasCompletedGoal = _old != null && _old.isGoal && _old.status == PocketStatus.completed;
    final allocatedBefore = _old == null ? 0 : toCents(_old.allocated);
    final allocatedAfter = _allocatedFormCents;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final repo = ref.read(pocketsRepositoryProvider);
      final targetAmount = _isGoal ? _storedOrTyped(_old?.target, _target, _targetEdited) : null;
      final monthlyTarget = _isGoal ? _storedOrTyped(_old?.monthlyTarget, _monthly, _monthlyEdited) : null;
      final date = _dateLocked ? _auto!.date : _manualDate;
      final priority = _isGoal && (_old == null || _old.status == PocketStatus.active) && _priority;
      if (_old == null) {
        await repo.create(
          name: _name.text.trim(),
          kind: _kind,
          targetAmount: targetAmount,
          monthlyTarget: monthlyTarget,
          targetDate: date,
          isPriority: priority,
          allocations: allocations,
        );
      } else {
        await repo.update(
          _old.id,
          name: _name.text.trim(),
          kind: _kind,
          targetAmount: targetAmount,
          monthlyTarget: monthlyTarget,
          targetDate: date,
          isPriority: priority,
          allocations: allocations,
        );
      }
      refreshAfterWrite(ref);
      if (!mounted) return;
      Navigator.pop(context);
      showBmkgToast(
        context,
        message: _old == null
            ? (_isGoal ? 'Goal berhasil dibuat.' : 'Kantong berhasil dibuat.')
            : (wasCompletedGoal && allocatedAfter < allocatedBefore ? '${_old.name} kembali aktif.' : 'Perubahan disimpan.'),
      );
    } on ApiException catch (e) {
      if (_conflictCodes.contains(e.code)) refreshAfterWrite(ref);
      if (!mounted || e.status == 401) return;
      if (e.code == 'GOAL_LOCKED') {
        final hidden = ref.read(hideBalanceProvider);
        Navigator.pop(context);
        showBmkgToast(context, message: hidden ? maskRupiahIn(e.message) : e.message, tone: BmkgTone.error);
      } else {
        setState(() => _error = e);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  List<Account> _editRows(List<Account> accounts) {
    final storingIds = _old!.ownAccounts.map((a) => a.accountId).toSet();
    return accounts.where((a) => !a.isArchived || storingIds.contains(a.id)).toList();
  }

  Future<void> _statusAction(PocketStatus status) async {
    if (_saving) return;
    final old = _old!;
    // Sweep C4: the form only pops on success; failure keeps the form and its input,
    // with the error shown in-form (masked per C3). _saving also blocks Simpan meanwhile.
    setState(() {
      _saving = true;
      _error = null;
    });
    void onError(ApiException e) {
      if (mounted) setState(() => _error = e);
    }

    try {
      final ok = status == PocketStatus.archived
          ? await _archivePocket(context, old, onError: onError)
          : await _activatePocket(context, old, onError: onError);
      if (ok && mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final hidden = ref.watch(hideBalanceProvider);
    String rp(String v) => hidden ? maskedAmount : formatRupiah(v);
    final accountsAsync = ref.watch(accountsProvider);
    _accountsCache = accountsAsync.value?.accounts ?? _accountsCache;
    final error = _error;
    final old = _old;
    final auto = _auto;
    final surplus = widget.summary?.monthlySurplus;
    final remaining = _targetCents - _allocatedFormCents;
    final need = _isGoal
        ? requiredMonthlyCents(
            remainingCents: remaining,
            monthlyTargetCents: _monthlyCents,
            targetDate: _dateLocked ? null : _manualDate,
            today: jakartaToday(),
          )
        : null;
    final exceedsSurplus = need != null && surplus != null && need > toCents(surplus);
    final accountsLoading = accountsAsync.value == null && !accountsAsync.hasError;
    final accountsError = accountsAsync.hasError && accountsAsync.value == null;
    final saveBlocked = accountsLoading || (_editing && accountsError) || (!_editing && accountsError && _picker.hasInput);
    void changed() => _syncAutoDate();

    return DirtyAwareBottomSheet(
      dirty: _dirty,
      state: widget.dirtyState,
      child: BmkgSheetBody(
        title: old == null ? (_isGoal ? 'Buat Goal' : 'Buat Kantong') : (_isGoal ? 'Ubah Goal' : 'Ubah Kantong'),
        formKey: _formKey,
        children: [
          if (old != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(color: c.bgSubtle, borderRadius: BorderRadius.circular(BmkgRadius.r12)),
              child: Row(
                children: [
                  BmkgIconBadge(icon: _isGoal ? BmkgIcons.target : BmkgIcons.moneyBag, fg: c.brandPrimary, bg: c.brandSoft, size: 36),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Dana tersisih', style: BmkgText.caption(c.textSecondary)),
                        Text(
                          old.isGoal && old.target != null ? '${rp(old.allocated)} / ${rp(old.target!)}' : rp(old.allocated),
                          style: BmkgText.bodyStrong(c.textPrimary, true),
                        ),
                      ],
                    ),
                  ),
                  if (_statusBadge(old) case final badge?) BmkgBadge(badge.text, tone: badge.tone, icon: badge.icon),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          if (error != null) ...[
            BmkgCallout(
              tone: BmkgTone.error,
              title: _maskedError(hidden, error.title ?? (error.isNetwork ? 'Server tidak terjangkau' : 'Gagal menyimpan kantong')),
              message: '${hidden ? maskRupiahIn(error.message) : error.message} Isianmu tetap tersimpan.',
              actionLabel: error.isRetryable ? 'Coba Lagi' : null,
              onAction: _save,
            ),
            const SizedBox(height: 16),
          ],
          BmkgTextField(
            key: const ValueKey('pocket-name'),
            label: 'Nama',
            controller: _name,
            hint: 'Contoh: Dana Darurat, Laptop Kuliah',
            maxLength: 60,
            textCapitalization: TextCapitalization.words,
            validator: (v) => (v == null || v.trim().isEmpty) ? 'Nama kantong wajib diisi.' : null,
          ),
          if (_isGoal) ...[
            const SizedBox(height: 16),
            BmkgAmountField(
              key: const ValueKey('pocket-target'),
              controller: _target,
              label: 'Target',
              onChanged: (_) => changed(),
              validator: (v) => toCents(parseRupiahInput(v ?? '') ?? '0') <= 0 ? 'Masukkan target lebih dari 0.' : null,
            ),
            const SizedBox(height: 16),
            BmkgAmountField(key: const ValueKey('pocket-monthly'), controller: _monthly, label: 'Target per Bulan (opsional)', onChanged: (_) => changed()),
            if (surplus != null) ...[
              const SizedBox(height: 6),
              Text(
                'Rata-rata surplus bulananmu: ${hidden ? maskedAmount : formatRupiah(surplus)}/bln',
                style: BmkgText.caption(c.textSecondary, true).copyWith(fontWeight: FontWeight.w400),
              ),
            ],
            if (auto?.tooSmall ?? false) const BmkgFieldError('Target per Bulan terlalu kecil untuk target ini. Naikkan Target per Bulan, lalu coba lagi.'),
            const SizedBox(height: 16),
            if (_dateLocked)
              Semantics(
                label:
                    'Tanggal Target, ${auto!.date!.day} ${monthsShort[auto.date!.month - 1]} ${auto.date!.year}, terkunci. Otomatis mengikuti Target per Bulan',
                excludeSemantics: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Tanggal Target (opsional)', style: BmkgText.caption(c.textSecondary)),
                    const SizedBox(height: 8),
                    Container(
                      constraints: const BoxConstraints(minHeight: BmkgSpace.tap),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: c.bgSubtle,
                        borderRadius: BorderRadius.circular(BmkgRadius.r12),
                        border: Border.all(color: c.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          BmkgIcon(BmkgIcons.lock, size: 18, color: c.textSecondary),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text('${auto.date!.day} ${monthsShort[auto.date!.month - 1]} ${auto.date!.year}', style: BmkgText.body(c.textPrimary)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text('Otomatis mengikuti Target per Bulan', style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400)),
                  ],
                ),
              )
            else
              BmkgPickerField(
                label: 'Tanggal Target (opsional)',
                value: _manualDate == null ? null : '${_manualDate!.day} ${monthsShort[_manualDate!.month - 1]} ${_manualDate!.year}',
                placeholder: 'Tanpa tenggat',
                leading: BmkgIcon(BmkgIcons.calendar, size: 18, color: c.textSecondary),
                clearLabel: 'Hapus tanggal',
                onClear: _manualDate == null || _saving ? null : () => setState(() => _manualDate = null),
                onTap: _saving ? null : _pickDate,
              ),
            if (exceedsSurplus) ...[
              const SizedBox(height: 12),
              BmkgCallout(
                tone: BmkgTone.warning,
                title: 'Melebihi rata-rata surplus',
                message:
                    'Kebutuhan ${hidden ? maskedAmount : formatRupiah(fromCents(need))}/bln melebihi rata-rata surplus bulananmu ${hidden ? maskedAmount : formatRupiah(surplus)}/bln. Kamu tetap bisa menyimpannya.',
              ),
            ],
          ],
          const SizedBox(height: 16),
          if (_editing)
            _editAllocationSection(context, accountsAsync, hidden)
          else
            _walletPickerSection(
              context: context,
              ref: ref,
              state: _picker,
              label: 'Dompet Sumber',
              totalLabel: 'Alokasi Awal',
              hidden: hidden,
              submitted: _submitted,
              onChanged: changed,
            ),
          if (_isGoal && (old == null || old.status == PocketStatus.active)) ...[
            const SizedBox(height: 12),
            Semantics(
              toggled: _priority,
              label: 'Jadikan Goal prioritas',
              child: InkWell(
                borderRadius: BorderRadius.circular(BmkgRadius.r12),
                onTap: _saving ? null : () => setState(() => _priority = !_priority),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: BmkgSpace.tap),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Jadikan Goal prioritas', style: BmkgText.body(c.textPrimary)),
                            Text('Tampil di Beranda dan panel dampak belanja', style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      BmkgSwitch(value: _priority, onChanged: _saving ? null : (v) => setState(() => _priority = v), semanticLabel: 'Jadikan Goal prioritas'),
                    ],
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 24),
          BmkgButton(label: 'Simpan', loading: _saving, onPressed: saveBlocked ? null : _save),
          if (old != null) ...[
            const SizedBox(height: 8),
            if (old.status != PocketStatus.active) ...[
              BmkgButton(label: 'Aktifkan Lagi', variant: BmkgButtonVariant.secondary, onPressed: _saving ? null : () => _statusAction(PocketStatus.active)),
              const SizedBox(height: 8),
            ],
            if (old.status != PocketStatus.archived)
              BmkgButton(
                label: _isGoal ? 'Arsipkan Goal' : 'Arsipkan Kantong',
                variant: BmkgButtonVariant.ghostDestructive,
                onPressed: _saving ? null : () => _statusAction(PocketStatus.archived),
              ),
          ],
        ],
      ),
    );
  }

  Widget _editAllocationSection(BuildContext context, AsyncValue<AccountsData> accountsAsync, bool hidden) {
    final c = context.bmkg;
    String rp(String v) => hidden ? maskedAmount : formatRupiah(v);
    final accounts = accountsAsync.value?.accounts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Alokasi per Dompet', style: BmkgText.bodyStrong(c.textPrimary)),
        const SizedBox(height: 8),
        if (_old!.accounts.any((a) => a.accountId <= 0)) ...[
          const BmkgCallout(
            tone: BmkgTone.warning,
            title: 'Alokasi tidak terhubung',
            message: 'Sebagian alokasi tidak terhubung ke dompetmu dan tidak bisa diubah dari sini.',
          ),
          const SizedBox(height: 12),
        ],
        if (accountsAsync.hasError && accounts == null)
          BmkgCallout(
            tone: BmkgTone.error,
            title: 'Dompet belum bisa dimuat',
            message: _maskedError(hidden, ApiException.from(accountsAsync.error!).message),
            actionLabel: 'Coba Lagi',
            onAction: () => ref.invalidate(accountsProvider),
          )
        else if (accounts == null)
          const BmkgSkeleton(height: 96)
        else
          for (final a in _editRows(accounts)) ...[
            Builder(
              builder: (_) {
                final initial = toCents(_old.allocationFor(a.id));
                final free = toCents(a.unallocatedAmount);
                final enabled = initial > 0 || (!a.isArchived && free > 0 && _old.status == PocketStatus.active);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.bodyStrong(enabled ? c.textPrimary : c.textMuted)),
                              Text(
                                a.isArchived
                                    ? 'Diarsipkan · Saldo bebas ${rp(a.unallocatedAmount)}'
                                    : 'Saldo bebas ${free <= 0 && !hidden ? formatRupiah(a.unallocatedAmount) : rp(a.unallocatedAmount)}',
                                style: BmkgText.caption(c.textSecondary, true).copyWith(fontWeight: FontWeight.w400),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    BmkgAmountField(
                      key: ValueKey('edit-amount-${a.id}'),
                      controller: _editController(a.id),
                      label: 'Alokasi di ${a.name}',
                      enabled: enabled,
                      errorText: _editRowError(a),
                      onChanged: (_) => _syncAutoDate(),
                    ),
                    const SizedBox(height: 12),
                  ],
                );
              },
            ),
          ],
        Text('Total disisihkan ${hidden ? maskedAmount : formatRupiah(fromCents(_allocatedFormCents))}', style: BmkgText.bodyStrong(c.textPrimary, true)),
      ],
    );
  }
}
