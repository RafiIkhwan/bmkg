import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'buttons.dart';
import 'icons.dart';
import 'theme.dart';
import 'tokens.dart';

/// Nada pesan 4-tier: ikon status memakai gaya `emphasis` (bold), warna teks `*-text`.
enum BmkgTone { success, error, warning, info }

({String icon, Color fg, Color bg, Color border, Color iconFg}) _tone(BmkgColors c, BmkgTone tone) => switch (tone) {
  BmkgTone.success => (icon: BmkgIcons.checkCircle, fg: c.incomeText, bg: c.incomeBg, border: c.incomeAlpha16, iconFg: c.incomeFg),
  BmkgTone.error => (icon: BmkgIcons.closeCircle, fg: c.expenseText, bg: c.expenseBg, border: c.expenseAlpha16, iconFg: c.expenseFg),
  BmkgTone.warning => (icon: BmkgIcons.dangerTriangle, fg: c.warningText, bg: c.warningBg, border: c.warningAlpha16, iconFg: c.warningFg),
  BmkgTone.info => (icon: BmkgIcons.infoCircle, fg: c.brandText, bg: c.brandSoft, border: c.brandAlpha16, iconFg: c.brandPrimary),
};

/// Tier 2: callout ramping di dalam konteks (dampak belanja, galat submit di atas tombol aksi, info iOS).
/// Tint lembut + border 1px beralfa 16% (bukan garis pekat), radius 16, tinggi 48–68.
class BmkgCallout extends StatelessWidget {
  const BmkgCallout({super.key, required this.tone, required this.message, this.title, this.actionLabel, this.onAction});

  final BmkgTone tone;
  final String? title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final t = _tone(c, tone);
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: t.bg,
          borderRadius: BorderRadius.circular(BmkgRadius.r16),
          border: Border.all(color: t.border),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: BmkgIcon(t.icon, role: BmkgIconRole.emphasis, size: 20, color: t.fg),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (title != null) Text(title!, style: BmkgText.bodyStrong(c.textPrimary)),
                  if (message.isNotEmpty) Text(message, style: BmkgText.caption(c.textSecondary).copyWith(height: 1.4, fontWeight: FontWeight.w400)),
                  if (actionLabel != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: BmkgButton(label: actionLabel!, onPressed: onAction, size: BmkgButtonSize.sm, expand: false),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum BmkgBannerKind { offline, permission, deficit, inbox }

/// Tier 3: Inset Rounded Alert Card (bukan pita full-bleed). Latar `*-bg`, border 1px `*-alpha-16`, lingkaran ikon 36
/// ber-tint `*-alpha-16` berisi ikon tajam `emphasis` (atau `wi-fi-off` linear) berwarna `*-text`, aksi kompak di dalam kartu.
/// Kontras ikon terhadap lingkaran >= 4.07:1 (Light) / 5.27:1 (Dark).
class BmkgStatusBanner extends StatelessWidget {
  const BmkgStatusBanner({
    super.key,
    required this.kind,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
    this.margin = const EdgeInsets.symmetric(horizontal: BmkgSpace.s16),
  });

  final BmkgBannerKind kind;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final (bg, tint, fg, icon, role, actionBg, actionFg, below) = switch (kind) {
      BmkgBannerKind.offline => (c.bgSubtle, c.neutralAlpha16, c.textSecondary, BmkgIcons.wifiOff, BmkgIconRole.chrome, c.brandCta, c.textOnCta, false),
      BmkgBannerKind.permission => (c.warningBg, c.warningAlpha16, c.warningText, BmkgIcons.dangerTriangle, BmkgIconRole.emphasis, c.warningText, c.textOnBrand, true),
      BmkgBannerKind.deficit => (c.expenseBg, c.expenseAlpha16, c.expenseText, BmkgIcons.dangerTriangle, BmkgIconRole.emphasis, c.expenseText, c.textOnBrand, true),
      BmkgBannerKind.inbox => (c.brandSoft, c.brandAlpha16, c.brandText, BmkgIcons.inbox, BmkgIconRole.emphasis, c.brandText, c.textOnBrand, false),
    };
    Widget? action() => actionLabel == null
        ? null
        : Semantics(
            button: true,
            label: actionLabel,
            excludeSemantics: true,
            onTap: onAction,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onAction,
              // Tombol terlihat 36dp, area sentuh 48dp.
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: BmkgSpace.tap),
                child: Center(
                  widthFactor: 1,
                  child: Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: actionBg, borderRadius: BorderRadius.circular(10)),
                    child: Text(actionLabel!, style: BmkgText.bodyStrong(actionFg)),
                  ),
                ),
              ),
            ),
          );
    final iconCircle = Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: tint, shape: BoxShape.circle),
      child: ExcludeSemantics(
        child: BmkgIcon(icon, role: role, size: 20, color: fg),
      ),
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: BmkgText.bodyStrong(c.textPrimary)),
        const SizedBox(height: 2),
        Text(message, style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400, height: 1.4)),
      ],
    );
    final act = action();
    return Padding(
      padding: margin,
      child: Semantics(
        liveRegion: true,
        container: true,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(BmkgRadius.r16),
            border: Border.all(color: tint),
          ),
          child: below || act == null
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        iconCircle,
                        const SizedBox(width: 12),
                        Expanded(child: text),
                      ],
                    ),
                    if (act != null) Padding(padding: const EdgeInsets.only(left: 48), child: act),
                    if (act == null) const SizedBox(height: 6),
                  ],
                )
              : Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      iconCircle,
                      const SizedBox(width: 12),
                      Expanded(child: text),
                      const SizedBox(width: 8),
                      act,
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

/// Satu toast pada satu waktu: yang baru menggantikan yang lama.
OverlayEntry? _activeToast;

/// Tier 1: toast mengambang di atas (`SafeArea.top + 8`, margin 16). Tidak pernah menabrak Bottom Nav, FAB, atau keyboard.
/// Saat Hide Balance aktif ([hideBalance]), teks yang dipakai adalah [safeMessage] (tanpa nominal); bila [safeMessage]
/// kosong dan [message] memuat nominal, dipakai teks netral. [overlay] dipakai pemanggil yang layarnya bisa tertutup sebelum toast tampil. Auto-tutup 3,2 dtk (4,5 dtk untuk error/warning) kecuali ada aksi.
void showBmkgToast(
  BuildContext context, {
  required String message,
  String? title,
  String? safeMessage,
  bool hideBalance = false,
  BmkgTone tone = BmkgTone.success,
  String? actionLabel,
  VoidCallback? onAction,
  OverlayState? overlay,
}) {
  overlay ??= Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  final hasAmount = RegExp(r'Rp\s?\d|•{3,}').hasMatch(message);
  final shown = hideBalance && hasAmount ? (safeMessage ?? 'Berhasil') : message;
  _activeToast?.remove();
  late final OverlayEntry entry;
  void close() {
    if (identical(_activeToast, entry)) _activeToast = null;
    entry.remove();
  }

  entry = OverlayEntry(
    builder: (_) => _ToastView(
      title: title,
      message: shown,
      tone: tone,
      actionLabel: actionLabel,
      onAction: onAction == null
          ? null
          : () {
              close();
              onAction();
            },
      duration: actionLabel != null ? const Duration(seconds: 6) : (tone == BmkgTone.error || tone == BmkgTone.warning ? const Duration(milliseconds: 4500) : const Duration(milliseconds: 3200)),
      onDone: close,
    ),
  );
  _activeToast = entry;
  overlay.insert(entry);
  switch (tone) {
    case BmkgTone.error:
      HapticFeedback.mediumImpact();
    case BmkgTone.success:
      HapticFeedback.lightImpact();
    default:
      break;
  }
}

class _ToastView extends StatefulWidget {
  const _ToastView({this.title, required this.message, required this.tone, required this.duration, required this.onDone, this.actionLabel, this.onAction});
  final String? title;
  final String message;
  final BmkgTone tone;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Duration duration;
  final VoidCallback onDone;

  @override
  State<_ToastView> createState() => _ToastViewState();
}

class _ToastViewState extends State<_ToastView> with SingleTickerProviderStateMixin {
  // Satu controller menggerakkan masuk, jeda, dan keluar; ikut mati bersama widget (tanpa Timer yang menggantung).
  late final AnimationController _ctl = AnimationController(vsync: this, duration: widget.duration + const Duration(milliseconds: 500))..forward();
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    _ctl.addStatusListener((s) {
      if (s == AnimationStatus.completed) _finish();
    });
  }

  void _finish() {
    if (_dismissed) return;
    _dismissed = true;
    widget.onDone();
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  // 0..1 masuk di 250 ms pertama, tetap, lalu keluar di 250 ms terakhir.
  double _offset(double v) {
    final total = _ctl.duration!.inMilliseconds;
    final ms = v * total;
    if (ms < 250) return 1 - Curves.easeOutCubic.transform(ms / 250);
    if (ms > total - 250) return Curves.easeInCubic.transform((ms - (total - 250)) / 250);
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final t = _tone(c, widget.tone);
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Positioned(
      top: MediaQuery.paddingOf(context).top + 8,
      left: 16,
      right: 16,
      child: AnimatedBuilder(
        animation: _ctl,
        builder: (_, child) => Transform.translate(offset: Offset(0, reduce ? 0 : -(_offset(_ctl.value) * 96)), child: child),
        child: GestureDetector(
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) < -150) _finish();
          },
          child: Material(
            color: Colors.transparent,
            child: Semantics(
              liveRegion: true,
              container: true,
              label: widget.message,
              child: Container(
                constraints: const BoxConstraints(minHeight: 60),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: c.bgSurfaceElevated,
                  borderRadius: BorderRadius.circular(BmkgRadius.r16),
                  border: bmkgDarkBorder(c),
                  boxShadow: bmkgRaisedShadow(c),
                ),
                child: Row(
                  children: [
                    ExcludeSemantics(
                      child: BmkgIcon(t.icon, role: BmkgIconRole.emphasis, size: 24, color: t.iconFg),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ExcludeSemantics(
                        child: widget.title == null
                            ? Text(widget.message, maxLines: 2, overflow: TextOverflow.ellipsis, style: BmkgText.bodyStrong(c.textPrimary))
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(widget.title!, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.bodyStrong(c.textPrimary)),
                                  Text(widget.message, maxLines: 2, overflow: TextOverflow.ellipsis, style: BmkgText.caption(c.textSecondary)),
                                ],
                              ),
                      ),
                    ),
                    // Aksi = teks 13/20 SemiBold brandText (Figma BmkgToast), hit area 48.
                    if (widget.actionLabel != null)
                      Semantics(
                        button: true,
                        label: widget.actionLabel,
                        excludeSemantics: true,
                        child: InkWell(
                          onTap: widget.onAction,
                          borderRadius: BorderRadius.circular(BmkgRadius.r8),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: BmkgSpace.tap, minHeight: BmkgSpace.tap),
                            child: Center(
                              widthFactor: 1,
                              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text(widget.actionLabel!, style: BmkgText.bodyStrong(c.brandText))),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Keadaan kosong atau galat pemuatan data: ikon `content` besar di squircle tint, judul, satu kalimat, dan satu CTA primer opsional.
/// Bila [error] true, wadah ikon memakai tint `expense/bg` + ikon `expense/fg` sesuai seluruh layar Error di Figma.
class BmkgEmptyState extends StatelessWidget {
  const BmkgEmptyState({super.key, required this.icon, required this.title, required this.message, this.actionLabel, this.onAction, this.compact = false, this.error = false});

  final String icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// Di dalam daftar (tanpa Center dan scroll sendiri).
  final bool compact;

  /// Nada galat pemuatan (tint merah lembut `expense/bg` + ikon `expense/fg`).
  final bool error;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 64,
          height: 64,
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: error ? c.expenseBg : c.brandSoft,
            shape: ContinuousRectangleBorder(borderRadius: BorderRadius.circular(26)),
          ),
          child: ExcludeSemantics(
            child: BmkgIcon(icon, role: BmkgIconRole.content, size: 32, color: error ? c.expenseFg : c.brandPrimary),
          ),
        ),
        const SizedBox(height: 12),
        Text(title, textAlign: TextAlign.center, style: BmkgText.headingSection(c.textPrimary)),
        const SizedBox(height: 12),
        Text(message, textAlign: TextAlign.center, style: BmkgText.body(c.textSecondary)),
        if (actionLabel != null) ...[const SizedBox(height: 20), BmkgButton(label: actionLabel!, onPressed: onAction, expand: false)],
      ],
    );
    final padded = Padding(padding: const EdgeInsets.symmetric(horizontal: BmkgSpace.s32, vertical: BmkgSpace.s24), child: body);
    return compact ? padded : Center(child: SingleChildScrollView(child: padded));
  }
}

/// Tampilan seragam saat layar gagal memuat record awal dari server (sesuai Figma `SCR-02/05/06/07/08/09 · Error`).
class BmkgLoadError extends StatelessWidget {
  const BmkgLoadError({super.key, required this.title, required this.message, required this.onRetry, this.actionLabel = 'Coba Lagi', this.compact = false, this.icon = BmkgIcons.wifiOff});

  final String title;
  final String message;
  final VoidCallback onRetry;
  final String actionLabel;
  final bool compact;
  final String icon;

  @override
  Widget build(BuildContext context) => BmkgEmptyState(icon: icon, title: title, message: message, actionLabel: actionLabel, onAction: onRetry, compact: compact, error: true);
}

/// Placeholder bentuk-asli untuk keadaan loading. Shimmer berjalan beberapa putaran lalu diam, dan mati total saat
/// `disableAnimations` aktif.
class BmkgSkeleton extends StatefulWidget {
  const BmkgSkeleton({super.key, required this.height, this.width, this.radius = BmkgRadius.r12});
  final double height;
  final double? width;
  final double radius;

  @override
  State<BmkgSkeleton> createState() => _BmkgSkeletonState();
}

class _BmkgSkeletonState extends State<BmkgSkeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _ctl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started && !MediaQuery.disableAnimationsOf(context)) {
      _started = true;
      _ctl.repeat(count: 4);
    } else if (MediaQuery.disableAnimationsOf(context)) {
      _ctl.stop();
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _ctl,
        builder: (_, _) {
          final x = -1 + 3 * _ctl.value;
          return Container(
            height: widget.height,
            width: widget.width,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.radius),
              gradient: LinearGradient(begin: Alignment(x - 1, 0), end: Alignment(x, 0), colors: [c.bgSkeleton, c.bgSkeletonHighlight, c.bgSkeleton], stops: const [0.2, 0.5, 0.8]),
            ),
          );
        },
      ),
    );
  }
}
