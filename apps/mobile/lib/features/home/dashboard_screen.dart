import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/calendar.dart';
import '../../core/money.dart';
import '../../core/privacy.dart';
import '../../design_system/buttons.dart';
import '../../design_system/cards.dart';
import '../../design_system/domain_cards.dart';
import '../../design_system/feedback.dart';
import '../../design_system/icons.dart';
import '../../design_system/sheets.dart';
import '../../design_system/theme.dart';
import '../../design_system/tokens.dart';
import '../accounts/accounts_screen.dart' show AccountsScreen, showAccountSheet;
import '../auth/auth_controller.dart';
import '../inbox/inbox_screen.dart';
import '../pockets/pockets_screen.dart' show PocketTile;
import '../transactions/transaction_detail_screen.dart';
import '../transactions/transaction_tile.dart';
import '../transactions/transactions_repository.dart';

/// SCR-02 · Home (Dashboard).
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({
    super.key,
    required this.onAddTransaction,
    required this.onScan,
    required this.onOpenGoals,
    this.onOpenPockets,
    required this.onOpenHistory,
  });

  /// `Catat` Quick Action and empty-state "Catat Transaksi Pertama" button: opens SCR-03.
  final VoidCallback onAddTransaction;
  final VoidCallback onScan;

  /// Switches to the Goals section of Pockets & Goals (Goal card / Goal prompt).
  final VoidCallback onOpenGoals;

  /// Switches to the Pockets tab (`Disisihkan` tile); defaults to [onOpenGoals].
  final VoidCallback? onOpenPockets;

  /// Switches to Reports > History (transactions `Lihat semua`).
  final VoidCallback onOpenHistory;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(dashboardProvider);
    final data = async.value;
    void retry() => ref.invalidate(dashboardProvider);
    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: () => ref.refresh(dashboardProvider.future),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 36),
          children: [
            SizedBox(
              height: 64,
              child: Row(
                children: [
                  const Expanded(child: _Greeting()),
                  BmkgIconButton(
                    icon: BmkgIcons.inbox,
                    style: BmkgIconButtonStyle.ghost,
                    semanticLabel: (data?.summary.pendingInboxCount ?? 0) > 0
                        ? 'Inbox Review, ${data!.summary.pendingInboxCount} menunggu ditinjau'
                        : 'Inbox Review',
                    badgeText: (data?.summary.pendingInboxCount ?? 0) > 0 ? _badgeCount(data!.summary.pendingInboxCount) : null,
                    onPressed: () => openInbox(context),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            if (async.hasError && data != null) ...[
              // Refresh failed: keep showing the last loaded data beneath the banner/callout.
              if (ApiException.from(async.error!).isNetwork)
                BmkgStatusBanner(
                  kind: BmkgBannerKind.offline,
                  title: 'Sedang offline',
                  message: 'Menampilkan data terakhir pukul ${_hm(data.fetchedAt)}.',
                  actionLabel: 'Coba Lagi',
                  onAction: retry,
                  margin: EdgeInsets.zero,
                )
              else
                BmkgCallout(
                  tone: BmkgTone.error,
                  title: 'Gagal memuat data terbaru',
                  message: '${_privateError(ref, ApiException.from(async.error!).message)} Menampilkan data terakhir pukul ${_hm(data.fetchedAt)}.',
                  actionLabel: 'Coba Lagi',
                  onAction: retry,
                ),
              const SizedBox(height: 12),
            ],
            ...switch (async) {
              AsyncValue(:final value?) => _content(context, ref, value),
              AsyncValue(:final error?) => [_LoadError(error: ApiException.from(error), onRetry: retry)],
              _ => const [_Skeleton()],
            },
          ],
        ),
      ),
    );
  }

  List<Widget> _content(BuildContext context, WidgetRef ref, DashboardData d) {
    final hasActiveAccount = d.accounts.any((a) => !a.isArchived);
    final pending = d.summary.pendingInboxCount;
    final recent = d.summary.recent.take(4).toList();
    return [
      _BalanceCard(summary: d.summary, onOpenWallets: () => _openWallets(context), onOpenGoals: onOpenPockets ?? onOpenGoals),
      const SizedBox(height: 16),
      Row(
        children: [
          Expanded(child: BmkgQuickAction(icon: BmkgIcons.addCircle, label: 'Catat', onTap: onAddTransaction)),
          Expanded(child: BmkgQuickAction(icon: BmkgIcons.scanner, label: 'Scan Nota', onTap: onScan)),
          Expanded(child: BmkgQuickAction(icon: BmkgIcons.wallet, label: 'Dompet', onTap: () => _openWallets(context))),
        ],
      ),
      // Compact Inbox Strip: shown only when there are pending items.
      if (pending > 0) ...[const SizedBox(height: 12), _InboxStrip(pending: pending, onTap: () => openInbox(context))],
      // Priority goal renders directly below the strip (no header); without a goal, show a prompt to create the first one.
      const SizedBox(height: 24),
      if (d.summary.priorityGoal case final goal?) PocketTile(pocket: goal, minimal: true, onTap: onOpenGoals) else _GoalPrompt(onTap: onOpenGoals),
      const SizedBox(height: 24),
      if (!hasActiveAccount)
        BmkgEmptyState(
          compact: true,
          icon: BmkgIcons.wallet,
          title: 'Belum ada dompet aktif',
          message: 'Tambahkan rekening bank, e-wallet, atau uang tunai beserta saldo awalnya untuk mulai mencatat.',
          actionLabel: 'Tambah Dompet',
          onAction: () => showAccountSheet(context),
        )
      else if (d.summary.recent.isEmpty) ...[
        const BmkgSectionHeader('Transaksi Terakhir'),
        const SizedBox(height: 8),
        BmkgCard(
          padding: EdgeInsets.zero,
          child: BmkgEmptyState(
            compact: true,
            icon: BmkgIcons.pen,
            title: 'Belum ada transaksi',
            message: 'Catat pengeluaran pertamamu. Cukup ketik nominal, kategori kami tebak otomatis.',
            actionLabel: 'Catat Transaksi',
            onAction: onAddTransaction,
          ),
        ),
      ] else ...[
        BmkgSectionHeader('Transaksi Terakhir', actionLabel: 'Lihat semua', onAction: onOpenHistory),
        const SizedBox(height: 8),
        // "Transaksi Terakhir" card: padding H16 V4, no dividers between rows.
        BmkgCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(
            children: [for (final t in recent) _TxnRow(txn: t, data: d)],
          ),
        ),
      ],
    ];
  }

  void _openWallets(BuildContext context) => Navigator.push<void>(context, MaterialPageRoute(builder: (_) => const AccountsScreen()));
}

class _InboxStrip extends StatelessWidget {
  const _InboxStrip({required this.pending, required this.onTap});
  final int pending;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return Semantics(
      button: true,
      label: '$pending transaksi perlu dicek',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: c.warningBg,
            borderRadius: BorderRadius.circular(BmkgRadius.r16),
            border: Border.all(color: c.warningAlpha16),
          ),
          child: Row(
            children: [
              BmkgIcon(BmkgIcons.inbox, role: BmkgIconRole.emphasis, size: 20, color: c.warningText),
              const SizedBox(width: 8),
              Expanded(child: Text('$pending transaksi perlu dicek', style: BmkgText.bodyStrong(c.warningText))),
              BmkgIcon(BmkgIcons.altArrowRight, size: 20, color: c.warningText),
            ],
          ),
        ),
      ),
    );
  }
}

/// First-goal prompt (Figma Empty Home): 86px card with a small `Buat` button.
class _GoalPrompt extends StatelessWidget {
  const _GoalPrompt({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return BmkgCard(
      child: SizedBox(
        height: 54,
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Mulai nabung buat sesuatu', maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.headingSection(c.textPrimary)),
                  Text(
                    'Buat Goal pertama, kami hitung kapan tercapai.',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            BmkgButton(label: 'Buat', onPressed: onTap, size: BmkgButtonSize.sm, variant: BmkgButtonVariant.secondary, expand: false),
          ],
        ),
      ),
    );
  }
}

/// Full Home error state (Figma): red "Beranda belum bisa dimuat" empty state + `Coba Lagi`, no hero card.
class _LoadError extends StatelessWidget {
  const _LoadError({required this.error, required this.onRetry});
  final ApiException error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 52),
    child: BmkgLoadError(
      compact: true,
      icon: error.isNetwork ? BmkgIcons.wifiOff : BmkgIcons.dangerTriangle,
      title: 'Beranda belum bisa dimuat',
      message: error.isNetwork || error.code == 'TIMEOUT' ? error.message : 'Server BMKG sedang sibuk. Saldo dan transaksimu aman, coba lagi sebentar.',
      onRetry: onRetry,
    ),
  );
}

String _badgeCount(int n) => n > 99 ? '99+' : '$n';

String _hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}.${t.minute.toString().padLeft(2, '0')}';

class _Greeting extends ConsumerWidget {
  const _Greeting();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.bmkg;
    final name = ref.watch(authControllerProvider.select((s) => s.value?.user?.name)) ?? '';
    final first = name.split(' ').first;
    final now = DateTime.now();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: c.brandSoft, shape: BoxShape.circle),
          child: Text(first.isEmpty ? '?' : first[0].toUpperCase(), style: BmkgText.bodyStrong(c.brandText)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Halo, $first', maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.headingSection(c.textPrimary)),
              Text('${weekdaysLong[now.weekday - 1]}, ${now.day} ${monthsShort[now.month - 1]}', style: BmkgText.caption(c.textSecondary)),
            ],
          ),
        ),
      ],
    );
  }
}

/// Hero Balance Card: Aman Dipakai (hero) + `Total Saldo` tile (opens Dompet & Rekening) + `Disisihkan` tile (Pockets tab).
class _BalanceCard extends ConsumerWidget {
  const _BalanceCard({required this.summary, required this.onOpenWallets, required this.onOpenGoals});
  final DashboardSummary summary;
  final VoidCallback onOpenWallets;
  final VoidCallback onOpenGoals;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hidden = ref.watch(hideBalanceProvider);
    String money(String v) => hidden ? maskedAmount : formatRupiah(v);
    return Semantics(
      label: hidden ? 'Nominal disembunyikan' : null,
      child: BmkgHeroBalanceCard(
        freeLabel: 'Aman Dipakai',
        freeText: money(summary.freeBalance),
        totalText: money(summary.totalBalance),
        allocatedText: money(summary.allocated),
        hidden: hidden,
        onToggleHidden: ref.read(hideBalanceProvider.notifier).toggle,
        onHelp: () => showBmkgBottomSheet<void>(context, builder: (_) => const _AmanDipakaiHelp()),
        onTotalTap: onOpenWallets,
        onAllocatedTap: onOpenGoals,
      ),
    );
  }
}

class _AmanDipakaiHelp extends StatelessWidget {
  const _AmanDipakaiHelp();

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return BmkgSheetBody(
      title: 'Apa itu Aman Dipakai?',
      children: [
        Text(
          'Aman Dipakai adalah Total Saldo dikurangi dana yang kamu sisihkan di Kantong & Goals. Itulah uang yang benar-benar bebas kamu belanjakan tanpa mengganggu tabunganmu.',
          style: BmkgText.body(c.textSecondary),
        ),
        const SizedBox(height: 16),
        BmkgButton(label: 'Mengerti', onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}

class _TxnRow extends ConsumerWidget {
  const _TxnRow({required this.txn, required this.data});
  final Txn txn;
  final DashboardData data;

  @override
  Widget build(BuildContext context, WidgetRef ref) => TransactionTile(
    txn: txn,
    accounts: data.accounts,
    categories: data.categories,
    when: _shortWhen(txn.transactedAt),
    timeBelowAmount: true,
    // Matches Reports: always opens Transaction Detail (receipt photo is viewable directly).
    onTap: () async {
      final message = await openTransactionDetail(context, txn);
      if (message != null && context.mounted) showBmkgToast(context, message: message);
    },
  );
}

/// "12.30" today, "Kemarin", or "28 Nov".
String _shortWhen(DateTime t) {
  final days = DateUtils.dateOnly(DateTime.now()).difference(DateUtils.dateOnly(t)).inDays;
  if (days == 0) return _hm(t);
  if (days == 1) return 'Kemarin';
  return '${t.day} ${monthsShort[t.month - 1]}';
}

class _Skeleton extends StatelessWidget {
  const _Skeleton();

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: 'Memuat',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const BmkgSkeleton(height: 164, radius: BmkgRadius.r16),
        const SizedBox(height: 16),
        const Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [BmkgSkeleton(width: 44, height: 44), BmkgSkeleton(width: 44, height: 44), BmkgSkeleton(width: 44, height: 44)],
        ),
        const SizedBox(height: 16),
        const BmkgSkeleton(height: 32, width: 200),
        const SizedBox(height: 16),
        const BmkgSkeleton(height: 200, radius: BmkgRadius.r16),
      ],
    ),
  );
}

String _privateError(WidgetRef ref, String message) => ref.watch(hideBalanceProvider) ? maskRupiahIn(message) : message;
