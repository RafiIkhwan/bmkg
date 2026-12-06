import 'package:bmkg/core/api.dart';
import 'package:bmkg/core/mail_app.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/auth/login_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import 'auth_fakes.dart';

void main() {
  late MockAuthRepository repo;
  late FakeMailApp mail;

  setUp(() {
    repo = MockAuthRepository();
    mail = FakeMailApp();
    when(() => repo.restore()).thenAnswer((_) async => null);
  });

  Future<void> pump(WidgetTester tester, {String? notice, String? initialEmail}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authRepositoryProvider.overrideWithValue(repo), mailAppLauncherProvider.overrideWithValue(mail)],
        child: MaterialApp(
          home: LoginScreen(notice: notice, initialEmail: initialEmail),
        ),
      ),
    );
  }

  /// Menutup layar supaya timer hitung mundur tidak tersisa saat test selesai.
  Future<void> dispose(WidgetTester tester) => tester.pumpWidget(const SizedBox());

  Future<void> typeEmailAndContinue(WidgetTester tester, EmailStatus status, {String email = 'dina@kampus.ac.id'}) async {
    when(() => repo.checkEmail(any())).thenAnswer((_) async => status);
    await tester.enterText(find.widgetWithText(TextFormField, 'nama@email.com'), email);
    await tester.tap(find.widgetWithText(FilledButton, 'Lanjutkan'));
    await tester.pumpAndSettle();
  }

  testWidgets('step 1 is email-first with no invite code field and no Masuk/Daftar tabs', (tester) async {
    await pump(tester);
    expect(find.text('Atur uang tanpa ribet'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'nama@email.com'), findsOneWidget);
    expect(find.textContaining('Kode Undangan'), findsNothing);
    expect(find.text('Daftar'), findsNothing);
    expect(find.byType(TextFormField), findsOneWidget);
  });

  testWidgets('validates the email before calling the API', (tester) async {
    await pump(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Lanjutkan'));
    await tester.pump();
    expect(find.textContaining('Masukkan email yang valid'), findsOneWidget);
    verifyNever(() => repo.checkEmail(any()));
  });

  testWidgets('an active email moves to the password step with email chip, eye toggle and Lupa kata sandi?', (tester) async {
    await pump(tester);
    await typeEmailAndContinue(tester, EmailStatus.active);
    expect(find.text('dina@kampus.ac.id'), findsOneWidget);
    expect(find.text('Ubah'), findsOneWidget);
    expect(find.text('Lupa kata sandi?'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Masuk'), findsOneWidget);

    final field = find.widgetWithText(TextFormField, 'Kata sandi kamu');
    expect(tester.widget<EditableText>(find.descendant(of: field, matching: find.byType(EditableText))).obscureText, isTrue);
    await tester.tap(find.bySemanticsLabel('Tampilkan kata sandi'));
    await tester.pump();
    expect(tester.widget<EditableText>(find.descendant(of: field, matching: find.byType(EditableText))).obscureText, isFalse);
  });

  testWidgets('Ubah goes back to the email step keeping nothing sensitive', (tester) async {
    await pump(tester);
    await typeEmailAndContinue(tester, EmailStatus.active);
    await tester.tap(find.text('Ubah'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Lanjutkan'), findsOneWidget);
  });

  testWidgets('wrong password shows a callout with Lupa kata sandi? and keeps the typed email', (tester) async {
    when(() => repo.login(any(), any())).thenThrow(const ApiException('Periksa penulisan email dan huruf besar/kecil kata sandi kamu, lalu coba lagi.', status: 401, code: 'INVALID_CREDENTIALS'));
    await pump(tester);
    await typeEmailAndContinue(tester, EmailStatus.active);
    await tester.enterText(find.widgetWithText(TextFormField, 'Kata sandi kamu'), 'salah123');
    await tester.tap(find.widgetWithText(FilledButton, 'Masuk'));
    await tester.pumpAndSettle();
    expect(find.text('Email atau kata sandi salah'), findsOneWidget);
    expect(find.textContaining('Periksa penulisan email'), findsOneWidget);
    expect(find.text('dina@kampus.ac.id'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Lupa kata sandi?'), findsOneWidget);
    expect(find.text('Periksa huruf besar/kecil kata sandimu.'), findsOneWidget); // galat inline di bawah field
  });

  testWidgets('network failure offers Coba Lagi and retries the same login', (tester) async {
    when(() => repo.login(any(), any())).thenThrow(const ApiException('Server tidak terjangkau.'));
    await pump(tester);
    await typeEmailAndContinue(tester, EmailStatus.active);
    await tester.enterText(find.widgetWithText(TextFormField, 'Kata sandi kamu'), 'rahasia123');
    await tester.tap(find.widgetWithText(FilledButton, 'Masuk'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Coba Lagi'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Coba Lagi'));
    await tester.pumpAndSettle();
    verify(() => repo.login('dina@kampus.ac.id', 'rahasia123')).called(2);
  });

  testWidgets('HTTP 429 locks the main button with a countdown', (tester) async {
    when(() => repo.login(any(), any())).thenThrow(
      const ApiException('Demi keamanan akunmu, tunggu 1 menit sebelum mencoba lagi.', status: 429, code: 'RATE_LIMITED', title: 'Terlalu banyak percobaan', retryAfter: Duration(seconds: 30)),
    );
    await pump(tester);
    await typeEmailAndContinue(tester, EmailStatus.active);
    await tester.enterText(find.widgetWithText(TextFormField, 'Kata sandi kamu'), 'rahasia123');
    await tester.tap(find.widgetWithText(FilledButton, 'Masuk'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Terlalu banyak percobaan'), findsOneWidget);
    expect(find.text('Coba lagi dalam 30d'), findsOneWidget);
    await tester.pump(const Duration(seconds: 31));
    expect(find.widgetWithText(FilledButton, 'Masuk'), findsOneWidget);
    await dispose(tester);
  });

  testWidgets('an invited email shows Cek email kamu with a 60s resend countdown', (tester) async {
    when(() => repo.resendInvite(any())).thenAnswer((_) async {});
    await pump(tester);
    await typeEmailAndContinue(tester, EmailStatus.invited);
    expect(find.text('Cek email kamu'), findsOneWidget);
    expect(find.text('Buka Aplikasi Email'), findsOneWidget);
    expect(find.text('Kirim Ulang Link (60 dtk)'), findsOneWidget);

    await tester.tap(find.text('Buka Aplikasi Email'));
    await tester.pump();
    expect(mail.opened, 1);

    await tester.pump(const Duration(seconds: 61));
    expect(find.text('Kirim Ulang Link'), findsOneWidget);
    await tester.tap(find.text('Kirim Ulang Link'));
    await tester.pump();
    await tester.pump();
    verify(() => repo.resendInvite('dina@kampus.ac.id')).called(1);
    expect(find.text('Kirim Ulang Link (60 dtk)'), findsOneWidget); // hitung mundur dimulai lagi
    await dispose(tester);
    await tester.pump(const Duration(seconds: 6)); // toast otomatis tertutup
  });

  testWidgets('no email app on the device shows a friendly toast instead of failing silently', (tester) async {
    mail.result = false;
    await pump(tester);
    await typeEmailAndContinue(tester, EmailStatus.invited);
    await tester.tap(find.text('Buka Aplikasi Email'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Aplikasi email tidak ditemukan'), findsOneWidget);
    await dispose(tester);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('an email that was never invited gets a warning callout, inline Lanjutkan and Ganti Email', (tester) async {
    await pump(tester);
    await typeEmailAndContinue(tester, EmailStatus.notInvited, email: 'asing@email.com');
    expect(find.text('Email belum diundang'), findsOneWidget);
    expect(find.textContaining('khusus kalangan undangan'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Ganti Email'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Lanjutkan'), findsOneWidget);
  });

  testWidgets('forgot password: confirm email, send link, then Cek email kamu', (tester) async {
    when(() => repo.forgotPassword(any())).thenAnswer((_) async {});
    await pump(tester);
    await typeEmailAndContinue(tester, EmailStatus.active);
    await tester.tap(find.text('Lupa kata sandi?'));
    await tester.pumpAndSettle();
    expect(find.text('dina@kampus.ac.id'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Kirim Link Reset'));
    await tester.pumpAndSettle();
    verify(() => repo.forgotPassword('dina@kampus.ac.id')).called(1);
    expect(find.text('Cek email kamu'), findsOneWidget);
    expect(find.textContaining('berlaku 30 menit'), findsOneWidget);
    await dispose(tester);
  });

  testWidgets('session-expired notice is shown and the known email skips straight to the password', (tester) async {
    await pump(tester, notice: 'Sesi kamu berakhir. Masuk lagi untuk melanjutkan.', initialEmail: 'dina@test.bmkg');
    expect(find.text('Sesi berakhir'), findsOneWidget);
    expect(find.text('dina@test.bmkg'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Kata sandi kamu'), findsOneWidget);
  });
}
