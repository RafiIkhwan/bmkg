import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/privacy.dart';
import '../../design_system/feedback.dart';
import '../../design_system/icons.dart';
import '../../design_system/navigation.dart';
import '../../design_system/theme.dart';
import '../../design_system/tokens.dart';
import '../notifications/notification_sync.dart';
import '../pockets/pockets_screen.dart';
import '../reports/reports_screen.dart';
import '../scan/scan_screen.dart';
import '../settings/app_update_service.dart';
import '../settings/app_update_sheet.dart';
import '../settings/daily_nudge.dart';
import '../settings/settings_screen.dart';
import '../transactions/transaction_form_screen.dart';
import '../transactions/transactions_repository.dart';
import 'dashboard_screen.dart';

/// Quick menu popover (Figma SCR-02 FAB): width 220, radius 16, 2 rows of 48 (icon 24 + label), 16 above FAB (nav 72 + FAB protrusion 20).
class _QuickMenu extends StatelessWidget {
  const _QuickMenu({required this.onPick});
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    Widget item(String value, String icon, String label) => Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(BmkgRadius.r12),
        onTap: () => onPick(value),
        child: SizedBox(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                ExcludeSemantics(
                  child: BmkgIcon(icon, role: BmkgIconRole.chrome, size: 24, color: c.brandPrimary),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(label, style: BmkgText.bodyStrong(c.textPrimary))),
              ],
            ),
          ),
        ),
      ),
    );
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.only(bottom: 108 + MediaQuery.paddingOf(context).bottom),
        child: Material(
          color: Colors.transparent,
          child: Container(
            width: 220,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: c.bgSurfaceElevated,
              borderRadius: BorderRadius.circular(BmkgRadius.r16),
              border: bmkgDarkBorder(c),
              boxShadow: bmkgRaisedShadow(c),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [item('catat', BmkgIcons.addCircle, 'Catat Transaksi'), item('scan', BmkgIcons.scanner, 'Scan Nota')],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom navigation (Beranda, Laporan, Kantong, Pengaturan) with a centered `+` FAB.
/// FAB: tap = open `Catat Transaksi` (SCR-03) directly, long-press = quick menu `Catat Transaksi / Scan Nota`.
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _tab = 0;
  int _historyRequest = 0;
  int _goalsRequest = 0;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // FR-006 (Android only): send notifications buffered while the app was closed or offline.
    _lifecycle = AppLifecycleListener(onResume: () => ref.read(notificationSyncProvider).flush());
    // Daily Nudge: notice a permission revoked while the app was closed, and keep the reminder on local time.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(nudgeControllerProvider.notifier).resync();
      ref.read(notificationSyncProvider).start();
      _autoCheckUpdate();
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// Throttled automatic update check: Android only, silent on failure.
  Future<void> _autoCheckUpdate() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final service = ref.read(appUpdateServiceProvider);
      final offer = await service.autoCheck();
      if (offer == null || !mounted) return;
      await showAppUpdateSheet(context, service: service, manifest: offer.manifest, mandatory: offer.mandatory);
    } catch (_) {
      // Automatic checks never surface errors.
    }
  }

  void _toast(String message) => showBmkgToast(context, message: message, hideBalance: ref.read(hideBalanceProvider));

  Future<void> _catat({TxType? type}) async {
    // Preset the wallet of the latest transaction (last-used wallet).
    final recent = ref.read(dashboardProvider).value?.summary.recent;
    final saved = await openTransactionForm(context, lastAccountId: recent?.firstOrNull?.accountId, initialType: type);
    if (saved == true && mounted) {
      setState(() => _tab = 0);
      _toast('Transaksi tersimpan.');
    }
  }

  Future<void> _scan() async {
    // SCR-04. "Manual" there falls back to Quick-Add; an upload ends in Inbox Review.
    if (await openScanScreen(context) == ScanResult.manual && mounted) await _catat();
  }

  Future<void> _quickMenu() async {
    final choice = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Tutup menu cepat',
      barrierColor: context.bmkg.bgScrim,
      transitionDuration: const Duration(milliseconds: 140),
      transitionBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
      pageBuilder: (ctx, _, _) => _QuickMenu(onPick: (v) => Navigator.pop(ctx, v)),
    );
    if (!mounted) return;
    switch (choice) {
      case 'catat':
        await _catat();
      case 'scan':
        await _scan();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.bmkg.bgCanvas,
      body: IndexedStack(
        index: _tab,
        children: [
          DashboardScreen(
            onAddTransaction: _catat,
            onScan: _scan,
            onOpenPockets: () => setState(() => _tab = 2),
            onOpenGoals: () => setState(() {
              _tab = 2;
              _goalsRequest++;
            }),
            onOpenHistory: () => setState(() {
              _tab = 1;
              _historyRequest++;
            }),
          ),
          ReportsScreen(onAddTransaction: _catat, historyRequest: _historyRequest),
          PocketsScreen(goalsRequest: _goalsRequest),
          const SettingsScreen(),
        ],
      ),
      bottomNavigationBar: BmkgBottomNav(index: _tab, onSelect: (i) => setState(() => _tab = i), onAdd: _catat, onAddLongPress: _quickMenu),
    );
  }
}
