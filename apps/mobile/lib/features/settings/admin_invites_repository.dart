import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../accounts/accounts_repository.dart' show watchSession;

/// Status undangan seperti dikirim API (`pending|expired|accepted|revoked`) dengan label SCR-11.
enum InviteState {
  pending('Menunggu'),
  accepted('Bergabung'),
  expired('Kedaluwarsa'),
  revoked('Dibatalkan');

  const InviteState(this.label);
  final String label;

  static InviteState parse(String? raw) => InviteState.values.where((s) => s.name == raw).firstOrNull ?? InviteState.pending;
}

class Invitation {
  Invitation.fromJson(Map<String, dynamic> j)
    : id = j['id'] as int,
      email = j['email'] as String,
      state = InviteState.parse(j['status'] as String?),
      invitedByName = j['invitedByName'] as String?,
      expiresAt = DateTime.parse(j['expiresAt'] as String).toLocal(),
      createdAt = DateTime.parse(j['createdAt'] as String).toLocal(),
      acceptedAt = j['acceptedAt'] == null ? null : DateTime.parse(j['acceptedAt'] as String).toLocal();

  final int id;
  final String email;
  final InviteState state;
  final String? invitedByName;
  final DateTime expiresAt;
  final DateTime createdAt;
  final DateTime? acceptedAt;
}

/// Hasil mengundang: [link] hanya dikembalikan sekali ke admin yang baru membuatnya (untuk `Salin Link`
/// saat email gagal terkirim); [emailSent] false berarti link perlu dibagikan manual.
class InviteResult {
  const InviteResult({required this.invitation, required this.link, required this.emailSent});
  final Invitation invitation;
  final String link;
  final bool emailSent;
}

class AdminInvitesRepository {
  AdminInvitesRepository(this._dio);
  final Dio _dio;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<List<Invitation>> fetch() => _call(() async {
    final data = (await _dio.get<Map<String, dynamic>>('/admin/invites')).data!;
    return (data['invitations'] as List).map((j) => Invitation.fromJson(j as Map<String, dynamic>)).toList();
  });

  /// Mengundang email baru, atau mengirim ulang (token dirotasi dan masa berlaku 7 hari dimulai lagi).
  Future<InviteResult> invite(String email) => _call(() async {
    final data = (await _dio.post<Map<String, dynamic>>('/admin/invites', data: {'email': email})).data!;
    return InviteResult(invitation: Invitation.fromJson(data['invitation'] as Map<String, dynamic>), link: data['link'] as String, emailSent: data['emailSent'] as bool);
  });

  Future<void> revoke(int id) => _call(() => _dio.delete<void>('/admin/invites/$id'));
}

final adminInvitesRepositoryProvider = Provider<AdminInvitesRepository>((ref) => AdminInvitesRepository(ref.watch(dioProvider)));

final adminInvitesProvider = FutureProvider<List<Invitation>>((ref) {
  watchSession(ref);
  return ref.watch(adminInvitesRepositoryProvider).fetch();
});
