import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../../core/money.dart';
import '../accounts/accounts_repository.dart';
import '../transactions/transactions_repository.dart';

enum InboxSource { notification, ocr, recurring }

/// A FR-005 candidate. Every suggested field may be empty; the user fills it in SCR-05.
class InboxItem {
  InboxItem.fromJson(Map<String, dynamic> j)
    : id = j['id'] as int,
      source = InboxSource.values.byName(j['source'] as String),
      sourceLabel = j['sourceLabel'] as String?,
      type = switch (j['type']) {
        'income' => TxType.income,
        'expense' => TxType.expense,
        _ => null,
      },
      amount = j['amount'] as String?,
      merchant = j['merchant'] as String?,
      note = j['note'] as String?,
      accountId = j['accountId'] as int?,
      categoryId = j['categoryId'] as int?,
      isPossibleDuplicate = j['isPossibleDuplicate'] as bool? ?? false,
      hasReceipt = j['hasReceipt'] as bool? ?? false,
      preview = j['preview'] as String?,
      transactedAt = DateTime.parse(j['transactedAt'] as String).toLocal();
  final int id;
  final InboxSource source;

  /// "BCA", "GoPay" for notification candidates.
  final String? sourceLabel;

  /// Null when the parser could not tell money in from money out.
  final TxType? type;
  final String? amount;
  final String? merchant;
  final String? note;
  final int? accountId;
  final int? categoryId;
  final bool isPossibleDuplicate;
  final bool hasReceipt;

  /// The original notification line, so the user can check what was read.
  final String? preview;
  final DateTime transactedAt;

  /// Figma `Inbox Candidate Card` source tag.
  String get sourceTag => switch (source) {
    InboxSource.notification => 'Notif · ${sourceLabel ?? 'Aplikasi'}',
    InboxSource.ocr => 'OCR · Struk',
    InboxSource.recurring => 'Recurring',
  };

  bool get hasAmount => amount != null && toCents(amount!) > 0;

  /// 1-tap Setujui needs type, amount, an active account and an active category of that type.
  bool isCompleteWith(List<Account> accounts, List<Category> categories) {
    final account = accounts.where((a) => a.id == accountId && !a.isArchived).firstOrNull;
    final wanted = type == TxType.income ? CategoryType.income : CategoryType.expense;
    final category = categories.where((k) => k.id == categoryId && !k.isArchived && k.type == wanted).firstOrNull;
    return type != null && hasAmount && account != null && category != null;
  }
}

/// The edits sent with Setujui from "Edit Singkat". Amounts are digit strings from the keypad.
class InboxApproval {
  const InboxApproval({required this.type, required this.amount, required this.accountId, this.destinationAccountId, this.categoryId, this.adminFee = '0', this.merchant, this.note});
  final TxType type;
  final String amount;
  final int accountId;
  final int? destinationAccountId;
  final int? categoryId;
  final String adminFee;
  final String? merchant;
  final String? note;

  static String? _clean(String? s) => (s?.trim().isEmpty ?? true) ? null : s!.trim();

  Map<String, dynamic> toJson() => {
    'type': type.name,
    'amount': amount,
    'accountId': accountId,
    'destinationAccountId': type == TxType.transfer ? destinationAccountId : null,
    'categoryId': type == TxType.transfer ? null : categoryId,
    'adminFee': type == TxType.transfer ? adminFee : '0',
    'merchant': _clean(merchant),
    'note': _clean(note),
  };
}

/// Which stored photo to load: a candidate's or a transaction's.
typedef ReceiptRef = ({bool transaction, int id});

/// A notification captured on the device, already through the local OTP/promo filter.
class CapturedNotification {
  const CapturedNotification({required this.id, required this.packageName, required this.title, required this.text, required this.postedAt});
  factory CapturedNotification.fromMap(Map<Object?, Object?> m) => CapturedNotification(
    id: '${m['id']}',
    packageName: '${m['packageName']}',
    title: '${m['title'] ?? ''}',
    text: '${m['text'] ?? ''}',
    postedAt: DateTime.fromMillisecondsSinceEpoch((m['postedAt'] as num?)?.toInt() ?? 0),
  );
  final String id;
  final String packageName;
  final String title;
  final String text;
  final DateTime postedAt;
}

class InboxRepository {
  InboxRepository(this._dio);
  final Dio _dio;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<List<InboxItem>> fetchPending() => _call(() async {
    final data = (await _dio.get<Map<String, dynamic>>('/inbox')).data!;
    return (data['items'] as List).map((i) => InboxItem.fromJson(i as Map<String, dynamic>)).toList();
  });

  /// 1-tap when [edits] is null; the server answers 409 if another device got there first.
  Future<void> approve(int id, [InboxApproval? edits]) => _call(() => _dio.post<void>('/inbox/$id/approve', data: edits?.toJson() ?? <String, dynamic>{}));

  Future<void> reject(int id) => _call(() => _dio.post<void>('/inbox/$id/reject'));

  /// FR-007: OCR text plus the compressed photo (or text only when the server's storage is full).
  Future<InboxItem> uploadReceipt({required String text, Uint8List? image, String format = 'jpeg'}) => _call(() async {
    final form = FormData.fromMap({
      'text': text,
      if (image != null) 'image': MultipartFile.fromBytes(image, filename: 'struk.${format == 'webp' ? 'webp' : 'jpg'}', contentType: DioMediaType('image', format)),
    });
    final data = (await _dio.post<Map<String, dynamic>>('/inbox/ocr', data: form)).data!;
    return InboxItem.fromJson(data['item'] as Map<String, dynamic>);
  });

  /// Photo bytes through the authorised endpoint; the bearer token is added by AuthInterceptor.
  Future<Uint8List> fetchReceipt(ReceiptRef r) => _call(() async {
    final path = r.transaction ? '/transactions/${r.id}/receipt' : '/inbox/${r.id}/receipt';
    final res = await _dio.get<List<int>>(path, options: Options(responseType: ResponseType.bytes));
    return Uint8List.fromList(res.data!);
  });

  /// FR-006. Resolves to the server's verdict: "created", "existing" or "ignored".
  Future<String> sendNotification(CapturedNotification n) => _call(() async {
    final data = (await _dio.post<Map<String, dynamic>>(
      '/inbox/notifications',
      data: {'packageName': n.packageName, 'title': n.title, 'text': n.text, 'postedAt': n.postedAt.toUtc().toIso8601String()},
    )).data!;
    return data['status'] as String;
  });
}

final inboxRepositoryProvider = Provider<InboxRepository>((ref) => InboxRepository(ref.watch(dioProvider)));

/// Pending candidates. Refetched whenever the screen opens and after any write.
final inboxProvider = FutureProvider.autoDispose<List<InboxItem>>((ref) {
  watchSession(ref);
  ref.watch(ledgerRevisionProvider);
  return ref.watch(inboxRepositoryProvider).fetchPending();
});

final receiptProvider = FutureProvider.autoDispose.family<Uint8List, ReceiptRef>((ref, r) {
  watchSession(ref);
  return ref.watch(inboxRepositoryProvider).fetchReceipt(r);
});
