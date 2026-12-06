import 'package:material_ui/material_ui.dart';

import 'buttons.dart';
import 'cards.dart';
import 'charts.dart';
import 'controls.dart';
import 'icons.dart';
import 'theme.dart';
import 'tokens.dart';

/// Baris daftar seragam (Pengaturan, Dompet, daftar jadwal): ikon bertint, judul, subjudul, nilai/trailing, chevron.
class BmkgListRow extends StatelessWidget {
  const BmkgListRow({super.key, required this.title, this.subtitle, this.subtitleColor, this.leading, this.trailing, this.value, this.onTap, this.chevron = true, this.destructive = false});

  final String title;
  final String? subtitle;

  /// Warna subjudul bila bukan `text/secondary` (mis. status "Aktif" memakai `income/text`).
  final Color? subtitleColor;
  final Widget? leading;
  final Widget? trailing;

  /// Nilai singkat di kanan (mis. "Terang"), sebelum chevron.
  final String? value;
  final VoidCallback? onTap;
  final bool chevron;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 64),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 12)],
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: BmkgText.bodyStrong(destructive ? c.expenseText : c.textPrimary)),
                  if (subtitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(subtitle!, style: BmkgText.caption(subtitleColor ?? c.textSecondary).copyWith(fontWeight: FontWeight.w400)),
                    ),
                ],
              ),
            ),
            if (value != null)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(value!, style: BmkgText.body(c.textSecondary)),
              ),
            ?trailing,
            if (chevron && onTap != null)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: BmkgIcon(BmkgIcons.altArrowRight, size: 20, color: c.textMuted),
              ),
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    return Semantics(
      button: true,
      child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(BmkgRadius.r12), child: row),
    );
  }
}

/// Kartu berisi beberapa [BmkgListRow]; judul grup opsional di atas kartu (caption 11/16, rata dengan tepi kartu).
/// [dividers] false = tanpa garis antar-baris (Pengaturan dan Deteksi Notifikasi di Figma).
class BmkgGroupCard extends StatelessWidget {
  const BmkgGroupCard({super.key, required this.rows, this.title, this.dividers = true});
  final List<Widget> rows;
  final String? title;
  final bool dividers;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Semantics(header: true, child: Text(title!, style: BmkgText.caption(c.textSecondary))),
          ),
        BmkgCard(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            children: [
              for (var i = 0; i < rows.length; i++) ...[if (i > 0 && dividers) Divider(height: 1, thickness: 1, color: c.borderSubtle), rows[i]],
            ],
          ),
        ),
      ],
    );
  }
}

/// Aksi cepat Beranda (72x80): lingkaran 56 ber-bayangan (tanpa border) dengan ikon `content` (duotone) 28 + label.
class BmkgQuickAction extends StatelessWidget {
  const BmkgQuickAction({super.key, required this.icon, required this.label, required this.onTap});
  final String icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 80),
          child: SizedBox(
            width: 72,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c.bgSurface,
                    shape: BoxShape.circle,
                    // Dark: tanpa bayangan terlihat, jadi hairline menjaga tepi lingkaran.
                    border: bmkgDarkBorder(c),
                    boxShadow: bmkgCardShadow(c),
                  ),
                  child: BmkgIcon(icon, role: BmkgIconRole.content, size: 28, color: c.brandPrimary),
                ),
                const SizedBox(height: 8),
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.caption(c.textPrimary)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum BmkgTxKind { expense, income, transfer }

/// Satu transaksi: badge kategori, judul 1 baris + ellipsis (tinggi baris seragam), subjudul, nominal berwarna.
/// [amountText] sudah diformat dan disamarkan oleh pemanggil (Hide Balance).
class BmkgTransactionTile extends StatelessWidget {
  const BmkgTransactionTile({super.key, required this.categoryIcon, required this.title, required this.subtitle, required this.amountText, required this.kind, this.onTap, this.trailingCaption});

  final String? categoryIcon;
  final String title;
  final String subtitle;
  final String amountText;
  final BmkgTxKind kind;
  final VoidCallback? onTap;

  /// Keterangan kecil rata kanan di bawah nominal (mis. jam "12.30"), seperti kartu Transaksi Terakhir di Beranda.
  final String? trailingCaption;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final color = switch (kind) {
      BmkgTxKind.expense => c.expenseText,
      BmkgTxKind.income => c.incomeText,
      BmkgTxKind.transfer => c.transferText,
    };
    final leading = kind == BmkgTxKind.transfer ? BmkgIconBadge(icon: BmkgIcons.transfer, fg: c.transferFg, bg: c.transferBg) : BmkgIconBadge.category(context, categoryIcon);
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 64),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.bodyStrong(c.textPrimary)),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (trailingCaption == null)
              Text(amountText, style: BmkgText.bodyStrong(color, true))
            else
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(amountText, style: BmkgText.bodyStrong(color, true)),
                  Text(trailingCaption!, style: BmkgText.caption(c.textSecondary, true).copyWith(fontWeight: FontWeight.w400)),
                ],
              ),
          ],
        ),
      ),
    );
    return onTap == null
        ? row
        : Semantics(
            button: true,
            child: InkWell(onTap: onTap, child: row),
          );
  }
}

/// Kartu Goal/Kantong. `compact` = ring di kanan (daftar & Beranda); selain itu = bar ber-thumb + insight (Goal prioritas).
class BmkgGoalCard extends StatelessWidget {
  const BmkgGoalCard({
    super.key,
    required this.name,
    required this.progress,
    required this.amountText,
    this.targetText,
    this.estimateText,
    this.insightText,
    this.insightTone = BmkgInsightTone.onTrack,
    this.isPriority = false,
    this.compact = false,
    this.onTap,
  });

  final String name;
  final double progress;
  final String amountText;
  final String? targetText;
  final String? estimateText;
  final String? insightText;
  final BmkgInsightTone insightTone;
  final bool isPriority;
  final bool compact;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final pct = (progress.clamp(0.0, 1.0) * 100).round();
    if (compact) {
      return BmkgCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), // Figma Compact: 80 tinggi
        onTap: onTap,
        semanticLabel: '$name, $amountText${targetText != null ? ' dari $targetText' : ''}, $pct persen',
        child: Row(
          children: [
            BmkgIconBadge(icon: BmkgIcons.moneyBag, fg: c.brandPrimary, bg: c.brandSoft),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.bodyStrong(c.textPrimary)),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(targetText == null ? amountText : '$amountText / $targetText', style: BmkgText.caption(c.textSecondary, true)),
                  ),
                  if (estimateText != null) Text(estimateText!, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.caption(c.brandText)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            BmkgProgressRing(progress: progress),
          ],
        ),
      );
    }
    // Figma Hero: padding 20, radius 20, jarak antar blok 12.
    return BmkgCard(
      padding: const EdgeInsets.all(20),
      radius: BmkgRadius.r20,
      onTap: onTap,
      semanticLabel: '$name, $pct persen',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isPriority)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: BmkgBadge('Prioritas', tone: BmkgBadgeTone.brand, icon: BmkgIcons.star),
              ),
            ),
          Text(name, style: BmkgText.headingSection(c.textPrimary)),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(amountText, style: BmkgText.amountDisplay(c.textPrimary)),
                ),
              ),
              if (targetText != null)
                Padding(
                  padding: const EdgeInsets.only(left: 8, bottom: 3),
                  child: Text('dari $targetText', style: BmkgText.caption(c.textSecondary, true)),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: BmkgGoalProgressBar(progress: progress)),
              const SizedBox(width: 10),
              // Figma: pill 44x24 (radius penuh), hijau saat 100%.
              Container(
                constraints: const BoxConstraints(minWidth: 44, minHeight: 24),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: pct >= 100 ? c.incomeBg : c.brandSoft, borderRadius: BorderRadius.circular(BmkgRadius.full)),
                child: Text('$pct%', maxLines: 1, style: BmkgText.caption(pct >= 100 ? c.incomeText : c.brandText, true)),
              ),
            ],
          ),
          if (insightText != null) ...[const SizedBox(height: 12), BmkgInsightStrip(text: insightText!, tone: insightTone)],
        ],
      ),
    );
  }
}

/// Kartu kandidat Inbox: tag sumber, waktu, badge Duplikat?, isi, dan hierarki aksi ramah layar 360dp:
/// lengkap = `Tolak` (ikon 48) + `Edit` (sekunder) + `Setujui` (primer); belum lengkap = `Tolak` + satu tombol `Lengkapi & Setujui`.
class BmkgInboxCard extends StatelessWidget {
  const BmkgInboxCard({
    super.key,
    required this.sourceLabel,
    required this.timeText,
    required this.title,
    required this.amountText,
    required this.complete,
    required this.onReject,
    required this.onApprove,
    this.onEdit,
    this.duplicate = false,
    this.subtitle,
    this.detail,
    this.warning,
    this.thumbnail,
    this.busy = false,
  });

  final String sourceLabel;
  final String timeText;
  final String title;
  final String amountText;

  /// Satu baris di bawah judul (mis. "Makan & Minum · BCA").
  final String? subtitle;
  final String? detail;

  /// Petunjuk bernada peringatan untuk kartu belum lengkap (mis. "Lengkapi akun sebelum disetujui").
  final String? warning;
  final bool complete;
  final bool duplicate;
  final Widget? thumbnail;
  final bool busy;
  final VoidCallback onReject;
  final VoidCallback onApprove;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return BmkgCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Membungkus (bukan meluap) pada layar sempit atau teks besar.
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    BmkgBadge(sourceLabel, tone: BmkgBadgeTone.neutral),
                    Text(timeText, style: BmkgText.caption(c.textSecondary, true)),
                  ],
                ),
              ),
              if (duplicate) ...[const SizedBox(width: 8), const BmkgBadge('Duplikat?', tone: BmkgBadgeTone.warning, icon: BmkgIcons.dangerTriangle)],
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (thumbnail != null) ...[thumbnail!, const SizedBox(width: 12)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.bodyStrong(c.textPrimary)),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(amountText, style: BmkgText.bodyStrong(c.textPrimary, true)),
            ],
          ),
          if (warning != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BmkgIcon(BmkgIcons.dangerTriangle, role: BmkgIconRole.emphasis, size: 16, color: c.warningText),
                  const SizedBox(width: 6),
                  Expanded(child: Text(warning!, style: BmkgText.caption(c.warningText))),
                ],
              ),
            ),
          if (detail != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                detail!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400),
              ),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              BmkgIconButton(icon: BmkgIcons.close, semanticLabel: 'Tolak', style: BmkgIconButtonStyle.destructive, onPressed: busy ? null : onReject),
              const SizedBox(width: 8),
              if (complete && onEdit != null) ...[
                Expanded(
                  child: BmkgButton(label: 'Edit', onPressed: busy ? null : onEdit, variant: BmkgButtonVariant.secondary),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: BmkgButton(label: 'Setujui', onPressed: busy ? null : onApprove, loading: busy),
                ),
              ] else
                Expanded(
                  child: BmkgButton(label: complete ? 'Setujui' : 'Lengkapi & Setujui', onPressed: busy ? null : onApprove, loading: busy),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Kartu dompet: ikon jenis (duotone), nama, saldo, chevron.
class BmkgAccountCard extends StatelessWidget {
  const BmkgAccountCard({super.key, required this.name, required this.type, required this.balanceText, this.onTap, this.archived = false});
  final String name;

  /// `bank`, `ewallet`, atau `cash` (nilai `accounts.type`).
  final String type;
  final String balanceText;
  final VoidCallback? onTap;
  final bool archived;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return BmkgListRow(
      title: name,
      // Figma: subjudul = jenis rekening ("Rekening Bank", "E-Wallet", "Tunai").
      subtitle: archived
          ? 'Diarsipkan'
          : switch (type) {
              'bank' => 'Rekening Bank',
              'ewallet' => 'E-Wallet',
              'cash' => 'Tunai',
              _ => null,
            },
      leading: BmkgIconBadge(icon: BmkgIcons.accountType(type), fg: c.brandPrimary, bg: c.brandSoft),
      trailing: Text(balanceText, style: BmkgText.bodyStrong(archived ? c.textMuted : c.textPrimary, true)),
      onTap: onTap,
    );
  }
}
