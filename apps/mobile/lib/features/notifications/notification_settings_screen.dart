import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../design_system/buttons.dart';
import '../../design_system/cards.dart';
import '../../design_system/controls.dart';
import '../../design_system/domain_cards.dart';
import '../../design_system/feedback.dart';
import '../../design_system/icons.dart';
import '../../design_system/navigation.dart';
import '../../design_system/theme.dart';
import '../../design_system/tokens.dart';
import 'monitored_apps.dart';
import 'notification_bridge.dart';
import 'notification_sync.dart';

const _privacyNote =
    'Hanya notifikasi dari aplikasi yang kamu pilih yang dibaca. Kode OTP, PIN, dan promo dibuang langsung di HP-mu dan tidak pernah dikirim ke server. Setiap transaksi masuk Inbox Review dulu, tidak langsung memotong saldo.';

/// iOS cannot read other apps' notifications; SCR-10 says so kindly (Tier 2 callout, no action) and names the alternatives.
class IosDetectionInfo extends StatelessWidget {
  const IosDetectionInfo({super.key});

  @override
  Widget build(BuildContext context) => const BmkgCallout(
    tone: BmkgTone.info,
    title: 'iOS membatasi baca notifikasi',
    message: 'Pakai Catat, Scan Nota, atau Jadwal Rutin untuk mencatat otomatis.',
  );
}

/// One-line status for the Pengaturan row.
String detectionSummary(ListenerStatus? s) {
  if (s == null) return 'Memuat status…';
  if (!s.permissionGranted) return s.enabled ? 'Izin Nonaktif · ketuk untuk aktifkan ulang' : 'Nonaktif · butuh izin Akses Notifikasi';
  if (!s.enabled) return 'Nonaktif';
  if (s.stopped) return 'Terhenti · perlu dicek';
  return s.appIds.isEmpty ? 'Aktif · belum ada aplikasi dipilih' : 'Aktif · ${s.appIds.length} aplikasi dipantau';
}

/// SCR-10 · Otomatisasi Notifikasi (Android): permission, switch, the 7 apps, buffer and warnings.
class NotificationSettingsScreen extends ConsumerStatefulWidget {
  const NotificationSettingsScreen({super.key});

  @override
  ConsumerState<NotificationSettingsScreen> createState() => _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState extends ConsumerState<NotificationSettingsScreen> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Back from the OS settings: access may have been granted or revoked.
    _lifecycle = AppLifecycleListener(onResume: () => ref.read(notificationSettingsProvider.notifier).refresh());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final settings = ref.watch(notificationSettingsProvider);
    final ctl = ref.read(notificationSettingsProvider.notifier);
    final s = settings.status;
    const gap = SizedBox(height: BmkgSpace.s12);
    // Bank = brand, e-wallet = transfer (biru), seperti Figma 110:18156.
    Widget badge(String icon, {bool wallet = false}) =>
        BmkgIconBadge(icon: icon, fg: wallet ? c.transferFg : c.brandPrimary, bg: wallet ? c.transferBg : c.brandSoft);
    final header = <Widget>[
      if (settings.saving) ...[const LinearProgressIndicator(semanticsLabel: 'Menyimpan preferensi'), gap],
      if (settings.error case final message?) ...[BmkgCallout(tone: BmkgTone.error, title: 'Ada yang gagal', message: message, actionLabel: 'Coba Lagi', onAction: ctl.refresh), gap],
    ];
    const padding = EdgeInsets.fromLTRB(BmkgSpace.s16, BmkgSpace.s12, BmkgSpace.s16, BmkgSpace.s24);

    // Tanpa Izin (Figma 110:18267): hanya empty-state izin, tanpa kartu toggle dan daftar aplikasi.
    if (s != null && s.supported && !s.permissionGranted) {
      final revoked = s.enabled;
      return Scaffold(
        backgroundColor: c.bgCanvas,
        appBar: const BmkgTopBar(title: 'Deteksi Notifikasi'),
        body: Column(
          children: [
            if (header.isNotEmpty) Padding(padding: padding.copyWith(bottom: 0), child: Column(children: header)),
            Expanded(
              child: BmkgEmptyState(
                icon: BmkgIcons.shield,
                title: revoked ? 'Izin Nonaktif' : 'Izinkan akses notifikasi',
                message: revoked
                    ? 'Izin Akses Notifikasi untuk BMKG dicabut, jadi deteksi berhenti. Aktifkan lagi di Pengaturan HP.'
                    : 'BMKG hanya membaca notifikasi dari aplikasi bank & e-wallet yang kamu pilih. Pesan OTP dibuang di HP dan tidak pernah dikirim.',
                actionLabel: revoked ? 'Aktifkan Ulang' : 'Buka Akses Notifikasi',
                onAction: () => ctl.setEnabled(true),
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: c.bgCanvas,
      appBar: const BmkgTopBar(title: 'Deteksi Notifikasi'),
      body: ListView(
        padding: padding,
        children: [
          ...header,
          if (s == null)
            Semantics(
              label: 'Memuat',
              container: true,
              child: const Column(
                children: [
                  BmkgSkeleton(height: 80, radius: BmkgRadius.r16),
                  gap,
                  BmkgSkeleton(height: 320, radius: BmkgRadius.r16),
                ],
              ),
            )
          else if (!s.supported)
            const IosDetectionInfo()
          else ...[
            _StatusCard(
              status: s,
              busy: settings.saving,
              onToggle: () => ctl.setEnabled(!(s.enabled && s.permissionGranted)),
            ),
            // Satu masalah, satu kartu solusi tepat di bawah kartu toggle.
            if (s.permissionGranted && s.stopped) ...[
              gap,
              BmkgStatusBanner(
                kind: BmkgBannerKind.permission,
                title: 'Deteksi terhenti di latar belakang',
                message: 'Android membatasi BMKG saat layar mati. Pilih “Tidak dibatasi” di pengaturan baterai agar notifikasi tetap masuk.',
                actionLabel: 'Atur Pengaturan Baterai',
                onAction: ctl.openBatterySettings,
                margin: EdgeInsets.zero,
              ),
            ] else if (s.permissionGranted && s.enabled && s.batteryOptimized) ...[
              gap,
              BmkgCallout(
                tone: BmkgTone.info,
                title: 'Agar tetap jalan di latar belakang',
                message: 'Optimasi baterai bisa menghentikan deteksi saat HP lama tidak dipakai. Pilih "Tidak dibatasi" untuk BMKG.',
                actionLabel: 'Atur Optimasi Baterai',
                onAction: ctl.openBatterySettings,
              ),
            ],
            if (s.buffered > 0) ...[
              gap,
              BmkgCard(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: BmkgListRow(
                  leading: badge(BmkgIcons.send),
                  title: '${s.buffered} notifikasi menunggu dikirim',
                  subtitle: 'Tersimpan di HP (maks 50) dan dikirim otomatis saat online',
                  chevron: false,
                  trailing: BmkgButton(label: 'Kirim Sekarang', onPressed: ctl.sendNow, variant: BmkgButtonVariant.ghost, size: BmkgButtonSize.sm, expand: false),
                ),
              ),
            ],
            const SizedBox(height: BmkgSpace.s16),
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text('Aplikasi yang dipantau', style: BmkgText.caption(c.textSecondary)),
                  ),
                ),
                // Deviasi dari Figma (dipertahankan): penghitung pilihan.
                Text('${s.appIds.length} dari ${monitoredApps.length}', style: BmkgText.caption(c.textSecondary, true)),
              ],
            ),
            gap,
            // Deviasi dari Figma (dipertahankan): petunjuk saat belum ada aplikasi dipilih.
            if (s.appIds.isEmpty) ...[
              const BmkgCallout(
                tone: BmkgTone.info,
                title: 'Belum ada aplikasi dipilih',
                message: 'Pilih bank atau e-wallet yang kamu pakai. BMKG hanya membaca notifikasi dari aplikasi yang dicentang.',
              ),
              gap,
            ],
            BmkgGroupCard(
              dividers: false,
              rows: [
                for (final app in monitoredApps)
                  BmkgListRow(
                    leading: badge(app.kind == 'Bank' ? BmkgIcons.bank : BmkgIcons.smartphone, wallet: app.kind != 'Bank'),
                    title: app.label,
                    chevron: false,
                    onTap: settings.saving ? null : () => ctl.toggleApp(app.id, !s.appIds.contains(app.id)),
                    trailing: BmkgSwitch(value: s.appIds.contains(app.id), onChanged: settings.saving ? null : (v) => ctl.toggleApp(app.id, v), semanticLabel: app.label),
                  ),
              ],
            ),
            gap,
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                BmkgIcon(BmkgIcons.shield, size: 16, color: c.textSecondary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _privacyNote,
                    style: BmkgText.caption(c.textSecondary).copyWith(height: 18 / 12, fontWeight: FontWeight.w400),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Kartu status (Figma 110:18156): judul, baris status berwarna, dan switch Deteksi Notifikasi.
class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.status, required this.busy, required this.onToggle});

  final ListenerStatus status;
  final bool busy;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final on = status.enabled && status.permissionGranted;
    final stopped = status.permissionGranted && status.stopped;
    final summary = detectionSummary(status);
    return Semantics(
      container: true,
      child: BmkgCard(
        key: const Key('detection-status'),
        padding: const EdgeInsets.all(BmkgSpace.s16),
        child: Row(
          children: [
            BmkgIconBadge(icon: BmkgIcons.bellRing, fg: c.brandPrimary, bg: c.brandSoft),
            const SizedBox(width: BmkgSpace.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Deteksi Notifikasi', style: BmkgText.body(c.textPrimary).copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  if (stopped)
                    Row(
                      children: [
                        Container(width: 6, height: 6, decoration: BoxDecoration(color: c.warningFg, shape: BoxShape.circle)),
                        const SizedBox(width: 6),
                        Flexible(child: Text('Status: Terhenti', style: BmkgText.caption(c.warningText))),
                      ],
                    )
                  else
                    Text(summary, style: BmkgText.caption(on ? c.incomeText : c.textSecondary)),
                ],
              ),
            ),
            const SizedBox(width: BmkgSpace.s12),
            BmkgSwitch(value: on, onChanged: busy ? null : (_) => onToggle(), semanticLabel: 'Deteksi Notifikasi'),
          ],
        ),
      ),
    );
  }
}
