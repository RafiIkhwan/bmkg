import 'monitored_apps.dart';

/// FR-006 on-device pre-filter. Runs before anything touches the network: OTP/security and promo
/// text, notifications without a Rupiah amount, and apps the user did not pick never leave the phone.
///
/// The patterns are plain strings so the Android listener applies the very same rules before it
/// even buffers a notification (java.util.regex and Dart RegExp share this syntax; keep it to
/// \b, \s, \d, groups and alternation). The server repeats the check as defense in depth.
abstract final class NotificationPatterns {
  static const security =
      r'\b(otp|kode\s+(verifikasi|otp|rahasia|keamanan|aktivasi|akses)|verification\s+code|one[\s-]?time\s+password|pin|m-?pin|rahasiakan|jangan\s+(bagikan|berikan|beritahu|sebarkan)|kata\s+sandi|password)\b';
  // A promo OFFER ("promo cashback hingga ...", "voucher untuk kamu") is not the same as a discount
  // already applied to a finished payment ("berhasil dengan potongan harga untuk member", "dengan
  // voucher"): offer wording disqualifies a transaction unit, the bare promo word only blocks when
  // no completed transaction is present at all. [failure] also covers not-yet-finished money
  // (menunggu / bare diproses / kami proses / diajukan / dalam N hari / diterbitkan; only telah/sudah/
  // berhasil diproses is finished). [notice] is card,
  // bill, limit and due-date context: it blocks on its own, but never kills an explicit completed
  // payment of that same bill or card. An explicit cancellation anywhere wins over an earlier success.
  static const promo =
      r'\b(promo|gratis\s+ongkir|flash\s+sale|spesial\s+(buat|untuk)\s+kamu|hadiah\s+menanti|undian|dapatkan|nikmati)\b|\b(cashback|hemat|potongan|diskon|voucher|kupon)\b.{0,40}\b(hingga|sd|sampai|up\s+to|berikutnya)\b|\b(mendapatkan|klaim|raih)\b.{0,30}\b(voucher|kupon|cashback|diskon|promo|hadiah)\b|\b(voucher|kupon|cashback|diskon)\b.{0,30}\b(diklaim|diaktifkan|berlaku|terbatas)\b|\b(voucher|kupon|cashback|diskon)\b.{0,30}\b(buat|untuk)\s+(kamu|anda)\b';

  static const promoWord =
      r'\b(diskon|voucher|kupon|cashback|potongan|hemat)\b';

  static const failure =
      r'\b(gagal|ditolak|dibatalkan|pembatalan|declined|failed|failure|unsuccessful|cancelled|canceled|insufficient|kedaluwarsa|kadaluarsa|expired|pending|processing|awaiting|unpaid|menunggu|tertunda|ditunda|diajukan|pengajuan|permintaan|diterbitkan)\b|\b(tidak|belum|tak|nggak|gak)\s+(berhasil|sukses|dapat|bisa|terproses|cukup|mencukupi|dibayar|terkirim|diterima|disetujui|terkonfirmasi|selesai|masuk|lunas|terbayar|tercatat|kembali|dikembalikan)\b|\bnot\s+(successful|completed|approved|processed)\b|\b(sedang|masih)\s+(diproses|berlangsung|dikonfirmasi|diverifikasi|memproses)\b|\bdalam\s+proses\b|\bakan\s+(diterima|dikirim|dibayar|diproses|masuk|ditransfer|dikembalikan|kembali)\b|(?:^\s*|[^\w\s]\s*|\b(?!(?:telah|sudah|udah)\b)\w+\s+)kami\s+(sedang\s+|masih\s+|akan\s+)?proses\b|(?:^\s*|[^\w\s]\s*|\b(?!(?:telah|sudah|udah|berhasil|selesai)\b)\w+\s+)diproses\b|\b(dalam|maksimal|maks|selambatnya)\s+(\w+\s+)?\d+(\s*-\s*\d+)?\s*(hari|jam|minggu)\b|\bdalam\s+beberapa\s+(hari|jam)\b|\b(refund|pengembalian(\s+dana)?)\b.{0,40}\b(disetujui|approved)\b|\b(memerlukan|perlu|butuh)\s+(persetujuan|konfirmasi|verifikasi)\b|\b(being\s+processed|in\s+progress|under\s+review)\b|\bsaldo(nya)?\s+kurang(?!\s+dari)\b|\bsaldo(nya)?\b.{0,24}\bkurang\s+untuk\b';

  static const cancelled =
      r'\b(dibatalkan|cancelled|canceled)\b';

  static const notice =
      r'\b(card\s+limits?|increasing\s+to|limit|kartu\s+(kredit|debit)|tagihan|jatuh\s+tempo|pinjaman)\b';

  static const callToAction =
      r'\b(yuk|ayo|segera|jangan\s+lupa|buruan|pengingat)\b.{0,40}\b(top[\s-]?up|isi\s+saldo|bayar|pembayaran)\b|\b(top[\s-]?up|isi\s+saldo)\b.{0,40}\b(sekarang|nikmati|yuk|ayo)\b|\b(bayar|lunasi)\s+sekarang\b';

  /// Wording that says money actually moved. Mutasi debit/kredit only in statement phrasing, never bare "kartu kredit".
  /// Approval counts only scoped to a transaction word ("transaksi kartu ... disetujui"), never bare:
  /// an approved card application, loan or refund has moved no money, so refund/pengembalian are not
  /// completed on their own either -- a refund counts when it is diterima / sudah masuk / berhasil.
  static const completed =
      r'\b(berhasil|sukses|successful|successfully|completed|lunas|terbayar)\b|\b(uang|dana|saldo|transfer|refund)\s+(masuk|keluar)\b|\b(menerima|terima|diterima)\b|\b(udah|sudah|telah)\s+(masuk|diterima|dibayar|tercatat|terkirim|diproses)\b|\bselesai\s+diproses\b|\b(transaksi|pembayaran|pembelian|transfer|top[\s-]?up|transaction|payment|purchase)\b.{0,60}\b(disetujui|approved|tercatat)\b|\b(disetujui|approved)\b.{0,30}\b(transaksi|pembayaran|pembelian|transfer|transaction|payment|purchase)\b|\b(pengeluaran|pemasukan)\s+sebesar\b|^\s*(debit|debet|kredit|credit)\b|\b(mutasi|transaksi|dana|uang)\s+(debit|debet|kredit)\b|\b(debit|debet|kredit)\s+(sebesar|senilai|pada|di|dari|ke)\b';

  /// "Rp15.000", "Rp 15.000,00", "IDR 15,000.00".
  static const amount = r'(\bRp\.?|\bIDR)\s?\d';
}

enum LocalVerdict {
  /// Looks like a transaction from a picked app: may be sent to the server.
  send,

  /// OTP, PIN or other security text: dropped, never stored or sent.
  security,

  /// Promo or ad: dropped.
  promo,

  /// Failed payment, limit notice or other non-transaction: dropped.
  nonTransaction,

  /// No Rupiah amount, so not a transaction: dropped.
  noAmount,

  /// From an app the user did not pick: dropped.
  notSelected,
}

final _security = RegExp(NotificationPatterns.security, caseSensitive: false);
final _promo = RegExp(NotificationPatterns.promo, caseSensitive: false);
final _promoWord = RegExp(NotificationPatterns.promoWord, caseSensitive: false);
final _notice = RegExp(NotificationPatterns.notice, caseSensitive: false);
final _callToAction = RegExp(NotificationPatterns.callToAction, caseSensitive: false);
final _cancelled = RegExp(NotificationPatterns.cancelled, caseSensitive: false);
final _failure = RegExp(NotificationPatterns.failure, caseSensitive: false);
final _completed = RegExp(NotificationPatterns.completed, caseSensitive: false);
final _amount = RegExp(NotificationPatterns.amount, caseSensitive: false);

LocalVerdict localVerdict({required String packageName, required String title, required String text, required Set<String> selectedAppIds}) {
  final app = appForPackage(packageName);
  if (app == null || !selectedAppIds.contains(app.id)) return LocalVerdict.notSelected;
  final full = '$title\n$text';
  if (_security.hasMatch(full)) return LocalVerdict.security;
  if (_cancelled.hasMatch(full)) return LocalVerdict.nonTransaction;
  // Clause semantics (mirrors the server parser): a clean completed transaction unit wins over
  // promo, warning, bill or call-to-action footers in other clauses; without one they block.
  final clauses = notificationClauses(full);
  final cleanCompleted = _transactionUnits(clauses).any(
    (u) => _completed.hasMatch(u) && _amount.hasMatch(u) && !_failure.hasMatch(u) && !_promo.hasMatch(u) && !_callToAction.hasMatch(u),
  );
  if (!cleanCompleted) {
    if (clauses.any(_failure.hasMatch)) return LocalVerdict.nonTransaction;
    if (clauses.any((c) => _promo.hasMatch(c) || _promoWord.hasMatch(c))) return LocalVerdict.promo;
    if (clauses.any((c) => _notice.hasMatch(c) || _callToAction.hasMatch(c))) return LocalVerdict.nonTransaction;
  }
  if (!_amount.hasMatch(full)) return LocalVerdict.noAmount;
  return LocalVerdict.send;
}

/// Clauses of a notification: sentence punctuation separates them, but a dot or comma between
/// digits belongs to the amount ("Rp 150.000,00") and abbreviations ("s.d.", "Rp.") are not ends.
/// Mirrored in the server parser and NotificationStore.kt; keep the three in sync.
List<String> notificationClauses(String text) {
  final clean = text.replaceAll(RegExp(r'\bs\.\s?d\.', caseSensitive: false), 'sd').replaceAll(RegExp(r'\bRp\.', caseSensitive: false), 'Rp');
  final clauses = <String>[];
  final current = StringBuffer();
  bool digit(int i) => i >= 0 && i < clean.length && clean.codeUnitAt(i) >= 0x30 && clean.codeUnitAt(i) <= 0x39;
  for (var i = 0; i < clean.length; i++) {
    final ch = clean[i];
    final separator = '\n;!?'.contains(ch) || ('.,'.contains(ch) && !(digit(i - 1) && digit(i + 1)));
    if (separator) {
      if (current.toString().trim().isNotEmpty) clauses.add(current.toString().trim());
      current.clear();
    } else {
      current.write(ch);
    }
  }
  if (current.toString().trim().isNotEmpty) clauses.add(current.toString().trim());
  return clauses;
}

/// The units a completed transaction may occupy: one clause, or a short amount-less status clause
/// ("Pembayaran Berhasil", "Berhasil!") joined to the ONE amount clause right next to it. Titles put
/// the status in its own clause and the amount in the body, so clause-only matching dropped real
/// payments that carried a promo footer; joining anything wider would let a footer ride along.
/// Mirrored in the server parser and NotificationStore.kt; keep the three in sync.
List<String> _transactionUnits(List<String> clauses) {
  bool status(String c) => !_amount.hasMatch(c) && c.length <= 80 && _completed.hasMatch(c) && !_failure.hasMatch(c) && !_promo.hasMatch(c) && !_callToAction.hasMatch(c);
  final units = <String>[];
  for (var i = 0; i < clauses.length; i++) {
    units.add(clauses[i]);
    if (i + 1 < clauses.length) {
      final next = clauses[i + 1];
      if ((status(clauses[i]) && _amount.hasMatch(next)) || (_amount.hasMatch(clauses[i]) && status(next))) units.add('${clauses[i]} $next');
    }
  }
  return units;
}
