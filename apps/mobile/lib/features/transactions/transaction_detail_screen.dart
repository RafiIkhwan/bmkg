import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/calendar.dart';
import '../../core/money.dart';
import '../../core/privacy.dart';
import '../../design_system/buttons.dart';
import '../../design_system/cards.dart';
import '../../design_system/feedback.dart';
import '../../design_system/icons.dart';
import '../../design_system/navigation.dart';
import '../../design_system/sheets.dart';
import '../../design_system/theme.dart';
import '../../design_system/tokens.dart';
import '../accounts/accounts_repository.dart';
import '../inbox/receipt_image.dart';
import '../pockets/pockets_repository.dart';
import 'transaction_form_screen.dart';
import 'transaction_tile.dart';
import 'transactions_repository.dart';

/// Opens the detail screen. Resolves to a toast message when the transaction was deleted.
Future<String?> openTransactionDetail(BuildContext context, Txn txn) =>
    Navigator.push<String>(context, MaterialPageRoute(builder: (_) => TransactionDetailScreen(txn: txn)));

/// Transaction Detail: full details, receipt photo (authorised download), Edit, and Delete.
/// Opened from Home and Reports with identical behavior.
class TransactionDetailScreen extends ConsumerStatefulWidget {
  const TransactionDetailScreen({super.key, required this.txn});
  final Txn txn;

  @override
  ConsumerState<TransactionDetailScreen> createState() => _TransactionDetailScreenState();
}

class _TransactionDetailScreenState extends ConsumerState<TransactionDetailScreen> {
  late Txn _txn = widget.txn;
  bool _busy = false;
  ApiException? _error;

  Future<void> _edit() async {
    final saved = await openTransactionForm(context, editing: _txn);
    if (saved != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final fresh = await ref.read(transactionsRepositoryProvider).fetchOne(_txn.id);
      if (!mounted) return;
      setState(() {
        _txn = fresh;
        _error = null;
      });
      showBmkgToast(context, message: 'Transaksi diperbarui.');
    } on ApiException catch (e) {
      if (!mounted) return;
      // The form also offers Hapus: a 404 here means it was deleted there.
      if (e.status == 404) return Navigator.pop(context, 'Transaksi dihapus.');
      if (e.status != 401) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(String account) async {
    final ok = await showBmkgConfirmSheet(
      context,
      title: 'Hapus transaksi ini?',
      message: 'Saldo $account dikembalikan seperti sebelum transaksi dicatat, dan laporan ikut diperbarui.',
      confirmLabel: 'Hapus',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(transactionsRepositoryProvider).delete(_txn.id);
      refreshAfterWrite(ref);
      if (mounted) Navigator.pop(context, 'Transaksi dihapus.');
    } on ApiException catch (e) {
      if (mounted && e.status != 401) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final t = _txn;
    final accounts = ref.watch(accountsProvider).value?.accounts ?? const <Account>[];
    final categories = ref.watch(categoriesProvider).value ?? const <Category>[];
    final look = txnLook(t, accounts, categories);
    const chip = 'Transfer Internal';
    final hidden = ref.watch(hideBalanceProvider);
    String money(String v) => hidden ? maskedAmount : formatRupiah(v);
    final note = t.note?.trim() ?? '';
    final pocket = t.pocketId == null ? null : ref.watch(pocketsProvider).value?.pockets.where((p) => p.id == t.pocketId).firstOrNull;
    final from = accountName(accounts, t.accountId);
    final error = _error;

    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: c.bgCanvas,
        appBar: BmkgTopBar(
          title: 'Detail Transaksi',
          actions: [BmkgTopBarAction(icon: BmkgIcons.pen, label: 'Ubah transaksi', onPressed: _busy ? null : _edit)],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  children: [
                    if (error != null) ...[
                      BmkgCallout(tone: BmkgTone.error, title: 'Gagal memproses transaksi', message: error.message),
                      const SizedBox(height: 12),
                    ],
                    // Figma AmountHero: category badge 64, amount 32/40, name/merchant 13/20.
                    Center(
                      child: t.type == TxType.transfer
                          ? BmkgIconBadge(icon: BmkgIcons.transfer, fg: c.transferFg, bg: c.transferBg, size: 64, iconSize: 32)
                          : BmkgIconBadge.category(context, look.categoryIcon, size: 64),
                    ),
                    const SizedBox(height: 6),
                    Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(hidden ? maskedAmount : '${look.prefix}${formatRupiah(t.amount)}', style: BmkgText.amountHero(txnColor(c, look.kind))),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(look.title, textAlign: TextAlign.center, style: BmkgText.body(c.textPrimary)),
                    const SizedBox(height: 12),
                    BmkgCard(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      child: Column(
                        children: [
                          if (t.type == TxType.transfer) ...[
                            _Row('Jenis', Text(chip)),
                            _Row('Dari dompet', Text(from)),
                            _Row('Ke dompet', Text(accountName(accounts, t.destinationAccountId))),
                            if (toCents(t.adminFee) > 0) _Row('Biaya admin', Text(money(t.adminFee))),
                          ] else ...[
                            _Row('Kategori', Text(look.categoryName)),
                            _Row('Dompet', Text(from)),
                          ],
                          if (t.pocketId != null)
                            _Row(
                              'Sumber Alokasi',
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(pocket?.name ?? 'Kantong terkait'),
                                  if (toCents(t.pocketDeductionAmount) > 0)
                                    Text(
                                      'Terpotong dari kantong ${money(t.pocketDeductionAmount)}',
                                      style: BmkgText.caption(c.textSecondary, true).copyWith(fontWeight: FontWeight.w400),
                                    ),
                                ],
                              ),
                            ),
                          _Row('Tanggal', Text('${formatDate(t.transactedAt)}, ${hm(t.transactedAt)}')),
                          _Row('Sumber', Text(t.source.label)),
                          if (note.isNotEmpty && note != look.title) _Row('Catatan', Text(note)),
                        ],
                      ),
                    ),
                    if (t.hasReceipt) ...[const SizedBox(height: 12), ReceiptPhotoCard(receipt: (transaction: true, id: t.id))],
                  ],
                ),
              ),
              // Figma Actions: pinned to bottom, Edit | Delete 48dp tall without icons.
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Row(
                  children: [
                    Expanded(
                      child: BmkgButton(label: 'Ubah', variant: BmkgButtonVariant.secondary, onPressed: _busy ? null : _edit),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: BmkgButton(label: 'Hapus', variant: BmkgButtonVariant.ghostDestructive, onPressed: _busy ? null : () => _delete(from)),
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
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value);
  final String label;
  final Widget value;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: BmkgSpace.tap),
      child: Row(
        children: [
          Text(label, style: BmkgText.body(c.textSecondary)),
          const SizedBox(width: 16),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: DefaultTextStyle.merge(textAlign: TextAlign.right, style: BmkgText.bodyStrong(c.textPrimary, true), child: value),
            ),
          ),
        ],
      ),
    );
  }
}
