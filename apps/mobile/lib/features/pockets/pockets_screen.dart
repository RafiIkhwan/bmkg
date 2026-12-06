import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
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
import '../transactions/transactions_repository.dart' show refreshAfterWrite;
import 'pockets_repository.dart';

enum _Filter { active, done }

/// SCR-06 · Kantong & Goals. Dana disisihkan bersifat virtual: saldo dompet tidak berpindah.
class PocketsScreen extends ConsumerStatefulWidget {
  const PocketsScreen({super.key});

  @override
  ConsumerState<PocketsScreen> createState() => _PocketsScreenState();
}

class _PocketsScreenState extends ConsumerState<PocketsScreen> {
  _Filter _filter = _Filter.active;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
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
            label: 'Buat kantong baru',
            onPressed: data == null ? null : () => showPocketSheet(context, monthlySavingTarget: data.summary.monthlySavingTarget),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(pocketsProvider.future),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            if (async.hasError && data != null) ...[
              // Failed refresh: keep the last good data under the error.
              BmkgCallout(tone: BmkgTone.error, title: 'Gagal memuat data terbaru', message: ApiException.from(async.error!).message, actionLabel: 'Coba Lagi', onAction: retry),
              const SizedBox(height: 16),
            ],
            ...switch (async) {
              AsyncValue(:final value?) => _content(context, value),
              AsyncValue(:final error?) => [
                BmkgLoadError(compact: true, title: 'Kantong belum bisa dimuat', message: ApiException.from(error).message, onRetry: retry),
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
    void create() => showPocketSheet(context, monthlySavingTarget: d.summary.monthlySavingTarget);
    final shown = d.pockets.where((p) => _filter == _Filter.active ? p.status == PocketStatus.active : p.status != PocketStatus.active).toList();
    final priority = _filter == _Filter.active ? shown.where((p) => p.isGoal && p.isPriority).firstOrNull : null;
    return [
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
      _SummaryCard(summary: d.summary),
      if (d.pockets.isEmpty) const SizedBox(height: 12),
      if (d.pockets.isEmpty)
        BmkgEmptyState(
          compact: true,
          icon: BmkgIcons.moneyBag,
          title: 'Belum ada Kantong atau Goal',
          message: 'Sisihkan dana untuk Dana Darurat atau target barang impianmu. Penyisihan bersifat virtual, saldo dompet tidak berpindah.',
          actionLabel: 'Buat Kantong Pertama',
          onAction: create,
        )
      else ...[
        // Chip punya area sentuh 48 (pil 36 turun 6): jarak 6 + 6 = 12 Figma di atas dan bawah.
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            BmkgPillChip(label: 'Aktif', selected: _filter == _Filter.active, onTap: () => setState(() => _filter = _Filter.active)),
            BmkgPillChip(label: 'Selesai & Arsip', selected: _filter == _Filter.done, onTap: () => setState(() => _filter = _Filter.done)),
          ],
        ),
        const SizedBox(height: 6),
        if (shown.isEmpty)
          BmkgEmptyState(
            compact: true,
            icon: BmkgIcons.archive,
            title: _filter == _Filter.active ? 'Tidak ada kantong aktif' : 'Belum ada yang selesai',
            message: _filter == _Filter.active ? 'Semua kantongmu sudah selesai. Buat yang baru untuk target berikutnya.' : 'Goal yang sudah tercapai dan ditandai selesai muncul di sini.',
          )
        else
          // Figma: Goal Prioritas (hero) di atas; sisanya di bawah "Kantong lainnya". Tanpa hero, daftar langsung tanpa judul.
          for (final (i, p) in [?priority, ...shown.where((p) => p.id != priority?.id)].indexed) ...[
            if (i == 1 && priority != null) ...[
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 8),
                child: Text('Kantong lainnya', style: BmkgText.headingSection(c.textPrimary)),
              ),
            ],
            PocketTile(
              pocket: p,
              hero: p.id == priority?.id,
              onTap: () => showPocketDetailSheet(context, p, d.summary),
              onCashOut: () => _cashOut(context, ref, p),
              onComplete: () => _run(context, ref, (r) => r.setStatus(p.id, PocketStatus.completed), '${p.name} ditandai selesai.'),
            ),
            const SizedBox(height: 12),
          ],
      ],
    ];
  }
}

/// Runs a pocket write, refreshes every balance view, and reports the outcome in a toast.
Future<void> _run(BuildContext context, WidgetRef ref, Future<void> Function(PocketsRepository) action, String done) async {
  try {
    await action(ref.read(pocketsRepositoryProvider));
    refreshAfterWrite(ref);
    if (context.mounted) showBmkgToast(context, message: done);
  } on ApiException catch (e) {
    // 401 is handled by the session-expired prompt.
    if (e.status != 401 && context.mounted) {
      final hidden = ref.read(hideBalanceProvider);
      showBmkgToast(context, message: hidden ? maskRupiahIn(e.message) : e.message, tone: BmkgTone.error);
    }
  }
}

Future<void> _cashOut(BuildContext context, WidgetRef ref, Pocket p) async {
  final hidden = ref.read(hideBalanceProvider);
  final ok = await showBmkgConfirmSheet(
    context,
    title: 'Cairkan ${p.name}?',
    message: '${hidden ? maskedAmount : formatRupiah(p.allocated)} kembali ke Aman Dipakai agar bisa dibelanjakan, dan goal ditandai selesai. Saldo dompet tidak berubah.',
    confirmLabel: 'Cairkan',
  );
  if (ok && context.mounted) await _run(context, ref, (r) => r.cashOut(p.id), '${p.name} dicairkan.');
}

/// "Sesuaikan" pada Kantong Melebihi Saldo: tarik dari kantong yang berisi, terisi sebesar selisihnya.
Future<void> _adjustDeficit(BuildContext context, PocketsData d) async {
  final deficit = -toCents(d.summary.freeBalance);
  final funded = d.pockets.where((p) => toCents(p.allocated) >= 100).toList();
  if (funded.isEmpty) return;
  final pick = funded.length == 1
      ? funded.first
      : await showBmkgBottomSheet<Pocket>(
          context,
          builder: (c) => _PocketChooser(pockets: funded, deficit: fromCents(deficit)),
        );
  if (pick == null || !context.mounted) return;
  // Whole Rupiah (the field takes no cents): cover the deficit, capped at what the pocket holds.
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
        Text('Kantong Melebihi Saldo ${hidden ? maskedAmount : formatRupiah(deficit)}. Tarik dari kantong untuk menutupnya.', style: BmkgText.body(c.textSecondary)),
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

/// Ringkasan: bar tersegmentasi 10dp `Disisihkan | Aman Dipakai`. Saat defisit bar penuh merah berlabel
/// `Melebihi saldo N%` dan tidak ada bar hijau.
class _SummaryCard extends ConsumerWidget {
  const _SummaryCard({required this.summary});
  final PocketsSummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.bmkg;
    final hidden = ref.watch(hideBalanceProvider);
    String money(String v) => hidden ? maskedAmount : formatRupiah(v);
    final total = toCents(summary.totalBalance);
    final allocated = toCents(summary.allocated);
    final deficit = toCents(summary.freeBalance) < 0;
    // Rounded like Figma (Rp 2,5 jt of Rp 4,85 jt = 52%).
    final percent = total <= 0 ? (allocated > 0 ? 100 : 0) : (allocated * 100 + total ~/ 2) ~/ total;
    final over = total <= 0 ? 100 : math.max(1, percent - 100);
    final caption = switch ((deficit, hidden)) {
      (true, true) => 'Dana yang disisihkan melebihi Total Saldo. Nominal disembunyikan.',
      (true, false) => 'Total Saldo tinggal ${formatRupiah(summary.totalBalance)}. Kurangi dana yang disisihkan agar Aman Dipakai tidak minus.',
      (false, true) => '$percent% dari Total Saldo sudah disisihkan. Nominal disembunyikan.',
      (false, false) => '$percent% dari Total Saldo ${formatRupiah(summary.totalBalance)} sudah disisihkan. Saldo dompet tidak berpindah.',
    };
    // Figma: label berpenanda titik warna + persen, nilai 15/22 SemiBold.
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
    return BmkgCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              metric('Disisihkan', deficit ? null : '$shownPercent%', summary.allocated, dot: c.brandPrimary),
              const SizedBox(width: 12),
              metric('Aman Dipakai', deficit ? null : '${100 - shownPercent}%', summary.freeBalance, dot: deficit ? c.expenseFg : c.incomeFg, color: deficit ? c.expenseText : null),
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
                        if (shownPercent > 0 && shownPercent < 100) const SizedBox(width: 4), // Figma: celah 4 dengan kedua sisi membulat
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
          // Deviasi dari Figma (fungsional): label defisit dan caption penjelas tetap ada.
          if (deficit) ...[const SizedBox(height: 6), Text('Melebihi saldo $over%', style: BmkgText.caption(c.expenseText, true))],
          const SizedBox(height: 8),
          Text(caption, style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400)),
        ],
      ),
    );
  }
}

/// Kartu Kantong/Goal (SCR-06, juga sorotan Goal Prioritas di SCR-02). [hero] = kartu besar ber-thumb untuk goal
/// prioritas; selain itu kartu ringkas dengan ring. [onCashOut] / [onComplete] menampilkan aksi "Tercapai".
class PocketTile extends ConsumerWidget {
  const PocketTile({super.key, required this.pocket, this.hero = false, this.onTap, this.onCashOut, this.onComplete});
  final Pocket pocket;
  final bool hero;
  final VoidCallback? onTap;
  final VoidCallback? onCashOut;
  final VoidCallback? onComplete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.bmkg;
    final p = pocket;
    final hidden = ref.watch(hideBalanceProvider);
    String rp(String v) => hidden ? maskedAmount : formatRupiah(v);
    final done = p.status == PocketStatus.completed;

    if (!p.isGoal || p.target == null) {
      return BmkgCard(
        onTap: onTap,
        semanticLabel: '${p.name}, ${rp(p.allocated)}',
        child: Row(
          children: [
            BmkgIconBadge(icon: BmkgIcons.moneyBag, fg: c.brandPrimary, bg: c.brandSoft),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.bodyStrong(c.textPrimary)),
                  Text(done ? 'Selesai' : 'Kantong Biasa · tanpa target', style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(rp(p.allocated), style: BmkgText.bodyStrong(c.textPrimary, true)),
          ],
        ),
      );
    }

    final estimate = _estimateText(p, rp);
    final estimated = p.estimate?.status == EstimateStatus.estimated;
    final card = BmkgGoalCard(
      name: p.name,
      progress: p.percent / 100,
      amountText: rp(p.allocated),
      targetText: rp(p.target!),
      estimateText: hero ? null : estimate,
      insightText: hero ? estimate : null,
      insightTone: estimated ? BmkgInsightTone.onTrack : BmkgInsightTone.warning,
      isPriority: hero,
      compact: !hero,
      onTap: onTap,
    );
    final badge = switch (p) {
      _ when done => const BmkgBadge('Selesai'),
      _ when p.reached => const BmkgBadge('Tercapai', tone: BmkgBadgeTone.income, icon: BmkgIcons.checkCircle),
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card,
        if (badge != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(alignment: Alignment.centerLeft, child: badge),
          ),
        if (p.reached && onCashOut != null && onComplete != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: BmkgButton(label: 'Cairkan', variant: BmkgButtonVariant.secondary, size: BmkgButtonSize.sm, onPressed: onCashOut),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: BmkgButton(label: 'Tandai Selesai', size: BmkgButtonSize.sm, onPressed: onComplete),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

String? _estimateText(Pocket p, String Function(String) rp) {
  final e = p.estimate;
  if (e == null) return null;
  return switch (e.status) {
    EstimateStatus.reached => null,
    EstimateStatus.estimated => 'Estimasi tercapai ${formatMonth(e.reachMonth!)} · ${e.months} bln lagi',
    EstimateStatus.insufficient =>
      'Surplus bulanan belum mencukupi untuk mencapai target.'
          '${e.requiredMonthly == null ? ' Tambahkan tanggal target untuk melihat kebutuhan per bulan.' : ' Butuh minimal ${rp(e.requiredMonthly!)}/bln.'}',
    EstimateStatus.noData => 'Isi target tabungan bulanan agar estimasi bisa dihitung.',
  };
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

/// Tap kartu membuka detail: progres, tombol cepat `Isi` & `Tarik`, `Ubah`, dan 5 riwayat alokasi terakhir.
Future<void> showPocketDetailSheet(BuildContext context, Pocket pocket, PocketsSummary summary) async {
  final action = await showBmkgBottomSheet<String>(context, builder: (_) => _PocketDetail(pocket: pocket));
  if (!context.mounted) return;
  switch (action) {
    case 'allocate':
      await showAllocationSheet(context, pocket, summary);
    case 'withdraw':
      await showAllocationSheet(context, pocket, summary, withdraw: true);
    case 'edit':
      await showPocketSheet(context, editing: pocket, monthlySavingTarget: summary.monthlySavingTarget);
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
    final canAdd = p.status == PocketStatus.active;
    final estimate = _estimateText(p, rp);
    final isGoal = p.isGoal && p.target != null;
    return BmkgSheetBody(
      title: p.name,
      children: [
        // Figma SCR-06 Pocket Detail Sheet: ring 78 di kiri + nominal, target, dan estimasi di kanan.
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (isGoal)
              BmkgProgressRing(progress: p.percent / 100, size: 78, strokeWidth: 7)
            else
              BmkgIconBadge(icon: BmkgIcons.moneyBag, fg: c.brandPrimary, bg: c.brandSoft, size: 56),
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
                    if (estimate != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          estimate,
                          style: BmkgText.caption(p.estimate?.status == EstimateStatus.estimated ? c.brandText : c.warningText),
                        ),
                      ),
                  ] else
                    Text('Kantong Biasa · tanpa target', style: BmkgText.caption(c.textSecondary)),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        // Figma: 1 baris aksi kompak [Isi] [Tarik] [Ikon Ubah tonal 48x48].
        Row(
          children: [
            Expanded(
              child: BmkgButton(label: 'Isi', onPressed: canAdd ? () => Navigator.pop(context, 'allocate') : null),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: BmkgButton(label: 'Tarik', variant: BmkgButtonVariant.secondary, onPressed: () => Navigator.pop(context, 'withdraw')),
            ),
            const SizedBox(width: 8),
            BmkgIconButton(icon: BmkgIcons.pen, style: BmkgIconButtonStyle.tonal, semanticLabel: 'Ubah', onPressed: () => Navigator.pop(context, 'edit')),
          ],
        ),
        const SizedBox(height: 16),
        Text('Riwayat alokasi', style: BmkgText.caption(c.textSecondary)),
        const SizedBox(height: 8),
        switch (history) {
          AsyncValue(:final value?) when value.isEmpty => Text('Belum ada alokasi.', style: BmkgText.body(c.textSecondary)),
          AsyncValue(:final value?) => Column(
            children: [
              for (final a in value.take(5))
                SizedBox(
                  height: 36,
                  child: Row(
                    children: [
                      BmkgIcon(a.allocate ? BmkgIcons.arrowRightUp : BmkgIcons.arrowLeftDown, size: 16, color: a.allocate ? c.incomeFg : c.expenseFg),
                      const SizedBox(width: 8),
                      Expanded(child: Text(a.allocate ? 'Diisi' : 'Ditarik', style: BmkgText.body(c.textPrimary))),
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
          AsyncValue(:final error?) => Text(ApiException.from(error).message, style: BmkgText.body(c.textSecondary)),
          _ => const BmkgSkeleton(height: 56),
        },
      ],
    );
  }
}

// ------------------------------------------------------------------ Alokasi Dana

/// Sheet Alokasi Dana: Tambah Dana / Tarik Dana for one pocket. [amount] prefills whole Rupiah digits.
Future<void> showAllocationSheet(BuildContext context, Pocket pocket, PocketsSummary summary, {bool withdraw = false, String? amount}) => showBmkgBottomSheet<void>(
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
  final _formKey = GlobalKey<FormState>();
  late final _amount = TextEditingController(text: widget.amount == null ? '' : groupThousands(widget.amount!));
  // A finished goal takes no new money, so it opens on Tarik Dana.
  late bool _allocate = !widget.withdraw && widget.pocket.status == PocketStatus.active;
  bool _saving = false;
  ApiException? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  int get _maxCents => _allocate ? math.max(0, toCents(widget.summary.freeBalance)) : toCents(widget.pocket.allocated);

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(pocketsRepositoryProvider).move(widget.pocket.id, allocate: _allocate, amount: parseRupiahInput(_amount.text)!);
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
    final p = widget.pocket;
    final hidden = ref.watch(hideBalanceProvider);
    String rp(String v) => hidden ? maskedAmount : formatRupiah(v);
    final typed = parseRupiahInput(_amount.text);
    final delta = typed == null ? 0 : toCents(typed);
    final freeAfter = toCents(widget.summary.freeBalance) + (_allocate ? -delta : delta);
    final error = _error;
    final maxRupiah = _maxCents ~/ 100;
    final max = rp(fromCents(_maxCents));

    return BmkgSheetBody(
      title: _allocate ? 'Isi ${p.name}' : 'Tarik dari ${p.name}',
      formKey: _formKey,
      children: [
        Text(
          _allocate ? 'Aman Dipakai saat ini ${rp(widget.summary.freeBalance)}' : 'Isi kantong saat ini ${rp(p.allocated)}',
          style: BmkgText.caption(c.textSecondary, true),
        ),
        const SizedBox(height: 12),
        BmkgSegmentControl<bool>(
          segments: const [
            BmkgSegment(value: true, label: 'Tambah Dana'),
            BmkgSegment(value: false, label: 'Tarik Dana'),
          ],
          selected: _allocate,
          onChanged: (v) => setState(() => _allocate = v),
        ),
        const SizedBox(height: 16),
        if (error != null) ...[
          BmkgCallout(
            tone: BmkgTone.error,
            title: error.title ?? (error.isNetwork ? 'Server tidak terjangkau' : 'Gagal menyimpan alokasi'),
            message: hidden ? maskRupiahIn(error.message) : error.message,
            actionLabel: error.isRetryable ? 'Coba Lagi' : null,
            onAction: _save,
          ),
          const SizedBox(height: 16),
        ],
        BmkgAmountField(
          controller: _amount,
          label: _allocate ? 'Nominal diisi' : 'Nominal ditarik',
          onChanged: (_) => setState(() {}),
          presets: [BmkgAmountPreset('25%', (_) => '${maxRupiah ~/ 4}'), BmkgAmountPreset('50%', (_) => '${maxRupiah ~/ 2}'), BmkgAmountPreset('Maks', (_) => '$maxRupiah')],
          validator: (v) {
            final cents = toCents(parseRupiahInput(v ?? '') ?? '0');
            if (cents <= 0) return 'Masukkan nominal lebih dari 0.';
            if (cents > _maxCents) return _allocate ? 'Melebihi Aman Dipakai.' : 'Melebihi isi kantong.';
            return null;
          },
        ),
        const SizedBox(height: 6),
        Text(_allocate ? 'Maks. $max (Aman Dipakai)' : 'Maks. $max (isi kantong)', style: BmkgText.caption(c.textSecondary, true).copyWith(fontWeight: FontWeight.w400)),
        const SizedBox(height: 12),
        Text('Aman Dipakai jadi ${rp(fromCents(freeAfter))}. Saldo dompet tidak berubah (penyisihan virtual).', style: BmkgText.caption(c.textSecondary, true).copyWith(fontWeight: FontWeight.w400)),
        const SizedBox(height: 24),
        BmkgButton(label: _allocate ? 'Isi Kantong' : 'Tarik Dana', loading: _saving, onPressed: _save),
      ],
    );
  }
}

// ------------------------------------------------------------------ Buat / Ubah Kantong

/// Buat / Ubah Pocket atau Goal. [monthlySavingTarget] null asks for it (estimates before 30 days of history).
Future<void> showPocketSheet(BuildContext context, {Pocket? editing, String? monthlySavingTarget}) => showBmkgBottomSheet<void>(
  context,
  builder: (_) => _PocketForm(editing: editing, askMonthlyTarget: monthlySavingTarget == null),
);

class _PocketForm extends ConsumerStatefulWidget {
  const _PocketForm({this.editing, required this.askMonthlyTarget});
  final Pocket? editing;
  final bool askMonthlyTarget;

  @override
  ConsumerState<_PocketForm> createState() => _PocketFormState();
}

class _PocketFormState extends ConsumerState<_PocketForm> {
  final _formKey = GlobalKey<FormState>();
  late final Pocket? _old = widget.editing;
  late final _name = TextEditingController(text: _old?.name ?? '');
  late final _target = TextEditingController(text: _old?.target == null ? '' : groupThousands(_old!.target!.split('.').first));
  final _monthly = TextEditingController();
  late PocketKind _kind = _old?.kind ?? PocketKind.goal;
  late DateTime? _date = _old?.targetDate;
  late bool _priority = _old?.isPriority ?? false;
  bool _saving = false;
  ApiException? _error;

  @override
  void dispose() {
    _name.dispose();
    _target.dispose();
    _monthly.dispose();
    super.dispose();
  }

  Future<void> _submit(Future<void> Function(PocketsRepository) action) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await action(ref.read(pocketsRepositoryProvider));
      refreshAfterWrite(ref);
      if (mounted) Navigator.pop(context);
    } on ApiException catch (e) {
      if (mounted && e.status != 401) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    final goal = _kind == PocketKind.goal;
    final monthly = parseRupiahInput(_monthly.text);
    await _submit((repo) async {
      await repo.save(id: _old?.id, name: _name.text.trim(), kind: _kind, targetAmount: parseRupiahInput(_target.text), targetDate: _date, isPriority: _priority);
      if (goal && widget.askMonthlyTarget && monthly != null && monthly != '0') await repo.setMonthlySavingTarget(monthly);
    });
  }

  Future<void> _archive(Pocket p) async {
    final ok = await showBmkgConfirmSheet(
      context,
      title: 'Arsipkan ${p.name}?',
      message: 'Kantong ini hilang dari daftar Aktif. Saldo dompet dan Aman Dipakai tidak berubah.',
      confirmLabel: 'Arsipkan',
      destructive: true,
      icon: BmkgIcons.archive,
    );
    if (ok && mounted) await _submit((r) => r.setStatus(p.id, PocketStatus.archived));
  }

  Future<void> _pickDate() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: _date != null && !_date!.isBefore(today) ? _date! : today.add(const Duration(days: 180)),
      firstDate: today,
      lastDate: DateTime(today.year + 50),
      helpText: 'Tanggal target',
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final goal = _kind == PocketKind.goal;
    final hidden = ref.watch(hideBalanceProvider);
    String rp(String v) => hidden ? maskedAmount : formatRupiah(v);
    final error = _error;
    final old = _old;
    final empty = old == null || toCents(old.allocated) == 0;
    final date = _date;
    return BmkgSheetBody(
      title: old == null ? 'Buat Kantong' : 'Ubah Kantong',
      formKey: _formKey,
      children: [
        if (old != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(color: c.bgSubtle, borderRadius: BorderRadius.circular(BmkgRadius.r12)),
            child: Row(
              children: [
                BmkgIconBadge(icon: BmkgIcons.moneyBag, fg: c.brandPrimary, bg: c.brandSoft, size: 36),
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
                if (old.status != PocketStatus.active) BmkgBadge(old.status == PocketStatus.completed ? 'Selesai' : 'Diarsipkan'),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (error != null) ...[
          BmkgCallout(
            tone: BmkgTone.error,
            title: error.title ?? (error.isNetwork ? 'Server tidak terjangkau' : 'Gagal menyimpan kantong'),
            message: '${hidden ? maskRupiahIn(error.message) : error.message} Isianmu tetap tersimpan.',
            actionLabel: error.isRetryable ? 'Coba Lagi' : null,
            onAction: _save,
          ),
          const SizedBox(height: 16),
        ],
        // Figma SCR-06 Buat Kantong / Goal: Segment control langsung di atas (tanpa label "Jenis"), lalu Nama, Target, Tanggal, Prioritas datar.
        BmkgSegmentControl<PocketKind>(
          segments: const [
            BmkgSegment(value: PocketKind.pocket, label: 'Kantong Biasa'),
            BmkgSegment(value: PocketKind.goal, label: 'Goal Bertarget'),
          ],
          selected: _kind,
          onChanged: (k) => setState(() => _kind = k),
        ),
        const SizedBox(height: 16),
        BmkgTextField(
          label: 'Nama',
          controller: _name,
          hint: 'Contoh: Dana Darurat, Laptop Kuliah',
          textCapitalization: TextCapitalization.words,
          validator: (v) => (v == null || v.trim().isEmpty) ? 'Nama kantong wajib diisi.' : null,
        ),
        AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: goal
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 16),
                    BmkgAmountField(controller: _target, label: 'Target', validator: (v) => toCents(parseRupiahInput(v ?? '') ?? '0') <= 0 ? 'Masukkan target lebih dari 0.' : null),
                    const SizedBox(height: 16),
                    BmkgPickerField(
                      label: 'Tanggal target (opsional)',
                      value: date == null ? null : '${date.day} ${monthsShort[date.month - 1]} ${date.year}',
                      placeholder: 'Tanpa tenggat',
                      leading: BmkgIcon(BmkgIcons.calendar, size: 18, color: c.textSecondary),
                      clearLabel: 'Hapus tanggal',
                      onClear: date == null || _saving ? null : () => setState(() => _date = null),
                      onTap: _saving ? null : _pickDate,
                    ),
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
                    if (widget.askMonthlyTarget) ...[
                      const SizedBox(height: 16),
                      BmkgAmountField(controller: _monthly, label: 'Target tabungan bulanan (opsional)'),
                      const SizedBox(height: 6),
                      Text('Dipakai untuk estimasi selama riwayat transaksimu belum 30 hari.', style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400)),
                    ],
                  ],
                )
              : const SizedBox.shrink(),
        ),
        const SizedBox(height: 24),
        BmkgButton(label: 'Simpan', loading: _saving, onPressed: _save),
        if (old != null) ...[
          const SizedBox(height: 8),
          if (old.status != PocketStatus.active) ...[
            BmkgButton(label: 'Aktifkan Lagi', variant: BmkgButtonVariant.secondary, onPressed: _saving ? null : () => _submit((r) => r.setStatus(old.id, PocketStatus.active))),
            const SizedBox(height: 8),
          ],
          if (old.status != PocketStatus.archived) ...[
            BmkgButton(label: 'Arsipkan Kantong', variant: BmkgButtonVariant.ghostDestructive, onPressed: _saving || !empty ? null : () => _archive(old)),
            if (!empty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Tarik semua dana dari kantong ini dulu untuk mengarsipkannya.',
                  textAlign: TextAlign.center,
                  style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400),
                ),
              ),
          ],
        ],
      ],
    );
  }
}
