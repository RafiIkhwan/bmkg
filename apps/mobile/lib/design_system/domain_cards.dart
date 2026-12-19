import 'package:material_ui/material_ui.dart';

import 'buttons.dart';
import 'cards.dart';
import 'charts.dart';
import 'controls.dart';
import 'icons.dart';
import 'theme.dart';
import 'tokens.dart';

/// Uniform list row (Settings, Wallets, schedule lists): tinted icon, title, subtitle, value/trailing, chevron.
class BmkgListRow extends StatelessWidget {
  const BmkgListRow({
    super.key,
    required this.title,
    this.subtitle,
    this.subtitleColor,
    this.leading,
    this.trailing,
    this.value,
    this.onTap,
    this.chevron = true,
    this.forceChevron = false,
    this.destructive = false,
  });

  final String title;
  final String? subtitle;

  /// Subtitle color when not `text/secondary` (e.g. "Aktif" status uses `income/text`).
  final Color? subtitleColor;
  final Widget? leading;
  final Widget? trailing;

  /// Short value on the right (e.g. "Terang"), before the chevron.
  final String? value;
  final VoidCallback? onTap;
  final bool chevron;
  final bool forceChevron;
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
            if (forceChevron || (chevron && onTap != null))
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
      child: Material(
        type: MaterialType.transparency,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(BmkgRadius.r12),
        child: InkWell(onTap: onTap, overlayColor: const WidgetStatePropertyAll(Colors.transparent), splashFactory: NoSplash.splashFactory, child: row),
      ),
    );
  }
}

/// Card holding multiple [BmkgListRow] items; optional group header above (caption 11/16, aligned to card edge).
/// [dividers] false = no dividers between rows (Settings and Notification Detection in Figma).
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

/// Home quick action in the three-column shortcut row.
class BmkgQuickAction extends StatefulWidget {
  const BmkgQuickAction({super.key, required this.icon, required this.label, required this.onTap});
  final String icon;
  final String label;
  final VoidCallback onTap;

  @override
  State<BmkgQuickAction> createState() => _BmkgQuickActionState();
}

class _BmkgQuickActionState extends State<BmkgQuickAction> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? 0.97 : 1.0,
          duration: disableAnim ? Duration.zero : const Duration(milliseconds: 110),
          curve: Curves.easeOutCubic,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 88, minHeight: 80),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              decoration: BoxDecoration(color: Colors.transparent, borderRadius: BorderRadius.circular(BmkgRadius.r16)),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(14)),
                    child: BmkgIcon(widget.icon, role: BmkgIconRole.chrome, size: 22, color: c.brandPrimary),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BmkgText.caption(c.textPrimary).copyWith(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum BmkgTxKind { expense, income, transfer }

/// Single transaction: category badge, 1-line title + ellipsis (uniform row height), subtitle, colored amount.
/// [amountText] is pre-formatted and masked by the caller (Hide Balance).
class BmkgTransactionTile extends StatelessWidget {
  const BmkgTransactionTile({
    super.key,
    required this.categoryIcon,
    required this.title,
    required this.subtitle,
    required this.amountText,
    required this.kind,
    this.onTap,
    this.trailingCaption,
  });

  final String? categoryIcon;
  final String title;
  final String subtitle;
  final String amountText;
  final BmkgTxKind kind;
  final VoidCallback? onTap;

  /// Small right-aligned note below the amount (e.g. time "12.30"), as in Home recent transactions.
  final String? trailingCaption;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final color = switch (kind) {
      BmkgTxKind.expense => c.expenseText,
      BmkgTxKind.income => c.incomeText,
      BmkgTxKind.transfer => c.transferText,
    };
    final leading = kind == BmkgTxKind.transfer
        ? BmkgIconBadge(icon: BmkgIcons.transfer, fg: c.transferFg, bg: c.transferBg)
        : BmkgIconBadge.category(context, categoryIcon);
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
            child: Material(
              type: MaterialType.transparency,
              clipBehavior: Clip.antiAlias,
              borderRadius: BorderRadius.circular(BmkgRadius.r12),
              child: InkWell(onTap: onTap, overlayColor: const WidgetStatePropertyAll(Colors.transparent), splashFactory: NoSplash.splashFactory, child: row),
            ),
          );
  }
}

/// Goal card with a full-width title, saved amount, and a single progress bar.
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
    this.accountBadgeText,
    this.statusBadgeText,
    this.statusBadgeTone = BmkgBadgeTone.neutral,
    this.statusBadgeIcon,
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

  /// Neutral source-wallet badge in the header (spec C 35.3); null renders nothing.
  final String? accountBadgeText;

  /// Status badge in the header (Tercapai/Selesai/Dicairkan/Diarsipkan, spec C 35.3).
  final String? statusBadgeText;
  final BmkgBadgeTone statusBadgeTone;
  final String? statusBadgeIcon;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final pct = (progress.clamp(0.0, 1.0) * 100).round();
    return BmkgCard(
      padding: EdgeInsets.all(compact ? 16 : 20),
      onTap: onTap,
      semanticLabel: '$name, $amountText${targetText != null ? ' dari $targetText' : ''}, $pct persen',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              BmkgIconBadge(icon: BmkgIcons.goal, fg: c.brandPrimary, bg: c.brandSoft, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: BmkgText.bodyStrong(c.textPrimary)),
              ),
              if (isPriority) ...[
                const SizedBox(width: 8),
                BmkgIcon(BmkgIcons.star, role: BmkgIconRole.emphasis, size: 18, color: c.brandPrimary, semanticLabel: 'Prioritas'),
              ],
            ],
          ),
          SizedBox(height: compact ? 12 : 16),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(amountText, style: BmkgText.headingSection(c.textPrimary)),
              if (targetText != null) Text('dari $targetText', style: BmkgText.caption(c.textSecondary, true)),
            ],
          ),
          if (targetText == null) ...[
            const SizedBox(height: 4),
            Text('Goal · tanpa target nominal', style: BmkgText.caption(c.textSecondary)),
          ] else ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: BmkgGoalProgressBar(progress: progress)),
                const SizedBox(width: 12),
                Text('$pct%', style: BmkgText.caption(c.brandText, true)),
              ],
            ),
          ],
          if (statusBadgeText != null || accountBadgeText != null || (insightText ?? estimateText) != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (statusBadgeText != null) BmkgBadge(statusBadgeText!, tone: statusBadgeTone, icon: statusBadgeIcon),
                if (accountBadgeText != null) BmkgBadge(accountBadgeText!, icon: BmkgIcons.wallet),
                if ((insightText ?? estimateText) != null)
                  Text((insightText ?? estimateText)!, style: BmkgText.caption(insightTone == BmkgInsightTone.warning ? c.warningText : c.textSecondary)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Inbox candidate card: source tag, timestamp, Duplikat? badge, body, and 360dp-friendly action hierarchy:
/// complete = `Tolak` (48 icon) + `Edit` (secondary) + `Setujui` (primary); incomplete = `Tolak` + single `Lengkapi & Setujui` button.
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

  /// Single line below the title (e.g. "Makan & Minum · BCA").
  final String? subtitle;
  final String? detail;

  /// Warning hint for incomplete cards (e.g. "Lengkapi dompet sebelum disetujui").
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
              // Wrap instead of overflowing on narrow screens or large text scales.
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

/// Wallet badge text for [BmkgPocketCard] from server-ordered account names (spec B 22.2).
String? pocketAccountBadgeText(List<String> names) {
  if (names.isEmpty) return null;
  // Sweep B5: the length threshold applies to a single long name too.
  if (names.length == 1) return names.single.length > 18 ? '1 Dompet' : names.single;
  final joined = names.join(' · ');
  if (names.length > 2 || joined.length > 18) return '${names.length} Dompet';
  return joined;
}

/// Pocket card. [amountText]/[accountBadgeText] are pre-formatted/masked by the caller.
/// Actions with a null callback are omitted.
class BmkgPocketCard extends StatelessWidget {
  const BmkgPocketCard({
    super.key,
    required this.name,
    required this.amountText,
    this.accountBadgeText,
    this.onTap,
    this.onTopUp,
    this.onWithdraw,
    this.onUse,
    this.statusBadgeText,
    this.statusBadgeTone = BmkgBadgeTone.neutral,
    this.statusBadgeIcon,
    this.categoryIcon,
    this.categoryName,
  });

  final String name;
  final String amountText;
  final String? accountBadgeText;
  final String? statusBadgeText;
  final BmkgBadgeTone statusBadgeTone;
  final String? statusBadgeIcon;
  final String? categoryIcon;
  final String? categoryName;
  final VoidCallback? onTap;
  final VoidCallback? onTopUp;
  final VoidCallback? onWithdraw;
  final VoidCallback? onUse;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final label = '$name, Saldo Kantong $amountText${accountBadgeText != null ? ', $accountBadgeText' : ''}';
    final card = BmkgCard(
      onTap: onTap,
      semanticLabel: label,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              categoryIcon == null
                  ? BmkgIconBadge(icon: BmkgIcons.moneyBag, fg: c.brandPrimary, bg: c.brandSoft)
                  : BmkgIconBadge.category(context, categoryIcon),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: BmkgText.bodyStrong(c.textPrimary)),
                    if (categoryName != null) ...[const SizedBox(height: 2), Text(categoryName!, style: BmkgText.caption(c.textSecondary))],
                  ],
                ),
              ),
              if (statusBadgeText != null) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: BmkgBadge(statusBadgeText!, tone: statusBadgeTone, icon: statusBadgeIcon),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: Text('Saldo Kantong', style: BmkgText.caption(c.textSecondary))),
              if (accountBadgeText != null)
                Flexible(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: BmkgBadge(accountBadgeText!, icon: BmkgIcons.wallet),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(amountText, style: BmkgText.headingScreen(c.textPrimary)),
          ),
          if (onTopUp != null || onWithdraw != null || onUse != null) ...[
            const SizedBox(height: 12),
            BmkgPocketActions(onTopUp: onTopUp, onWithdraw: onWithdraw, onUse: onUse, size: BmkgButtonSize.sm),
          ],
        ],
      ),
    );
    return onTap == null ? Semantics(container: true, label: label, child: card) : card;
  }
}

class BmkgPocketActions extends StatelessWidget {
  const BmkgPocketActions({super.key, this.onTopUp, this.onWithdraw, this.onUse, this.size = BmkgButtonSize.md});

  final VoidCallback? onTopUp;
  final VoidCallback? onWithdraw;
  final VoidCallback? onUse;
  final BmkgButtonSize size;

  @override
  Widget build(BuildContext context) {
    final buttons = [
      if (onTopUp != null) BmkgButton(label: 'Isi', size: size, onPressed: onTopUp),
      if (onWithdraw != null) BmkgButton(label: 'Tarik', size: size, variant: BmkgButtonVariant.secondary, onPressed: onWithdraw),
      if (onUse != null) BmkgButton(label: 'Pakai', size: size, variant: BmkgButtonVariant.secondary, onPressed: onUse),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - 8 * (buttons.length - 1)) / buttons.length;
        if (width < 40 + MediaQuery.textScalerOf(context).scale(40)) {
          return Column(spacing: 8, children: buttons);
        }
        return Row(spacing: 8, children: [for (final button in buttons) Expanded(child: button)]);
      },
    );
  }
}

/// Wallet card: type icon (duotone), name, balance, chevron. When [freeText]/[allocatedText]/
/// [allocatedFraction] are provided and not archived, shows the Free/Allocated bar (spec B 22.2).
class BmkgAccountCard extends StatelessWidget {
  const BmkgAccountCard({
    super.key,
    required this.name,
    required this.type,
    required this.balanceText,
    this.onTap,
    this.archived = false,
    this.freeText,
    this.allocatedText,
    this.allocatedFraction,
  });
  final String name;

  /// `bank`, `ewallet`, or `cash` (`accounts.type` value).
  final String type;
  final String balanceText;
  final VoidCallback? onTap;
  final bool archived;

  /// Pre-formatted/masked by caller; bar renders only when all three are set and not archived.
  final String? freeText;
  final String? allocatedText;
  final double? allocatedFraction;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final showBar = !archived && freeText != null && allocatedText != null && allocatedFraction != null;
    final row = BmkgListRow(
      title: name,
      // Figma: subtitle = account type ("Rekening Bank", "E-Wallet", "Tunai").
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
      onTap: showBar ? null : onTap,
      forceChevron: showBar && onTap != null,
    );
    if (!showBar) return row;
    final fraction = allocatedFraction!.clamp(0.0, 1.0);
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        Padding(
          padding: const EdgeInsets.fromLTRB(56, 0, 4, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(BmkgRadius.full),
                child: SizedBox(
                  height: 6,
                  child: Stack(
                    children: [
                      Positioned.fill(child: ColoredBox(color: c.bgSubtle)),
                      FractionallySizedBox(
                        widthFactor: fraction,
                        heightFactor: 1,
                        child: ColoredBox(color: c.brandPrimary),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Bebas: $freeText · Disisihkan: $allocatedText',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: BmkgText.caption(c.textSecondary, true).copyWith(fontWeight: FontWeight.w400),
              ),
            ],
          ),
        ),
      ],
    );
    return Semantics(
      button: onTap != null,
      label: '$name, $balanceText, Bebas $freeText, Disisihkan $allocatedText',
      excludeSemantics: true,
      onTap: onTap,
      child: onTap == null
          ? body
          : InkWell(
              onTap: onTap,
              hoverColor: Colors.transparent,
              focusColor: Colors.transparent,
              borderRadius: BorderRadius.circular(BmkgRadius.r12),
              child: body,
            ),
    );
  }
}
