import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/privacy.dart';
import '../../core/theme_mode.dart';
import '../../design_system/cards.dart';
import '../../design_system/controls.dart';
import '../../design_system/domain_cards.dart';
import '../../design_system/feedback.dart';
import '../../design_system/icons.dart';
import '../../design_system/navigation.dart';
import '../../design_system/sheets.dart';
import '../../design_system/theme.dart';
import '../../design_system/theme_transition.dart';
import '../../design_system/tokens.dart';
import '../accounts/accounts_screen.dart';
import '../auth/auth_controller.dart';
import '../auth/change_password_screen.dart';
import '../auth/edit_profile_screen.dart';
import '../notifications/notification_bridge.dart';
import '../notifications/notification_settings_screen.dart';
import '../notifications/notification_sync.dart';
import '../recurring/recurring_screen.dart';
import 'admin_invites_screen.dart';
import 'daily_nudge.dart';

/// SCR-10 · Pengaturan: Keuangan, Otomatisasi (FR-006 Android / info iOS), Tampilan & Privasi (FR-010), Akun & Akses, Keluar.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late final AppLifecycleListener _lifecycle;
  final _themeRowKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // Coming back from the OS settings may have granted (or revoked) notification permission.
    _lifecycle = AppLifecycleListener(
      onResume: () {
        ref.read(nudgeControllerProvider.notifier).resync();
        ref.read(notificationSettingsProvider.notifier).refresh();
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _pickTime(NudgeState s) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: s.hour, minute: s.minute),
      initialEntryMode: TimePickerEntryMode.inputOnly,
      helpText: 'Jam pengingat',
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (picked != null && mounted) await ref.read(nudgeControllerProvider.notifier).setTime(picked.hour, picked.minute);
  }

  Future<void> _confirmLogout() async {
    final ok = await showBmkgConfirmSheet(
      context,
      title: 'Keluar dari BMKG?',
      message: 'Kamu harus masuk lagi untuk melihat dan mencatat transaksi. Data keuanganmu tetap aman di server.',
      confirmLabel: 'Keluar',
      destructive: true,
      icon: BmkgIcons.logout,
    );
    if (ok && mounted) await ref.read(authControllerProvider.notifier).logout();
  }

  Future<void> _pickTheme() async {
    final current = ref.read(themeModeProvider);
    ModalRoute<dynamic>? sheetRoute;
    final picked = await showBmkgBottomSheet<ThemeMode>(
      context,
      builder: (ctx) {
        sheetRoute = ModalRoute.of(ctx);
        return _ThemeSheet(selected: current);
      },
    );
    if (picked == null || picked == current || !mounted) return;
    // Tunggu sheet selesai menutup dulu, lalu jalankan Circular Reveal dari posisi baris Tema Aplikasi
    // agar transisi mulus tanpa melewati frame abu-abu kontras rendah.
    await sheetRoute?.completed;
    if (!mounted) return;
    final box = _themeRowKey.currentContext?.findRenderObject() as RenderBox?;
    final origin = box != null && box.hasSize ? box.localToGlobal(box.size.center(Offset.zero)) : null;
    await BmkgThemeTransition.run(context, () => ref.read(themeModeProvider.notifier).set(picked), origin: origin);
  }

  @override
  Widget build(BuildContext context) {
    void push(Widget screen) => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen));
    final c = context.bmkg;
    final user = ref.watch(authControllerProvider.select((s) => s.value?.user));
    final nudge = ref.watch(nudgeControllerProvider);
    final nudgeCtl = ref.read(nudgeControllerProvider.notifier);
    final detectionSupported = ref.watch(notificationBridgeProvider).isSupported;
    final themeMode = ref.watch(themeModeProvider);
    final hideBalance = ref.watch(hideBalanceProvider);
    // Gagal menjadwalkan pengingat = Toast (Figma SCR-10 Error), bukan callout permanen di atas layar.
    ref.listen(nudgeControllerProvider.select((s) => s.error), (_, message) {
      if (message != null) showBmkgToast(context, title: 'Gagal mengatur pengingat', message: message, tone: BmkgTone.error, actionLabel: 'Coba Lagi', onAction: () => nudgeCtl.setEnabled(true));
    });
    // Warna badge per baris mengikuti Figma: brand, warning (otomatisasi), netral, income (pengingat), transfer (undangan).
    Widget icon(String name, [_RowTone tone = _RowTone.brand]) {
      final (fg, bg) = switch (tone) {
        _RowTone.brand => (c.brandPrimary, c.brandSoft),
        _RowTone.warning => (c.warningFg, c.warningBg),
        _RowTone.neutral => (c.category('admin').fg, c.bgSubtle),
        _RowTone.income => (c.incomeFg, c.incomeBg),
        _RowTone.transfer => (c.transferFg, c.transferBg),
      };
      return BmkgIconBadge(icon: name, fg: fg, bg: bg);
    }

    const gap = SizedBox(height: BmkgSpace.s16);

    return Scaffold(
      backgroundColor: c.bgCanvas,
      appBar: const BmkgTopBar(title: 'Pengaturan', type: BmkgTopBarType.root),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(BmkgSpace.s16, BmkgSpace.s12, BmkgSpace.s16, BmkgSpace.s24),
        children: [
          if (user != null) ...[_Profile(name: user.name, email: user.email, isAdmin: user.isAdmin, onTap: () => push(const EditProfileScreen())), gap],
          BmkgGroupCard(
            title: 'Keuangan',
            dividers: false,
            rows: [
              BmkgListRow(leading: icon(BmkgIcons.wallet), title: 'Dompet & Rekening', onTap: () => push(const AccountsScreen())),
              BmkgListRow(leading: icon(BmkgIcons.repeat), title: 'Jadwal Rutin', onTap: () => push(const RecurringScreen())),
            ],
          ),
          gap,
          if (detectionSupported)
            BmkgGroupCard(
              title: 'Otomatisasi',
              dividers: false,
              rows: [
                BmkgListRow(
                  leading: icon(BmkgIcons.bellRing, _RowTone.warning),
                  title: 'Deteksi Notifikasi',
                  subtitle: detectionSummary(ref.watch(notificationSettingsProvider).status),
                  onTap: () => push(const NotificationSettingsScreen()),
                ),
              ],
            )
          else ...[
            const _GroupLabel('Otomatisasi'),
            const IosDetectionInfo(),
          ],
          gap,
          BmkgGroupCard(
            title: 'Tampilan & Privasi',
            dividers: false,
            rows: [
              BmkgListRow(key: _themeRowKey, leading: icon(BmkgIcons.moon, _RowTone.neutral), title: 'Tema Aplikasi', value: themeModeLabel(themeMode), onTap: _pickTheme),
              BmkgListRow(
                leading: icon(BmkgIcons.eyeClosed),
                title: 'Sembunyikan Saldo',
                subtitle: 'Samarkan semua nominal',
                chevron: false,
                onTap: ref.read(hideBalanceProvider.notifier).toggle,
                trailing: BmkgSwitch(value: hideBalance, onChanged: (_) => ref.read(hideBalanceProvider.notifier).toggle(), semanticLabel: 'Sembunyikan Saldo'),
              ),
              BmkgListRow(
                leading: icon(BmkgIcons.bell, _RowTone.income),
                title: 'Pengingat Harian',
                subtitle: 'Ingatkan mencatat setiap malam',
                chevron: false,
                onTap: () => nudgeCtl.setEnabled(!nudge.enabled),
                trailing: BmkgSwitch(value: nudge.enabled, onChanged: nudgeCtl.setEnabled, semanticLabel: 'Pengingat Harian'),
              ),
              if (nudge.enabled) BmkgListRow(leading: icon(BmkgIcons.clock, _RowTone.neutral), title: 'Jam Pengingat', value: nudge.label, onTap: () => _pickTime(nudge)),
            ],
          ),
          if (nudge.permissionDenied) ...[
            gap,
            // Deviasi dari Figma (callout tanpa tombol): tombol "Izinkan" dipertahankan karena prompt OS tidak bisa ditampilkan lagi.
            BmkgCallout(
              tone: BmkgTone.warning,
              title: 'Izin notifikasi belum diberikan',
              message: 'Pengingat Harian dimatikan lagi. Izinkan notifikasi BMKG di Pengaturan HP untuk menyalakannya.',
              actionLabel: 'Izinkan',
              onAction: nudgeCtl.openSettings,
            ),
          ],
          gap,
          BmkgGroupCard(
            title: 'Akun & Akses',
            dividers: false,
            rows: [
              if (user?.isAdmin ?? false) BmkgListRow(leading: icon(BmkgIcons.userPlus, _RowTone.transfer), title: 'Kelola Undangan', onTap: () => push(const AdminInvitesScreen())),
              BmkgListRow(leading: icon(BmkgIcons.user), title: 'Edit Profil', onTap: () => push(const EditProfileScreen())),
              BmkgListRow(leading: icon(BmkgIcons.key, _RowTone.neutral), title: 'Ganti Kata Sandi', onTap: () => push(const ChangePasswordScreen())),
            ],
          ),
          gap,
          BmkgCard(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: BmkgListRow(
              leading: BmkgIconBadge(icon: BmkgIcons.logout, fg: c.expenseText, bg: c.expenseBg),
              title: 'Keluar',
              destructive: true,
              chevron: false,
              onTap: _confirmLogout,
            ),
          ),
          gap,
          Text('BMKG v$_appVersion', style: BmkgText.caption(c.textMuted)),
        ],
      ),
    );
  }
}

const _appVersion = '1.0.0';

enum _RowTone { brand, warning, neutral, income, transfer }

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Semantics(
      header: true,
      child: Text(label, style: BmkgText.caption(context.bmkg.textSecondary)),
    ),
  );
}

class _Profile extends StatelessWidget {
  const _Profile({required this.name, required this.email, required this.isAdmin, this.onTap});
  final String name;
  final String email;
  final bool isAdmin;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return BmkgCard(
      onTap: onTap,
      semanticLabel: onTap == null ? null : 'Edit profil $name',
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [c.brandHeroStart, c.brandHeroEnd]),
              border: bmkgDarkBorder(c),
            ),
            child: ExcludeSemantics(child: Text(name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase(), style: BmkgText.headingSection(c.textOnHero))),
          ),
          const SizedBox(width: BmkgSpace.s12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.bodyStrong(c.textPrimary)),
                Text(
                  email,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400),
                ),
              ],
            ),
          ),
          if (isAdmin) ...[const SizedBox(width: BmkgSpace.s12), const BmkgBadge('Admin', tone: BmkgBadgeTone.brand)],
        ],
      ),
    );
  }
}

/// Isi sheet "Tema Aplikasi": tiga kartu radio 64 tinggi; state lokal langsung menandai pilihan sebelum sheet menutup mulus.
class _ThemeSheet extends StatefulWidget {
  const _ThemeSheet({required this.selected});
  final ThemeMode selected;

  @override
  State<_ThemeSheet> createState() => _ThemeSheetState();
}

class _ThemeSheetState extends State<_ThemeSheet> {
  static const _options = [
    (mode: ThemeMode.light, icon: BmkgIcons.sun, subtitle: 'Kanvas lembut, kartu putih'),
    (mode: ThemeMode.dark, icon: BmkgIcons.moon, subtitle: 'Nyaman di malam hari'),
    (mode: ThemeMode.system, icon: BmkgIcons.smartphone, subtitle: 'Ikuti pengaturan HP'),
  ];

  late ThemeMode _picked = widget.selected;

  void _choose(ThemeMode mode) {
    setState(() => _picked = mode);
    Navigator.pop(context, mode);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(BmkgSpace.s16, BmkgSpace.s12, BmkgSpace.s16, BmkgSpace.s24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(header: true, child: Text('Tema Aplikasi', style: BmkgText.headingSection(c.textPrimary))),
            for (final o in _options) ...[
              const SizedBox(height: BmkgSpace.s12),
              _ThemeOption(mode: o.mode, icon: o.icon, subtitle: o.subtitle, selected: o.mode == _picked, onSelect: () => _choose(o.mode)),
            ],
          ],
        ),
      ),
    );
  }
}

class _ThemeOption extends StatelessWidget {
  const _ThemeOption({required this.mode, required this.icon, required this.subtitle, required this.selected, required this.onSelect});
  final ThemeMode mode;
  final String icon;
  final String subtitle;
  final bool selected;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final label = themeModeLabel(mode);
    return Semantics(
      button: true,
      checked: selected,
      inMutuallyExclusiveGroup: true,
      label: '$label, $subtitle',
      excludeSemantics: true,
      onTap: onSelect,
      child: InkWell(
        borderRadius: BorderRadius.circular(BmkgRadius.r12),
        onTap: onSelect,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          height: 64,
          padding: const EdgeInsets.symmetric(horizontal: BmkgSpace.s12),
          decoration: BoxDecoration(
            color: selected ? c.brandSoft : null,
            borderRadius: BorderRadius.circular(BmkgRadius.r12),
            border: Border.all(color: selected ? c.brandPrimary : c.borderSubtle, width: selected ? 2 : 1),
          ),
          child: Row(
            children: [
              BmkgIcon(icon, role: BmkgIconRole.content, size: 24, color: selected ? c.brandPrimary : c.textSecondary),
              const SizedBox(width: BmkgSpace.s12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: BmkgText.bodyStrong(c.textPrimary)),
                    Text(subtitle, style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400)),
                  ],
                ),
              ),
              if (selected)
                BmkgIcon(BmkgIcons.checkCircle, role: BmkgIconRole.emphasis, size: 24, color: c.brandPrimary)
              else
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: c.borderControl, width: 2),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
