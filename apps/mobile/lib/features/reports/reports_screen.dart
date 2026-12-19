import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/api.dart';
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
import '../accounts/category_style.dart';
import '../transactions/transaction_detail_screen.dart';
import '../transactions/transaction_tile.dart';
import '../transactions/transactions_repository.dart';
import 'reports_repository.dart';

enum _Sub { summary, history }

/// Export seams so tests can fake the share sheet and temp directory.
final exportShareProvider = Provider<Future<void> Function(ShareParams)>(
  (ref) => (params) async {
    await SharePlus.instance.share(params);
  },
);
final exportTempDirProvider = Provider<Future<Directory> Function()>((ref) => getTemporaryDirectory);

/// SCR-07 · Reports: `Summary` sub-tab (cashflow + interactive donut) and `History` (search, filter, grouped by date).
class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key, required this.onAddTransaction, this.historyRequest = 0});

  /// Same action as "Catat Transaksi" in the FAB.
  final VoidCallback onAddTransaction;

  /// Incremented whenever Home requests `Lihat semua`: switches to the History sub-tab.
  final int historyRequest;

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  final _scroll = ScrollController();
  _Sub _sub = _Sub.summary;
  bool _exporting = false;

  /// Sweep B2: Donut|Bar Tren choice lives above the skeleton so a period change keeps it.
  bool _showBars = false;

  @override
  void initState() {
    super.initState();
    // Infinite scroll: fetch the next page well before the end is reached.
    _scroll.addListener(() {
      if (_sub == _Sub.history && _scroll.position.extentAfter < 600) ref.read(historyProvider.notifier).loadMore();
    });
  }

  @override
  void didUpdateWidget(ReportsScreen old) {
    super.didUpdateWidget(old);
    if (widget.historyRequest != old.historyRequest) setState(() => _sub = _Sub.history);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _retry() => ref
    ..invalidate(cashflowProvider)
    ..invalidate(trendProvider)
    ..invalidate(historyProvider);

  /// `Custom` range opens from the AppBar calendar icon and renders as a pill like `1–15 Des ×`.
  Future<void> _pickCustom() async {
    final rangeCtl = ref.read(reportRangeProvider.notifier);
    final current = ref.read(reportRangeProvider).dates();
    final today = jakartaToday();
    // The picker cannot return an end date before the start date (FR-009 edge case).
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: today,
      initialDateRange: DateTimeRange(start: current.from.isAfter(today) ? today : current.from, end: current.to.isAfter(today) ? today : current.to),
      helpText: 'Pilih rentang tanggal',
      saveText: 'Terapkan',
    );
    if (picked == null || !mounted) return;
    final from = DateUtils.dateOnly(picked.start);
    final to = DateUtils.dateOnly(picked.end);
    if (!isCustomRangeAllowed(from, to)) {
      showBmkgToast(
        context,
        message: 'Rentang kustom maksimal 366 hari. Persempit rentang lalu coba lagi.',
        tone: BmkgTone.error,
        hideBalance: ref.read(hideBalanceProvider),
      );
      return;
    }
    rangeCtl.select(ReportRange(ReportPeriod.custom, from: from, to: to));
  }

  /// Exports the selected period with the active history filter, whichever sub-tab is showing:
  /// physical temp file, shared, then deleted.
  Future<void> _export() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    File? file;
    try {
      final range = ref.read(reportRangeProvider);
      final filter = ref.read(historyFilterProvider);
      final bytes = await ref.read(reportsRepositoryProvider).exportCsv(range, filter: filter);
      final d = range.dates();
      String stamp(DateTime x) => ymd(x).replaceAll('-', '');
      final dir = await ref.read(exportTempDirProvider)();
      file = File('${dir.path}/bmkg-laporan-${stamp(d.from)}-${stamp(d.to)}.csv');
      await file.writeAsBytes(bytes, flush: true);
      await ref.read(exportShareProvider)(ShareParams(files: [XFile(file.path, mimeType: 'text/csv')]));
    } on ApiException catch (e) {
      if (mounted && e.status != 401) {
        showBmkgToast(context, title: _privateError(ref, e.title ?? 'Export gagal'), message: _privateError(ref, e.message), tone: BmkgTone.error);
      }
    } catch (_) {
      if (mounted) showBmkgToast(context, message: 'Export CSV gagal dibagikan. Coba lagi.', tone: BmkgTone.error, hideBalance: ref.read(hideBalanceProvider));
    } finally {
      try {
        await file?.delete();
      } catch (_) {
        // Temp cleanup is best-effort.
      }
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final range = ref.watch(reportRangeProvider);
    final report = ref.watch(cashflowProvider);
    // After switching period the provider keeps the previous period's report until the new one
    // arrives (or fails); never show it under the new period's label.
    final data = switch (report.value) {
      final v? when v.requested == null || v.requested == range => v,
      _ => null,
    };
    return Scaffold(
      backgroundColor: c.bgCanvas,
      appBar: BmkgTopBar(
        title: 'Laporan',
        type: BmkgTopBarType.root,
        actions: [
          BmkgTopBarAction(icon: BmkgIcons.send, label: 'Export CSV', pillLabel: 'Export', loading: _exporting, onPressed: _exporting ? null : _export),
          BmkgTopBarAction(icon: BmkgIcons.calendar, label: 'Pilih rentang tanggal', onPressed: _pickCustom),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          _retry();
          await ref.read(cashflowProvider.future);
        },
        child: ListView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            BmkgSegmentControl<_Sub>(
              segments: const [
                BmkgSegment(value: _Sub.summary, label: 'Ringkasan'),
                BmkgSegment(value: _Sub.history, label: 'Riwayat'),
              ],
              selected: _sub,
              onChanged: (s) => setState(() => _sub = s),
            ),
            // Smooth fade transition when switching Summary <-> History matching the segment pill movement.
            AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              layoutBuilder: (currentChild, previousChildren) => Stack(alignment: Alignment.topCenter, children: [...previousChildren, ?currentChild]),
              child: _sub == _Sub.history
                  ? const Padding(key: ValueKey(_Sub.history), padding: EdgeInsets.only(top: 12), child: _History())
                  : Column(
                      key: const ValueKey(_Sub.summary),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Figma: 12dp gap between blocks. Chips have a 48dp hit target (36dp pill offset 6dp), so 6 + 6 = 12.
                        const SizedBox(height: 6),
                        _PeriodPills(
                          range: range,
                          onSelect: (p) => ref.read(reportRangeProvider.notifier).select(ReportRange(p)),
                          onClearCustom: () => ref.read(reportRangeProvider.notifier).select(const ReportRange(ReportPeriod.month)),
                        ),
                        const SizedBox(height: 6),
                        if (report.hasError && data != null) ...[
                          BmkgCallout(
                            tone: BmkgTone.error,
                            title: 'Gagal memuat data terbaru',
                            message: _privateError(ref, ApiException.from(report.error!).message),
                            actionLabel: 'Coba Lagi',
                            onAction: _retry,
                          ),
                          const SizedBox(height: 16),
                        ],
                        ...switch ((data, report.error)) {
                          (final value?, _) => [
                            _SummaryCard(report: value, range: range),
                            const SizedBox(height: 12),
                            _CategoryCard(
                              report: value,
                              range: range,
                              showBars: _showBars,
                              onShowBarsChanged: (v) => setState(() => _showBars = v),
                              onAdd: widget.onAddTransaction,
                              onShowTransactions: (categoryId) {
                                ref.read(historyFilterProvider.notifier).apply(type: TxType.expense, categoryId: categoryId);
                                setState(() => _sub = _Sub.history);
                              },
                            ),
                          ],
                          (null, final error?) => [
                            BmkgLoadError(compact: true, title: 'Laporan belum bisa dimuat', message: _privateError(ref, ApiException.from(error).message), onRetry: _retry),
                          ],
                          _ => const [_Skeleton()],
                        },
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Period pills + `Custom` pill (e.g. `1–15 Des ×`) shown only when a custom range is active.
class _PeriodPills extends StatelessWidget {
  const _PeriodPills({required this.range, required this.onSelect, required this.onClearCustom});
  final ReportRange range;
  final ValueChanged<ReportPeriod> onSelect;
  final VoidCallback onClearCustom;

  static String _custom(ReportRange r) {
    final f = r.from!, t = r.to!;
    if (f == t) return '${f.day} ${monthsShort[f.month - 1]}';
    return f.month == t.month && f.year == t.year
        ? '${f.day}–${t.day} ${monthsShort[t.month - 1]}'
        : '${f.day} ${monthsShort[f.month - 1]} – ${t.day} ${monthsShort[t.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    final custom = range.period == ReportPeriod.custom;
    Widget chip(String label, ReportPeriod p) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: BmkgPillChip(label: label, selected: range.period == p, onTap: () => onSelect(p)),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          chip('Minggu ini', ReportPeriod.week),
          chip('Bulan ini', ReportPeriod.month),
          chip('3 Bulan', ReportPeriod.threeMonths),
          chip('Tahun ini', ReportPeriod.year),
          if (custom) BmkgPillChip(label: _custom(range), selected: true, leadingIcon: BmkgIcons.calendar, onTap: null, onClear: onClearCustom),
        ],
      ),
    );
  }
}

String _periodLabel(ReportRange range, CashflowReport r) => switch (range.period) {
  ReportPeriod.week => 'minggu ini',
  ReportPeriod.month => '${monthsLong[r.from.month - 1]} ${r.from.year}',
  ReportPeriod.threeMonths => '3 bulan terakhir',
  ReportPeriod.year => 'tahun ini',
  ReportPeriod.custom when r.from == r.to => formatDate(r.from),
  ReportPeriod.custom when r.from.year == r.to.year => '${r.from.day} ${monthsShort[r.from.month - 1]} – ${formatDate(r.to)}',
  ReportPeriod.custom => '${formatDate(r.from)} – ${formatDate(r.to)}',
};

/// Combined Cashflow card: Net Surplus/Deficit (hero) + Income | Expense. Internal transfers are excluded.
class _SummaryCard extends ConsumerWidget {
  const _SummaryCard({required this.report, required this.range});
  final CashflowReport report;
  final ReportRange range;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.bmkg;
    final hidden = ref.watch(hideBalanceProvider);
    String money(String v, {String prefix = ''}) => hidden ? maskedAmount : '$prefix${formatRupiah(v)}';
    final net = toCents(report.netSurplus);
    final netColor = net > 0 ? c.incomeText : (net < 0 ? c.expenseText : c.textPrimary);
    final avg = report.monthlySurplus;
    final note = switch (report.surplusSource) {
      _ when hidden => 'Nominal disembunyikan. Persentase tetap tampil.',
      'history' when avg != null => 'Rata-rata surplus ${formatRupiah(avg)}/bln (dipakai untuk estimasi Goal).',
      'target' when avg != null => 'Estimasi Goal memakai target tabungan ${formatRupiah(avg)}/bln sampai riwayatmu 30 hari.',
      _ => null,
    };
    // Figma: icon badge 28 + label 11 + value 13/20.
    Widget metric(String label, String amount, Color color, {required String icon, required Color bg}) => Expanded(
      child: Row(
        children: [
          BmkgIconBadge(icon: icon, fg: color, bg: bg, size: 28, iconSize: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: BmkgText.caption(c.textSecondary)),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(money(amount), style: BmkgText.bodyStrong(color, true)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return BmkgCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Figma: title on the left, "Tanpa transfer antar dompet" on the right; wraps at large text scales.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            runSpacing: 2,
            children: [
              Text('${net < 0 ? 'Defisit Bersih' : 'Surplus Bersih'} · ${_periodLabel(range, report)}', style: BmkgText.caption(c.textSecondary)),
              Text('Tanpa transfer antar dompet', style: BmkgText.caption(c.textSecondary)),
            ],
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(money(report.netSurplus, prefix: net > 0 ? '+' : ''), style: BmkgText.amountDisplay(netColor)),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              metric('Pemasukan', report.income, c.incomeText, icon: BmkgIcons.arrowLeftDown, bg: c.incomeBg),
              const SizedBox(width: 12),
              metric('Pengeluaran', report.expense, c.expenseText, icon: BmkgIcons.arrowRightUp, bg: c.expenseBg),
            ],
          ),
          // Intentional functional deviation from Figma: Goal estimate source / Hide Balance note.
          if (note != null) ...[const SizedBox(height: 8), Text(note, style: BmkgText.caption(c.textSecondary, true).copyWith(fontWeight: FontWeight.w400))],
        ],
      ),
    );
  }
}

/// Whole-number share, with "<1%" for tiny but non-zero slices.
String _percent(int part, int total) {
  if (total <= 0 || part <= 0) return '0%';
  final p = (part * 100 / total).round();
  return p == 0 ? '<1%' : '$p%';
}

/// Spending by category: `Donut | Bar Tren` toggle, interactive 212dp donut, then 2-line breakdown per category.
class _CategoryCard extends ConsumerStatefulWidget {
  const _CategoryCard({
    required this.report,
    required this.range,
    required this.showBars,
    required this.onShowBarsChanged,
    required this.onAdd,
    required this.onShowTransactions,
  });
  final CashflowReport report;
  final ReportRange range;
  final bool showBars;
  final ValueChanged<bool> onShowBarsChanged;
  final VoidCallback onAdd;

  /// Jump to History filtered by this category.
  final ValueChanged<int?> onShowTransactions;

  @override
  ConsumerState<_CategoryCard> createState() => _CategoryCardState();
}

class _CategoryCardState extends ConsumerState<_CategoryCard> {
  static const _pageSize = 5;
  bool get _bars => widget.showBars;
  int? _selected;
  int? _trendActive;
  int _page = 0;
  bool _otherGroupSelected = false;
  double _dragDx = 0;

  void _selectCategory(int? index) {
    setState(() {
      _selected = index;
      _otherGroupSelected = false;
      if (index != null) _page = 0;
    });
  }

  @override
  void didUpdateWidget(covariant _CategoryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.range != widget.range) _trendActive = null;
    if (oldWidget.report != widget.report) {
      _selected = null;
      _otherGroupSelected = false;
      _page = 0;
    }
  }

  /// Stacked trend for the selected period (one request); stale responses are never rendered.
  Widget _trendChart(BuildContext context, bool hidden) {
    final c = context.bmkg;
    final trend = ref.watch(trendProvider);
    final value = trend.value;
    // Sweep B2: an error after data was shown replaces the chart with the callout —
    // the old period's graph is never kept under the new label.
    if (trend.hasError) {
      return BmkgCallout(
        tone: BmkgTone.error,
        title: 'Gagal memuat tren',
        message: _privateError(ref, ApiException.from(trend.error!).message),
        actionLabel: 'Coba Lagi',
        onAction: () => ref.invalidate(trendProvider),
      );
    }
    if (value != null && (value.requested == null || value.requested == widget.range)) {
      final active = value.buckets.isEmpty ? 0 : (_trendActive ?? value.buckets.length - 1).clamp(0, value.buckets.length - 1);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BmkgStackedBarTrend(
            bars: [
              for (final b in value.buckets)
                BmkgStackedBar(
                  label: b.label,
                  rangeLabel: b.rangeLabel,
                  totalText: hidden ? maskedAmount : formatRupiahCompact(b.total),
                  segments: [
                    for (final seg in b.segments)
                      BmkgStackedSegment(label: seg.name, value: toCents(seg.amount).toDouble(), color: categoryColor(context, seg.icon)),
                  ],
                ),
            ],
            activeIndex: active,
            onSelect: (i) => setState(() => _trendActive = i),
            hidden: hidden,
          ),
          if (value.topCategories.isNotEmpty) ...[
            const SizedBox(height: 12),
            // Sweep B5: a very long category name ellipsizes inside the wrap width
            // instead of overflowing at large text scale.
            LayoutBuilder(
              builder: (context, constraints) => Wrap(
                spacing: 12,
                runSpacing: 6,
                children: [
                  for (final cat in value.topCategories)
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(color: categoryColor(context, cat.icon), shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(cat.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.caption(c.textSecondary)),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      );
    }
    return const BmkgSkeleton(height: 212);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final report = widget.report;
    final hidden = ref.watch(hideBalanceProvider);
    String money(String v) => hidden ? maskedAmount : formatRupiah(v);
    final items = report.categories.where((k) => toCents(k.amount) > 0).toList();
    final total = items.fold<int>(0, (s, k) => s + toCents(k.amount));
    final title = Text('Pengeluaran per kategori', style: BmkgText.headingSection(c.textPrimary));

    if (items.isEmpty) {
      final none = toCents(report.income) == 0;
      return BmkgCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: title),
                BmkgChartToggle(showBars: _bars, onChanged: widget.onShowBarsChanged),
              ],
            ),
            const SizedBox(height: 16),
            if (_bars)
              _trendChart(context, hidden)
            else ...[
              Center(
                child: BmkgIcon(BmkgIcons.pieChart, role: BmkgIconRole.content, size: 40, color: c.textMuted),
              ),
              const SizedBox(height: 8),
              Text(
                none ? 'Belum ada transaksi pada periode ini' : 'Belum ada pengeluaran pada periode ini',
                textAlign: TextAlign.center,
                style: BmkgText.body(c.textSecondary),
              ),
              if (none) ...[const SizedBox(height: 16), BmkgButton(label: 'Catat Transaksi', onPressed: widget.onAdd)],
            ],
          ],
        ),
      );
    }

    final selected = _selected != null && _selected! < items.length ? _selected : null;
    final Widget chart;
    if (_bars) {
      chart = _trendChart(context, hidden);
    } else {
      // When categories > 5, show the top 4 + 1 grouped "N kategori lainnya" slice
      // in the Donut so visual proportions stay honest and the ring doesn't break into tiny dots.
      // The full category list remains viewable & tappable via Slide 1..N below the Donut.
      const maxTopSlices = 4;
      final grouped = items.length > 5;
      final tail = grouped ? items.sublist(maxTopSlices) : const <CategorySpend>[];
      final tailCents = tail.fold<int>(0, (s, k) => s + toCents(k.amount));
      final tailDecimal = '${tailCents ~/ 100}.${(tailCents % 100).toString().padLeft(2, '0')}';
      final tailLabel = '${tail.length} kategori lainnya';
      final selectedInTail = grouped && selected != null && selected >= maxTopSlices;

      final donutSegments = grouped
          ? [
              for (var i = 0; i < maxTopSlices; i++)
                BmkgDonutSegment(label: items[i].name, value: toCents(items[i].amount).toDouble(), color: categoryColor(context, items[i].icon)),
              BmkgDonutSegment(
                label: tailLabel,
                value: tailCents.toDouble(),
                color: selectedInTail ? categoryColor(context, items[selected].icon) : c.category('other').fg,
              ),
            ]
          : [for (final k in items) BmkgDonutSegment(label: k.name, value: toCents(k.amount).toDouble(), color: categoryColor(context, k.icon))];

      final int? donutSelected = selected != null
          ? (grouped && selected >= maxTopSlices ? maxTopSlices : selected)
          : (grouped && _otherGroupSelected ? maxTopSlices : null);

      String? percentOverride;
      if (selectedInTail && total > 0) {
        final p = (toCents(items[selected].amount) * 100 / total).round();
        percentOverride = p == 0 ? '<1%' : '$p%';
      }

      chart = Center(
        child: BmkgDonutChart(
          segments: donutSegments,
          selectedIndex: donutSelected,
          onSelect: (sliceIdx) {
            if (sliceIdx == null) {
              setState(() {
                _selected = null;
                _otherGroupSelected = false;
              });
            } else if (grouped && sliceIdx == maxTopSlices) {
              setState(() {
                _selected = null;
                _otherGroupSelected = !_otherGroupSelected;
                if (_otherGroupSelected) _page = 1;
              });
            } else {
              _selectCategory(sliceIdx);
            }
          },
          totalLabel: 'Pengeluaran',
          totalText: money(report.expense),
          selectedLabelOverride: selected != null ? items[selected].name : (grouped && _otherGroupSelected ? tailLabel : null),
          selectedText: selected != null ? money(items[selected].amount) : (grouped && _otherGroupSelected ? money(tailDecimal) : null),
          selectedPercentOverride: percentOverride,
          selectedCountText: selected != null ? 'Lihat transaksi' : (grouped && _otherGroupSelected ? 'Lihat di Slide 2' : null),
          onShowTransactions: selected != null
              ? () => widget.onShowTransactions(items[selected].categoryId)
              : (grouped && _otherGroupSelected ? () => setState(() => _page = 1) : null),
          hidden: hidden,
        ),
      );
    }

    // List order: the selected Donut category always floats to the top so it's immediately visible.
    final ordered = [
      ?selected,
      for (var i = 0; i < items.length; i++)
        if (i != selected) i,
    ];
    final pageCount = (ordered.length + _pageSize - 1) ~/ _pageSize;
    final page = _page.clamp(0, pageCount - 1);
    final start = page * _pageSize;
    final end = (start + _pageSize).clamp(0, ordered.length);
    final pageIndices = ordered.sublist(start, end);

    Widget buildRows(List<int> indices) => Column(
      key: ValueKey('cat-page-$page-$selected-${items.length}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (pos, idx) in indices.indexed) ...[
          if (pos > 0) const SizedBox(height: 4),
          _CategoryRow(
            spend: items[idx],
            total: total,
            hidden: hidden,
            selected: selected == idx,
            onTap: hidden ? null : () => _selectCategory(selected == idx ? null : idx),
          ),
        ],
      ],
    );

    // Figma: 8dp card padding (+8 on header) so breakdown rows get their own highlight inset; 4dp gap between rows.
    return BmkgCard(
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Expanded(child: title),
                BmkgChartToggle(showBars: _bars, onChanged: widget.onShowBarsChanged),
              ],
            ),
          ),
          const SizedBox(height: 12),
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (currentChild, previousChildren) => Stack(alignment: Alignment.topCenter, children: [...previousChildren, ?currentChild]),
            child: KeyedSubtree(
              key: ValueKey(_bars),
              child: _bars ? Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: chart) : chart,
            ),
          ),
          const SizedBox(height: 12),
          if (pageCount <= 1)
            buildRows(pageIndices)
          else ...[
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragStart: (_) => _dragDx = 0,
              onHorizontalDragUpdate: (d) => _dragDx += d.delta.dx,
              onHorizontalDragEnd: (d) {
                final v = d.primaryVelocity ?? 0;
                if ((_dragDx <= -40 || v < -150) && page < pageCount - 1) {
                  setState(() => _page = page + 1);
                } else if ((_dragDx >= 40 || v > 150) && page > 0) {
                  setState(() => _page = page - 1);
                }
                _dragDx = 0;
              },
              child: AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                child: buildRows(pageIndices),
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Slide ${page + 1} dari $pageCount (${items.length} kategori)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BmkgText.caption(c.textSecondary, true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _SlideNavButton(flip: true, label: 'Slide kategori sebelumnya', onTap: page > 0 ? () => setState(() => _page = page - 1) : null),
                      for (var p = 0; p < pageCount; p++)
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _page = p),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              curve: Curves.easeOutCubic,
                              width: p == page ? 20 : 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: p == page ? c.brandPrimary : c.borderControl.withValues(alpha: 0.4),
                                borderRadius: BorderRadius.circular(BmkgRadius.full),
                              ),
                            ),
                          ),
                        ),
                      _SlideNavButton(label: 'Slide kategori berikutnya', onTap: page < pageCount - 1 ? () => setState(() => _page = page + 1) : null),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Compact 36dp arrow button to switch category breakdown slides (in addition to horizontal swipe).
class _SlideNavButton extends StatelessWidget {
  const _SlideNavButton({required this.label, required this.onTap, this.flip = false});
  final String label;
  final VoidCallback? onTap;
  final bool flip;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final icon = BmkgIcon(BmkgIcons.altArrowRight, size: 16, color: onTap == null ? c.textDisabled : c.textSecondary);
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 36,
          height: 36,
          child: Center(child: flip ? Transform.flip(flipX: true, child: icon) : icon),
        ),
      ),
    );
  }
}

/// 2-line breakdown (Figma `CatRow`): IconBadge 32 + name (wraps, no ellipsis) + amount + percent badge; then 6dp bar
/// aligned with text (44dp indent). The selected slice's row is highlighted (bgSubtle + 40% category color border).
class _CategoryRow extends StatelessWidget {
  const _CategoryRow({required this.spend, required this.total, required this.hidden, required this.selected, this.onTap});
  final CategorySpend spend;
  final int total;
  final bool hidden;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final color = categoryColor(context, spend.icon);
    final cents = toCents(spend.amount);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(BmkgRadius.r12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? c.bgSubtle : Colors.transparent,
          borderRadius: BorderRadius.circular(BmkgRadius.r12),
          border: Border.all(color: selected ? color.withValues(alpha: 0.4) : Colors.transparent),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CategoryBadge(spend.icon, size: 32),
                const SizedBox(width: 12),
                Expanded(child: Text(spend.name, style: BmkgText.bodyStrong(c.textPrimary))),
                const SizedBox(width: 12),
                Text(hidden ? maskedAmount : formatRupiah(spend.amount), style: BmkgText.bodyStrong(c.textPrimary, true)),
                const SizedBox(width: 8),
                BmkgBadge(_percent(cents, total)),
              ],
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(left: 44),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(BmkgRadius.full),
                child: Container(
                  height: 6,
                  color: c.bgSubtle,
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: (cents / total).clamp(0.0, 1.0),
                    heightFactor: 1,
                    child: ColoredBox(color: color),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// History sub-tab: pill search, filter chips `Semua / Keluar / Masuk / Transfer / Filter`, grouped by date.
class _History extends ConsumerStatefulWidget {
  const _History();

  @override
  ConsumerState<_History> createState() => _HistoryState();
}

class _HistoryState extends ConsumerState<_History> {
  late final _search = TextEditingController(text: ref.read(historyFilterProvider).q);
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearch(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => ref.read(historyFilterProvider.notifier).search(q));
  }

  Future<void> _open(Txn t) async {
    final message = await openTransactionDetail(context, t);
    if (message != null && mounted) showBmkgToast(context, message: message);
  }

  void _type(HistoryFilter f, TxType? t) =>
      ref.read(historyFilterProvider.notifier).apply(type: t, categoryId: t == TxType.transfer ? null : f.categoryId, accountId: f.accountId);

  static String _day(DateTime d, DateTime today) => switch (today.difference(d).inDays) {
    0 => 'Hari ini',
    1 => 'Kemarin',
    _ => d.year == today.year ? '${d.day} ${monthsShort[d.month - 1]}' : formatDate(d),
  };

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final filter = ref.watch(historyFilterProvider);
    final history = ref.watch(historyProvider);
    final accounts = ref.watch(accountsProvider).value?.accounts ?? const <Account>[];
    final categories = ref.watch(categoriesProvider).value ?? const <Category>[];
    final value = history.value;
    final extra = (filter.categoryId != null ? 1 : 0) + (filter.accountId != null ? 1 : 0);

    final Widget list = switch (history) {
      AsyncValue(:final error?) when value == null => BmkgLoadError(
        compact: true,
        title: 'Riwayat belum bisa dimuat',
        message: _privateError(ref, ApiException.from(error).message),
        onRetry: () => ref.invalidate(historyProvider),
      ),
      _ when value == null || history.isLoading && !history.isRefreshing => Semantics(
        container: true,
        label: 'Memuat riwayat',
        child: Column(
          children: [
            for (var i = 0; i < 4; i++) ...[const BmkgSkeleton(height: 64, radius: BmkgRadius.r16), const SizedBox(height: 8)],
          ],
        ),
      ),
      _ when value.items.isEmpty =>
        filter.isEmpty
            ? const BmkgEmptyState(compact: true, icon: BmkgIcons.pen, title: 'Belum ada transaksi', message: 'Transaksi pada periode ini akan muncul di sini.')
            : BmkgEmptyState(
                compact: true,
                icon: BmkgIcons.magnifier,
                title: 'Tidak ada transaksi yang cocok',
                message: 'Coba kata kunci lain atau ubah filter.',
                actionLabel: 'Reset Pencarian & Filter',
                onAction: () {
                  _search.clear();
                  ref.read(historyFilterProvider.notifier)
                    ..search('')
                    ..apply();
                },
              ),
      _ => _grouped(context, value.items, accounts, categories),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _search,
          onChanged: (q) {
            setState(() {}); // shows/hides the clear button
            _onSearch(q);
          },
          textInputAction: TextInputAction.search,
          style: BmkgText.body(c.textPrimary),
          decoration: InputDecoration(
            hintText: 'Cari catatan atau merchant',
            hintStyle: BmkgText.body(c.textMuted),
            filled: true,
            fillColor: c.bgSurface,
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
            prefixIcon: Padding(
              padding: const EdgeInsets.all(12),
              child: BmkgIcon(BmkgIcons.magnifier, size: 20, color: c.textSecondary),
            ),
            suffixIcon: _search.text.isEmpty
                ? null
                : BmkgIconButton(
                    icon: BmkgIcons.closeCircle,
                    semanticLabel: 'Hapus pencarian',
                    iconSize: 20,
                    onPressed: () {
                      _search.clear();
                      _onSearch('');
                      setState(() {});
                    },
                  ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(BmkgRadius.full),
              borderSide: BorderSide(color: c.borderSubtle),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(BmkgRadius.full),
              borderSide: BorderSide(color: c.borderSubtle),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(BmkgRadius.full),
              borderSide: BorderSide(color: c.brandPrimary, width: 2),
            ),
          ),
        ),
        const SizedBox(height: 6),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (label, t) in [('Semua', null), ('Keluar', TxType.expense), ('Masuk', TxType.income), ('Transfer', TxType.transfer)]) ...[
                BmkgPillChip(label: label, selected: filter.type == t, onTap: () => _type(filter, t)),
                const SizedBox(width: 6),
              ],
              BmkgPillChip(
                label: extra == 0 ? 'Filter' : 'Filter ($extra)',
                leadingIcon: BmkgIcons.filter,
                selected: extra > 0,
                onTap: () => showHistoryFilterSheet(context, accounts: accounts, categories: categories),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        list,
        if (value != null && value.items.isNotEmpty) _Footer(state: value),
      ],
    );
  }

  /// Grouped by date (`Hari ini`, `Kemarin`, `2 Des`) inside clean cards.
  Widget _grouped(BuildContext context, List<Txn> items, List<Account> accounts, List<Category> categories) {
    final c = context.bmkg;
    final today = DateUtils.dateOnly(DateTime.now());
    final groups = <DateTime, List<Txn>>{};
    for (final t in items) {
      groups.putIfAbsent(DateUtils.dateOnly(t.transactedAt), () => []).add(t);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final e in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 8, bottom: 8),
            child: Text(_day(e.key, today), style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w600)),
          ),
          BmkgCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Column(
              children: [
                for (final (i, t) in e.value.indexed) ...[
                  if (i > 0) Divider(height: 1, color: c.borderSubtle),
                  TransactionTile(txn: t, accounts: accounts, categories: categories, when: hm(t.transactedAt), onTap: () => _open(t)),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _Footer extends ConsumerWidget {
  const _Footer({required this.state});
  final HistoryState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final more = ref.read(historyProvider.notifier).loadMore;
    if (state.loadingMore) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(
          child: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2, semanticsLabel: 'Memuat transaksi berikutnya')),
        ),
      );
    }
    if (state.moreError case final e?) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: BmkgCallout(tone: BmkgTone.error, title: 'Gagal memuat transaksi berikutnya', message: _privateError(ref, e.message), actionLabel: 'Coba Lagi', onAction: more),
      );
    }
    if (!state.hasMore) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: BmkgButton(label: 'Muat lebih banyak', variant: BmkgButtonVariant.ghost, onPressed: more),
    );
  }
}

/// Filter sheet: category and wallet (type is controlled by page chips). Archived items remain listed because history may contain them.
Future<void> showHistoryFilterSheet(BuildContext context, {required List<Account> accounts, required List<Category> categories}) => showBmkgBottomSheet<void>(
  context,
  builder: (_) => _FilterSheet(accounts: accounts, categories: categories),
);

class _FilterSheet extends ConsumerStatefulWidget {
  const _FilterSheet({required this.accounts, required this.categories});
  final List<Account> accounts;
  final List<Category> categories;

  @override
  ConsumerState<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends ConsumerState<_FilterSheet> {
  late final HistoryFilter _start = ref.read(historyFilterProvider);
  late int? _categoryId = _start.categoryId;
  late int? _accountId = _start.accountId;

  Future<int?> _pick(String title, List<(int?, String)> options, int? current) async {
    final result = await showBmkgBottomSheet<({int? id})>(
      context,
      builder: (ctx) => BmkgSheetBody(
        title: title,
        children: [
          for (final (id, label) in options)
            BmkgListRow(
              title: label,
              trailing: id == current ? BmkgIcon(BmkgIcons.checkCircle, role: BmkgIconRole.emphasis, color: ctx.bmkg.brandPrimary) : null,
              chevron: false,
              onTap: () => Navigator.pop(ctx, (id: id)),
            ),
        ],
      ),
    );
    return result == null ? current : result.id;
  }

  @override
  Widget build(BuildContext context) {
    final type = _start.type;
    // Category filter only applies to Keluar/Masuk; transfers have no category of their own.
    final categories = widget.categories.where(
      (k) => switch (type) {
        TxType.expense => k.type == CategoryType.expense,
        TxType.income => k.type == CategoryType.income,
        _ => true,
      },
    );
    String archived(String name, bool a) => a ? '$name (diarsipkan)' : name;
    final categoryName = widget.categories.where((k) => k.id == _categoryId).firstOrNull?.name;
    final accountName = widget.accounts.where((a) => a.id == _accountId).firstOrNull?.name;
    return BmkgSheetBody(
      title: 'Filter Riwayat',
      children: [
        if (type != TxType.transfer) ...[
          BmkgPickerField(
            label: 'Kategori',
            value: categoryName,
            placeholder: 'Semua kategori',
            onTap: () async {
              final id = await _pick('Kategori', [
                (null, 'Semua kategori'),
                for (final k in categories) (k.id, archived(type == null ? '${k.name} · ${k.type.label}' : k.name, k.isArchived)),
              ], _categoryId);
              if (mounted) setState(() => _categoryId = id);
            },
          ),
          const SizedBox(height: 16),
        ],
        BmkgPickerField(
          label: 'Dompet',
          value: accountName,
          placeholder: 'Semua dompet',
          onTap: () async {
            final id = await _pick('Dompet', [(null, 'Semua dompet'), for (final a in widget.accounts) (a.id, archived(a.name, a.isArchived))], _accountId);
            if (mounted) setState(() => _accountId = id);
          },
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(
              child: BmkgButton(
                label: 'Reset',
                variant: BmkgButtonVariant.secondary,
                onPressed: () {
                  ref.read(historyFilterProvider.notifier).apply(type: type);
                  Navigator.pop(context);
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: BmkgButton(
                label: 'Terapkan',
                onPressed: () {
                  ref.read(historyFilterProvider.notifier).apply(type: type, categoryId: _categoryId, accountId: _accountId);
                  Navigator.pop(context);
                },
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Skeleton extends StatelessWidget {
  const _Skeleton();

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: 'Memuat',
    child: const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BmkgSkeleton(height: 140, radius: BmkgRadius.r16),
        SizedBox(height: 16),
        BmkgSkeleton(height: 320, radius: BmkgRadius.r16),
      ],
    ),
  );
}

String _privateError(WidgetRef ref, String message) => ref.watch(hideBalanceProvider) ? maskRupiahIn(message) : message;
