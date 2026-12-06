import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/money.dart';
import '../accounts/accounts_repository.dart';
import '../../design_system/buttons.dart';
import '../../design_system/controls.dart';
import '../../design_system/feedback.dart';
import '../../design_system/inputs.dart';
import '../../design_system/theme.dart';
import '../../design_system/tokens.dart';
import '../auth/auth_widgets.dart' show AuthBottomActions, AuthPage;
import '../pockets/pockets_repository.dart';

/// Penanda "onboarding sudah dilihat" per pengguna, di penyimpanan aman perangkat (muncul 1x seumur akun di perangkat ini).
class OnboardingPrefs {
  const OnboardingPrefs([this.storage = const FlutterSecureStorage()]);
  final FlutterSecureStorage storage;

  static String _key(int userId) => 'onboarding_done_$userId';

  Future<bool> isDone(int userId) async {
    try {
      return await storage.read(key: _key(userId)) == 'true';
    } catch (_) {
      return true; // penyimpanan tak terbaca: jangan memaksa onboarding berulang
    }
  }

  Future<void> markDone(int userId) async {
    try {
      await storage.write(key: _key(userId), value: 'true');
    } catch (_) {
      // Gagal menyimpan hanya berarti onboarding bisa muncul lagi; tidak boleh memblokir pengguna.
    }
  }
}

final onboardingPrefsProvider = Provider<OnboardingPrefs>((ref) => const OnboardingPrefs());

final onboardingDoneProvider = FutureProvider.family<bool, int>((ref, userId) => ref.watch(onboardingPrefsProvider).isDone(userId));

/// Preset dompet populer (SCR-01B Step 1): mengisi nama dan jenis dompet sekaligus.
const _presets = <({String name, AccountType type})>[
  (name: 'BCA', type: AccountType.bank),
  (name: 'Mandiri', type: AccountType.bank),
  (name: 'Jago', type: AccountType.bank),
  (name: 'GoPay', type: AccountType.ewallet),
  (name: 'OVO', type: AccountType.ewallet),
  (name: 'DANA', type: AccountType.ewallet),
  (name: 'Tunai', type: AccountType.cash),
];

/// SCR-01B · Onboarding 2 Langkah: tambah dompet pertama, lalu (opsional) kenali rumus Aman Dipakai.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key, required this.userId});
  final int userId;

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _balance = TextEditingController();
  final _target = TextEditingController();
  int _step = 1;
  String _createdBalance = '0';
  bool _busy = false;
  ApiException? _error;

  @override
  void dispose() {
    _name.dispose();
    _balance.dispose();
    _target.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    await ref.read(onboardingPrefsProvider).markDone(widget.userId);
    ref.invalidate(onboardingDoneProvider(widget.userId));
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _createWallet() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final initial = parseRupiahInput(_balance.text.isEmpty ? '0' : _balance.text)!;
      await ref.read(accountsRepositoryProvider).createAccount(name: _name.text.trim(), type: _typeFor(_name.text.trim()), initialBalance: initial);
      ref.invalidate(accountsProvider);
      if (mounted) {
        setState(() {
          _createdBalance = initial;
          _step = 2;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveTarget() async {
    final target = parseRupiahInput(_target.text);
    if (_busy) return;
    if (target == null || target == '0') return _finish();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(pocketsRepositoryProvider).setMonthlySavingTarget(target);
      await _finish();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Jenis dompet diturunkan dari nama (Figma tidak punya pemilih jenis): preset dikenali, nama bebas = bank.
  AccountType _typeFor(String name) {
    final key = name.toLowerCase();
    if (key == 'shopeepay') return AccountType.ewallet;
    return _presets.where((p) => p.name.toLowerCase() == key).firstOrNull?.type ?? AccountType.bank;
  }

  Widget _steps(BmkgColors c) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          for (var i = 1; i <= 2; i++) ...[
            if (i > 1) const SizedBox(width: 6),
            Expanded(
              child: Container(
                height: 4,
                decoration: BoxDecoration(color: i <= _step ? c.brandPrimary : c.bgSubtle, borderRadius: BorderRadius.circular(2)),
              ),
            ),
          ],
        ],
      ),
      const SizedBox(height: 12),
      Text('Langkah $_step dari 2', style: BmkgText.caption(c.textSecondary)),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return PopScope(
      canPop: false,
      child: AuthPage(
        formKey: _formKey,
        topPadding: 24,
        // Step 2: CTA menempel di dasar (Figma 110:7434); Step 1: tombol inline setelah isian (Figma 110:7277).
        action: _step == 2
            ? AuthBottomActions(
                children: [
                  BmkgButton(label: 'Mulai Pakai BMKG', loading: _busy, loadingLabel: 'Menyimpan…', onPressed: _saveTarget),
                  BmkgButton(label: 'Lewati', variant: BmkgButtonVariant.ghost, onPressed: _busy ? null : _finish),
                ],
              )
            : null,
        children: [_steps(c), const SizedBox(height: 12), ..._step == 1 ? _walletStep(context) : _formulaStep(context)],
      ),
    );
  }

  Widget? _errorCallout() {
    final error = _error;
    if (error == null) return null;
    return BmkgCallout(tone: BmkgTone.error, title: error.displayTitle, message: error.message);
  }

  List<Widget> _walletStep(BuildContext context) {
    final c = context.bmkg;
    final callout = _errorCallout();
    return [
      Semantics(header: true, child: Text('Tambah dompet pertamamu', style: BmkgText.headingScreen(c.textPrimary))),
      const SizedBox(height: 12),
      Text('Pilih tempat uangmu disimpan. Kamu bisa menambah dompet lain nanti.', style: BmkgText.body(c.textSecondary)),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        children: [for (final p in _presets) BmkgPillChip(label: p.name, selected: _name.text == p.name, onTap: () => setState(() => _name.text = p.name))],
      ),
      const SizedBox(height: 12),
      BmkgTextField(
        label: 'Nama dompet',
        controller: _name,
        hint: 'Contoh: BCA Tabungan',
        textCapitalization: TextCapitalization.words,
        enabled: !_busy,
        onChanged: (_) => setState(() {}),
        validator: (v) => (v == null || v.trim().isEmpty) ? 'Nama dompet wajib diisi.' : null,
      ),
      const SizedBox(height: 12),
      BmkgAmountField(
        controller: _balance,
        label: 'Saldo sekarang',
        enabled: !_busy,
        presets: [
          for (final (label, add) in const [('+50rb', 50000), ('+100rb', 100000), ('+500rb', 500000), ('+1jt', 1000000)]) BmkgAmountPreset(label, (d) => '${(int.tryParse(d) ?? 0) + add}'),
        ],
        validator: (v) => (v == null || v.isEmpty || parseRupiahInput(v) != null) ? null : 'Masukkan saldo awal yang valid, boleh 0.',
        onSubmitted: (_) => _createWallet(),
      ),
      if (callout != null) ...[const SizedBox(height: 12), callout],
      const SizedBox(height: 24),
      // Figma: Lanjut redup sampai nama dompet terisi.
      BmkgButton(label: 'Lanjut', loading: _busy, loadingLabel: 'Menyimpan…', onPressed: _name.text.trim().isEmpty ? null : _createWallet),
      // Deviasi: Figma tidak menampilkan "Lewati" di Step 1; dipertahankan sebagai tombol ghost kecil supaya onboarding bisa dilewati.
      const SizedBox(height: 4),
      Center(
        child: BmkgButton(label: 'Lewati', variant: BmkgButtonVariant.ghost, size: BmkgButtonSize.sm, expand: false, onPressed: _busy ? null : _finish),
      ),
    ];
  }

  List<Widget> _formulaStep(BuildContext context) {
    final c = context.bmkg;
    final total = formatRupiah('$_createdBalance.00');
    final callout = _errorCallout();
    Widget cell(String label, String value, {bool strong = false}) => Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(color: strong ? c.brandSoft : c.bgSubtle, borderRadius: BorderRadius.circular(BmkgRadius.r12)),
      child: Row(
        children: [
          Expanded(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.bodyStrong(strong ? c.brandText : c.textPrimary)),
          ),
          Text(value, style: BmkgText.bodyStrong(strong ? c.brandText : c.textPrimary, true)),
        ],
      ),
    );
    Widget op(String s) => SizedBox(
      height: 22,
      child: Center(child: Text(s, style: BmkgText.headingSection(c.textMuted))),
    );
    return [
      Semantics(header: true, child: Text('Kenalan dengan Aman Dipakai', style: BmkgText.headingScreen(c.textPrimary))),
      const SizedBox(height: 12),
      Text('Angka ini yang kamu lihat di Beranda: uang yang aman dibelanjakan tanpa mengganggu tabungan.', style: BmkgText.body(c.textSecondary)),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: c.bgSurface, borderRadius: BorderRadius.circular(BmkgRadius.r16), boxShadow: bmkgCardShadow(c)),
        child: Column(
          children: [
            cell('Total Saldo', total),
            const SizedBox(height: 8),
            op('−'),
            const SizedBox(height: 8),
            cell('Disisihkan di Kantong', 'Rp 0'),
            const SizedBox(height: 8),
            op('='),
            const SizedBox(height: 8),
            cell('Aman Dipakai', total, strong: true),
          ],
        ),
      ),
      const SizedBox(height: 12),
      BmkgAmountField(controller: _target, label: 'Target nabung per bulan (opsional)', enabled: !_busy, onSubmitted: (_) => _saveTarget()),
      const SizedBox(height: 12),
      Text('Dipakai untuk estimasi kapan Goal tercapai sebelum ada riwayat 30 hari.', style: BmkgText.caption(c.textMuted).copyWith(fontWeight: FontWeight.w400)),
      if (callout != null) ...[const SizedBox(height: 12), callout],
    ];
  }
}
