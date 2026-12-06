import 'package:bmkg/core/api.dart';
import 'package:bmkg/design_system/controls.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/onboarding/onboarding_screen.dart';
import 'package:bmkg/features/pockets/pockets_repository.dart';
import 'package:bmkg/features/settings/admin_invites_repository.dart';
import 'package:bmkg/features/settings/admin_invites_screen.dart';
import 'package:bmkg/features/transactions/transactions_repository.dart';
import 'package:bmkg/main.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

class _Prefs implements OnboardingPrefs {
  final done = <int>{};
  @override
  FlutterSecureStorage get storage => throw UnimplementedError();
  @override
  Future<bool> isDone(int userId) async => done.contains(userId);
  @override
  Future<void> markDone(int userId) async => done.add(userId);
}

class _Accounts extends AccountsRepository {
  _Accounts() : super(Dio());
  final created = <String>[];
  @override
  Future<void> createAccount({required String name, required AccountType type, required String initialBalance}) async => created.add('$name/${type.name}/$initialBalance');
}

class _Pockets extends PocketsRepository {
  _Pockets() : super(Dio());
  final targets = <String>[];
  @override
  Future<void> setMonthlySavingTarget(String amount) async => targets.add(amount);
}

class _AdminAuth extends AuthController {
  _AdminAuth(this.role);
  final String role;
  @override
  Future<AuthState> build() async => AuthState(
    user: AuthUser(id: 1, name: 'Dina Putri', email: 'dina@test.bmkg', role: role),
  );
}

Map<String, dynamic> inviteJson(int id, String email, String status) => {
  'id': id,
  'email': email,
  'status': status,
  'invitedByName': 'Dina Putri',
  'expiresAt': '2026-12-12T00:00:00.000Z',
  'acceptedAt': null,
  'createdAt': '2026-12-05T00:00:00.000Z',
};

class _Invites extends AdminInvitesRepository {
  _Invites(this.list) : super(Dio());
  final List<Invitation> list;
  final sent = <String>[];
  final revoked = <int>[];
  ApiException? failWith;

  @override
  Future<List<Invitation>> fetch() async => list;

  @override
  Future<InviteResult> invite(String email) async {
    if (failWith != null) throw failWith!;
    sent.add(email);
    return InviteResult(invitation: Invitation.fromJson(inviteJson(99, email, 'pending')), link: 'https://bmkg.example.id/invite/abc', emailSent: true);
  }

  @override
  Future<void> revoke(int id) async => revoked.add(id);
}

void main() {
  group('OnboardingScreen (SCR-01B)', () {
    late _Prefs prefs;
    late _Accounts accounts;
    late _Pockets pockets;

    Future<void> pump(WidgetTester tester) async {
      prefs = _Prefs();
      accounts = _Accounts();
      pockets = _Pockets();
      tester.view.physicalSize = const Size(1080, 2600);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            onboardingPrefsProvider.overrideWithValue(prefs),
            accountsRepositoryProvider.overrideWithValue(accounts),
            pocketsRepositoryProvider.overrideWithValue(pockets),
            accountsProvider.overrideWith((ref) => const AccountsData([], '0.00')),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => Navigator.push<void>(context, MaterialPageRoute(builder: (_) => const OnboardingScreen(userId: 1))),
                    child: const Text('buka'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('buka'));
      await tester.pumpAndSettle();
    }

    testWidgets('step 1 picks a preset wallet, creates it, then explains the formula and saves the target', (tester) async {
      await pump(tester);
      expect(find.text('Langkah 1 dari 2'), findsOneWidget);
      expect(find.text('Tambah dompet pertamamu'), findsOneWidget);
      for (final p in ['BCA', 'Mandiri', 'Jago', 'GoPay', 'OVO', 'DANA', 'Tunai']) {
        expect(find.text(p), findsWidgets);
      }
      await tester.tap(find.text('GoPay'));
      await tester.pump();
      await tester.enterText(find.byType(TextFormField).at(1), '150000');
      await tester.tap(find.widgetWithText(FilledButton, 'Lanjut'));
      await tester.pumpAndSettle();
      expect(accounts.created, ['GoPay/ewallet/150000']);

      expect(find.text('Langkah 2 dari 2'), findsOneWidget);
      expect(find.text('Kenalan dengan Aman Dipakai'), findsOneWidget);
      expect(find.text('Rp 150.000'), findsNWidgets(2)); // Total Saldo dan Aman Dipakai
      await tester.enterText(find.byType(TextFormField), '500000');
      await tester.tap(find.widgetWithText(FilledButton, 'Mulai Pakai BMKG'));
      await tester.pumpAndSettle();
      expect(pockets.targets, ['500000']);
      expect(prefs.done, {1});
      expect(find.text('buka'), findsOneWidget); // kembali ke layar sebelumnya
    });

    testWidgets('step 1 disables Lanjut until a wallet name is set and Lewati marks onboarding as seen', (tester) async {
      await pump(tester);
      // Figma: Lanjut redup (tidak bisa ditekan) sampai nama dompet terisi.
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Lanjut')).onPressed, isNull);
      expect(accounts.created, isEmpty);
      await tester.tap(find.text('Lewati'));
      await tester.pumpAndSettle();
      expect(prefs.done, {1});
    });

    testWidgets('step 2 can be skipped without a target', (tester) async {
      await pump(tester);
      await tester.tap(find.widgetWithText(BmkgPillChip, 'Tunai'));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Lanjut'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lewati'));
      await tester.pumpAndSettle();
      expect(pockets.targets, isEmpty);
      expect(prefs.done, {1});
    });
  });

  group('AdminInvitesScreen (SCR-11)', () {
    late _Invites repo;

    Future<void> pump(WidgetTester tester, {String role = 'admin', List<Map<String, dynamic>>? rows}) async {
      repo = _Invites([
        for (final j
            in rows ??
                [
                  inviteJson(1, 'rina@kampus.ac.id', 'pending'),
                  inviteJson(2, 'budi@kampus.ac.id', 'accepted'),
                  inviteJson(3, 'sari@kampus.ac.id', 'expired'),
                  inviteJson(4, 'joko@kampus.ac.id', 'revoked'),
                ])
          Invitation.fromJson(j),
      ]);
      tester.view.physicalSize = const Size(1080, 2600);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [authControllerProvider.overrideWith(() => _AdminAuth(role)), adminInvitesRepositoryProvider.overrideWithValue(repo)],
          child: const MaterialApp(home: AdminInvitesScreen()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('lists invitations with status badges and the right actions per status', (tester) async {
      await pump(tester);
      for (final s in ['Menunggu', 'Bergabung', 'Kedaluwarsa', 'Dibatalkan']) {
        expect(find.text(s), findsOneWidget);
      }
      expect(find.text('Kirim Ulang'), findsNWidgets(2)); // menunggu + kedaluwarsa
      expect(find.text('Batalkan'), findsOneWidget); // hanya yang menunggu
    });

    testWidgets('sends an invite by email only (no code) and enables Salin Link', (tester) async {
      await pump(tester, rows: []);
      expect(find.text('Belum ada undangan'), findsOneWidget);
      expect(find.textContaining('Kode'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Kirim Undangan'));
      await tester.pump();
      expect(find.textContaining('Masukkan email yang valid'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField), 'teman@email.com');
      await tester.tap(find.widgetWithText(FilledButton, 'Kirim Undangan'));
      await tester.pump();
      await tester.pump();
      expect(repo.sent, ['teman@email.com']);
      expect(find.text('Undangan dikirim ke teman@email.com.'), findsOneWidget);

      final copied = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await tester.tap(find.bySemanticsLabel('Salin Link'));
      await tester.pump();
      expect(copied, ['https://bmkg.example.id/invite/abc']);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('ALREADY_MEMBER shows inline under the email field', (tester) async {
      await pump(tester, rows: []);
      repo.failWith = const ApiException('Pemilik email ini sudah punya akun aktif di BMKG sehingga tidak perlu diundang lagi.', status: 409, code: 'ALREADY_MEMBER', field: 'email');
      await tester.enterText(find.byType(TextFormField), 'dina@test.bmkg');
      await tester.tap(find.widgetWithText(FilledButton, 'Kirim Undangan'));
      await tester.pumpAndSettle();
      expect(find.textContaining('sudah punya akun aktif'), findsOneWidget);
    });

    testWidgets('Batalkan asks for confirmation in a sheet before revoking', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Batalkan'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Batalkan undangan'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Batalkan Undangan'));
      await tester.pumpAndSettle();
      expect(repo.revoked, [1]);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('a non-admin sees a locked state instead of the screen', (tester) async {
      await pump(tester, role: 'user');
      expect(find.text('Khusus admin'), findsOneWidget);
      expect(find.text('Kirim Undangan'), findsNothing);
    });
  });

  group('SignedInEntry', () {
    Future<void> pumpEntry(WidgetTester tester, {required AccountsData accounts, required bool done}) async {
      tester.view.physicalSize = const Size(1080, 2600);
      addTearDown(tester.view.reset);
      final prefs = _Prefs();
      if (done) prefs.done.add(1);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(FakeAuth.new),
            onboardingPrefsProvider.overrideWithValue(prefs),
            dashboardProvider.overrideWith((ref) => dashboard()),
            pocketsProvider.overrideWith((ref) => pocketsData()),
            accountsProvider.overrideWith((ref) => accounts),
            categoriesProvider.overrideWith((ref) => testCategories),
            ...shellOverrides(),
          ],
          child: const MaterialApp(home: AuthGate()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a new user without an active wallet sees onboarding once', (tester) async {
      await pumpEntry(tester, accounts: const AccountsData([], '0.00'), done: false);
      expect(find.text('Tambah dompet pertamamu'), findsOneWidget);
    });

    testWidgets('a user who already has a wallet goes straight to Beranda', (tester) async {
      await pumpEntry(tester, accounts: AccountsData(testAccounts, '3450000.00'), done: false);
      expect(find.text('Tambah dompet pertamamu'), findsNothing);
    });

    testWidgets('a user who already finished onboarding is not asked again', (tester) async {
      await pumpEntry(tester, accounts: const AccountsData([], '0.00'), done: true);
      expect(find.text('Tambah dompet pertamamu'), findsNothing);
    });
  });
}
