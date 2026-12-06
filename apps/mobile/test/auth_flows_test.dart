import 'dart:async';

import 'package:bmkg/core/api.dart';
import 'package:bmkg/core/deep_links.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/auth/invite_activation_screen.dart';
import 'package:bmkg/features/auth/reset_password_screen.dart';
import 'package:bmkg/features/pockets/pockets_repository.dart';
import 'package:bmkg/features/transactions/transactions_repository.dart';
import 'package:bmkg/main.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import 'auth_fakes.dart';
import 'fixtures.dart';

class FakeLinks implements DeepLinkSource {
  FakeLinks([this.first]);
  final Uri? first;
  final controller = StreamController<Uri>.broadcast();

  @override
  Future<Uri?> initial() async => first;

  @override
  Stream<Uri> get stream => controller.stream;
}

void main() {
  late MockAuthRepository repo;

  setUp(() {
    repo = MockAuthRepository();
    when(() => repo.restore()).thenAnswer((_) async => null);
  });

  Future<void> pumpScreen(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(home: screen),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('InviteActivationScreen (SCR-01 step 2B)', () {
    testWidgets('shows who invited, locks the email and activates with name + password', (tester) async {
      when(() => repo.verifyInvite(validToken)).thenAnswer((_) async => const InviteInfo(email: 'rina@kampus.ac.id', invitedByName: 'Dina'));
      when(() => repo.acceptInvite(token: validToken, name: 'Rina', password: 'rahasia123')).thenAnswer((_) async => const AuthUser(id: 7, name: 'Rina', email: 'rina@kampus.ac.id'));
      await pumpScreen(tester, const InviteActivationScreen(token: validToken));

      expect(find.text('Diundang oleh Dina'), findsOneWidget);
      expect(find.text('rina@kampus.ac.id'), findsOneWidget);
      expect(find.textContaining('Kode'), findsNothing);

      await tester.enterText(find.widgetWithText(TextFormField, 'Nama panggilan kamu'), 'Rina');
      await tester.enterText(find.widgetWithText(TextFormField, 'Buat kata sandi'), 'pendek');
      await tester.tap(find.widgetWithText(FilledButton, 'Aktifkan Akun'));
      await tester.pump();
      expect(find.text('Kata sandi minimal 8 karakter.'), findsOneWidget);
      verifyNever(
        () => repo.acceptInvite(
          token: any(named: 'token'),
          name: any(named: 'name'),
          password: any(named: 'password'),
        ),
      );

      await tester.enterText(find.byType(TextFormField).at(2), 'rahasia123');
      await tester.tap(find.widgetWithText(FilledButton, 'Aktifkan Akun'));
      await tester.pumpAndSettle();
      verify(() => repo.acceptInvite(token: validToken, name: 'Rina', password: 'rahasia123')).called(1);
    });

    testWidgets('an expired invite is a full-state info with Kembali', (tester) async {
      when(() => repo.verifyInvite(any())).thenThrow(
        const ApiException('Undangan berlaku 7 hari dan sudah habis masa berlakunya. Minta admin kirim ulang undangan.', status: 410, code: 'INVITE_EXPIRED', title: 'Link undangan kedaluwarsa'),
      );
      await pumpScreen(tester, const InviteActivationScreen(token: validToken));
      expect(find.text('Link undangan kedaluwarsa'), findsOneWidget);
      expect(find.textContaining('Minta admin kirim ulang'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Kembali'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
    });

    testWidgets('an already used invite offers Masuk Sekarang', (tester) async {
      when(() => repo.verifyInvite(any()))
          .thenThrow(const ApiException('Undangan ini sudah pernah dipakai. Silakan langsung masuk.', status: 409, code: 'INVITE_ALREADY_USED', title: 'Akun sudah aktif'));
      await pumpScreen(tester, const InviteActivationScreen(token: validToken));
      expect(find.text('Akun sudah aktif'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Masuk Sekarang'), findsOneWidget);
    });

    testWidgets('offline keeps the token and retries with Coba Lagi', (tester) async {
      var calls = 0;
      when(() => repo.verifyInvite(any())).thenAnswer((_) async {
        if (++calls == 1) throw const ApiException('Pastikan Wi-Fi atau data seluler aktif.', code: 'OFFLINE', title: 'Tidak ada koneksi internet');
        return const InviteInfo(email: 'rina@kampus.ac.id');
      });
      await pumpScreen(tester, const InviteActivationScreen(token: validToken));
      expect(find.text('Tidak ada koneksi internet'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Coba Lagi'));
      await tester.pumpAndSettle();
      verify(() => repo.verifyInvite(validToken)).called(2);
      expect(find.text('Selesaikan akunmu'), findsOneWidget);
    });

    testWidgets('the password requirement flips when 8 characters are reached', (tester) async {
      when(() => repo.verifyInvite(any())).thenAnswer((_) async => const InviteInfo(email: 'rina@kampus.ac.id'));
      await pumpScreen(tester, const InviteActivationScreen(token: validToken));
      expect(find.bySemanticsLabel('Minimal 8 karakter, belum terpenuhi'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextFormField, 'Buat kata sandi'), 'rahasia123');
      await tester.pump();
      expect(find.bySemanticsLabel('Minimal 8 karakter, terpenuhi'), findsOneWidget);
    });
  });

  group('ResetPasswordScreen (SCR-01C)', () {
    testWidgets('requires matching passwords, then saves and signs in with a fresh session', (tester) async {
      when(() => repo.verifyResetToken(any())).thenAnswer((_) async {});
      when(() => repo.resetPassword(token: validToken, newPassword: 'barubaru1')).thenAnswer((_) async => const AuthUser(id: 1, name: 'Dina', email: 'dina@test.bmkg'));
      await pumpScreen(tester, const ResetPasswordScreen(token: validToken));
      expect(find.text('Buat kata sandi baru'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField).at(0), 'barubaru1');
      await tester.enterText(find.byType(TextFormField).at(1), 'beda12345');
      await tester.tap(find.widgetWithText(FilledButton, 'Simpan Kata Sandi'));
      await tester.pump();
      expect(find.textContaining('belum sama'), findsOneWidget);
      verifyNever(
        () => repo.resetPassword(
          token: any(named: 'token'),
          newPassword: any(named: 'newPassword'),
        ),
      );

      await tester.enterText(find.byType(TextFormField).at(1), 'barubaru1');
      await tester.tap(find.widgetWithText(FilledButton, 'Simpan Kata Sandi'));
      await tester.pump();
      await tester.pump();
      verify(() => repo.resetPassword(token: validToken, newPassword: 'barubaru1')).called(1);
      expect(find.text('Kata sandi diperbarui. Perangkat lain sudah dikeluarkan.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('both fields have an eye toggle', (tester) async {
      when(() => repo.verifyResetToken(any())).thenAnswer((_) async {});
      await pumpScreen(tester, const ResetPasswordScreen(token: validToken));
      expect(find.bySemanticsLabel('Tampilkan kata sandi'), findsNWidgets(2));
    });

    testWidgets('an expired link says so and offers Kirim Link Baru when signed out', (tester) async {
      when(() => repo.verifyResetToken(any()))
          .thenThrow(const ApiException('Link reset kata sandi hanya berlaku 30 menit.', status: 410, code: 'RESET_TOKEN_EXPIRED', title: 'Link reset kedaluwarsa'));
      await pumpScreen(tester, const ResetPasswordScreen(token: validToken));
      expect(find.text('Link reset kedaluwarsa'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Kirim Link Baru'), findsOneWidget);
    });
  });

  group('AuthGate deep links', () {
    Future<void> pumpGate(WidgetTester tester, Uri link, {bool signedIn = false}) async {
      tester.view.physicalSize = const Size(1080, 2400);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(repo),
            deepLinkSourceProvider.overrideWithValue(FakeLinks(link)),
            if (signedIn) ...[
              authControllerProvider.overrideWith(FakeAuth.new),
              dashboardProvider.overrideWith((ref) => dashboard()),
              pocketsProvider.overrideWith((ref) => pocketsData()),
              accountsProvider.overrideWith((ref) => AccountsData(testAccounts, '3450000.00')),
              categoriesProvider.overrideWith((ref) => testCategories),
              ...shellOverrides(),
            ],
          ],
          child: const MaterialApp(home: AuthGate()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('an invite link opens Selesaikan Akun for a signed-out user', (tester) async {
      when(() => repo.verifyInvite(validToken)).thenAnswer((_) async => const InviteInfo(email: 'rina@kampus.ac.id', invitedByName: 'Dina'));
      await pumpGate(tester, Uri.parse('bmkg://invite/$validToken'));
      expect(find.text('Selesaikan akunmu'), findsOneWidget);
    });

    testWidgets('a reset link opens Buat kata sandi baru', (tester) async {
      when(() => repo.verifyResetToken(any())).thenAnswer((_) async {});
      await pumpGate(tester, Uri.parse('https://bmkg.example.id/reset-password/$validToken'));
      expect(find.text('Buat kata sandi baru'), findsOneWidget);
    });

    testWidgets('a link with a malformed token is ignored', (tester) async {
      await pumpGate(tester, Uri.parse('bmkg://invite/bukan-token'));
      expect(find.text('Atur uang tanpa ribet'), findsOneWidget);
    });

    testWidgets('signed in as someone else: confirms before switching accounts', (tester) async {
      when(() => repo.verifyInvite(validToken)).thenAnswer((_) async => const InviteInfo(email: 'rina@kampus.ac.id'));
      when(() => repo.logout()).thenAnswer((_) async {});
      await pumpGate(tester, Uri.parse('bmkg://invite/$validToken'), signedIn: true);
      expect(find.textContaining('Kamu sedang masuk sebagai Dina Putri, sedangkan undangan ini untuk rina@kampus.ac.id'), findsOneWidget);
      await tester.tap(find.text('Tetap di Akun Ini'));
      await tester.pumpAndSettle();
      verifyNever(() => repo.logout());
      expect(find.text('Selesaikan akunmu'), findsNothing);
    });
  });
}
