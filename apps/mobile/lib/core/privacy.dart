import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import 'money.dart';
import '../design_system/tokens.dart' show bmkgTabular;

/// FR-010 Hide Balance: every amount renders as this mask while hidden.
const maskedAmount = '•••••';

final _rupiahInText = RegExp(r'(\bRp\.?|\bIDR)\s?[\d.,]*\d', caseSensitive: false);

/// Free-form text from the server/notifications may contain amounts ("Sisa Aman Dipakai hanya Rp 2.350.000"): mask them while Hide Balance is active.
String maskRupiahIn(String text) => text.replaceAll(_rupiahInText, maskedAmount);

/// Device-local preference. Read once at startup (see main) so amounts never flash before it loads.
class PrivacyPrefs {
  PrivacyPrefs({this.hideBalance = false, this.storage});
  static const _key = 'hide_balance';
  final bool hideBalance;
  final FlutterSecureStorage? storage;

  static Future<PrivacyPrefs> load([FlutterSecureStorage storage = const FlutterSecureStorage()]) async {
    try {
      return PrivacyPrefs(
        hideBalance: await storage.read(key: _key) == 'true',
        storage: storage,
      );
    } catch (_) {
      return PrivacyPrefs(storage: storage); // unreadable store: start visible, still try to save later
    }
  }

  Future<void> save(bool hidden) async {
    try {
      await storage?.write(key: _key, value: '$hidden');
    } catch (_) {
      // The toggle already applied in memory; failing to persist must not break the UI.
    }
  }
}

/// Overridden in main() with the stored value; the default (memory only) serves tests.
final privacyPrefsProvider = Provider<PrivacyPrefs>((ref) => PrivacyPrefs());

class HideBalanceController extends Notifier<bool> {
  @override
  bool build() => ref.watch(privacyPrefsProvider).hideBalance;

  /// Flips in memory first (instant, well under 100 ms), then persists in the background.
  void toggle() {
    state = !state;
    unawaited(ref.read(privacyPrefsProvider).save(state));
  }
}

final hideBalanceProvider = NotifierProvider<HideBalanceController, bool>(HideBalanceController.new);

/// Rupiah amount that respects Hide Balance. [prefix] is e.g. "-" or "+" for signed list amounts.
class MoneyText extends ConsumerWidget {
  const MoneyText(this.amount, {super.key, this.style, this.prefix = '', this.textAlign});
  final String amount;
  final TextStyle? style;
  final String prefix;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hidden = ref.watch(hideBalanceProvider);
    return Semantics(
      label: hidden ? 'Nominal disembunyikan' : null,
      excludeSemantics: hidden,
      child: Text(
        hidden ? maskedAmount : '$prefix${formatRupiah(amount)}',
        textAlign: textAlign,
        style: const TextStyle(fontFeatures: bmkgTabular).merge(style),
      ),
    );
  }
}
