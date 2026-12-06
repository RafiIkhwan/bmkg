import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/auth/change_password_screen.dart';
import 'package:bmkg/features/auth/invite_activation_screen.dart';
import 'package:bmkg/features/auth/login_screen.dart';
import 'package:bmkg/features/auth/reset_password_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import 'auth_fakes.dart';

/// Tombol utama halaman auth: tanpa latar menempel di dasar (jarak 12); saat keyboard muncul naik di atasnya dengan jarak 12,
/// field tidak tertutup, dan isi bisa di-scroll.
void main() {
  late MockAuthRepository repo;
  setUp(() {
    repo = MockAuthRepository();
    when(() => repo.restore()).thenAnswer((_) async => null);
    when(() => repo.verifyInvite(any())).thenAnswer((_) async => const InviteInfo(email: 'rina@kampus.ac.id'));
    when(() => repo.verifyResetToken(any())).thenAnswer((_) async {});
  });

  final cases = <(String, String, Widget)>[
    ('Masuk: Lanjutkan', 'Lanjutkan', const LoginScreen()),
    ('Masuk: kata sandi', 'Masuk', const LoginScreen(initialEmail: 'dina@kampus.ac.id')),
    ('Daftar: Aktifkan Akun', 'Aktifkan Akun', const InviteActivationScreen(token: validToken)),
    ('Atur Sandi: Simpan Kata Sandi', 'Simpan Kata Sandi', const ResetPasswordScreen(token: validToken)),
    ('Ganti Sandi: Simpan Kata Sandi', 'Simpan Kata Sandi', const ChangePasswordScreen()),
  ];

  for (final (name, label, screen) in cases) {
    testWidgets('$name: di dasar tanpa latar, naik di atas keyboard dengan jarak 12, field tetap terlihat', (tester) async {
      tester.view.physicalSize = const Size(1080, 2000); // 360x~667 dp @ 3x
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [authRepositoryProvider.overrideWithValue(repo)],
          child: MaterialApp(home: screen),
        ),
      );
      await tester.pumpAndSettle();
      final screenH = tester.view.physicalSize.height / 3;
      final button = find.widgetWithText(FilledButton, label);
      expect(screenH - tester.getRect(button).bottom, 12);

      // Keyboard 300dp terbuka dan fokus di field pertama: tombol naik di atas keyboard, field tetap di area terlihat.
      tester.view.viewInsets = const FakeViewPadding(bottom: 900);
      await tester.tap(find.byType(TextFormField).last);
      await tester.pumpAndSettle();
      expect(screenH - 300 - tester.getRect(button).bottom, 12);
      final field = tester.getRect(find.byType(TextFormField).last);
      expect(field.bottom, lessThanOrEqualTo(tester.getRect(button).top));
      expect(field.top, greaterThanOrEqualTo(0));
    });
  }

  testWidgets('tombol kembali tetap di TopBar saat isi di-scroll dan lencana tidak melar (Figma TopBar 52, lencana 56)', (tester) async {
    tester.view.physicalSize = const Size(1080, 2000);
    tester.view.devicePixelRatio = 3;
    tester.view.viewInsets = const FakeViewPadding(bottom: 1100);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authRepositoryProvider.overrideWithValue(repo)],
        child: const MaterialApp(home: LoginScreen(initialEmail: 'dina@kampus.ac.id')),
      ),
    );
    await tester.pumpAndSettle();
    final back = find.bySemanticsLabel('Kembali');
    final before = tester.getRect(back);
    expect(before.top, 2); // TopBar 52 berisi tombol 48 (padding 2 atas)
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(tester.getRect(back), before);

    tester.view.resetViewInsets();
    await tester.tap(find.text('Lupa kata sandi?'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(TextFormField)).width, 312); // padding horizontal 24
  });

  testWidgets('layar auth bisa di-scroll saat keyboard menyempitkan layar', (tester) async {
    tester.view.physicalSize = const Size(1080, 2000);
    tester.view.devicePixelRatio = 3;
    tester.view.viewInsets = const FakeViewPadding(bottom: 1100);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authRepositoryProvider.overrideWithValue(repo)],
        child: const MaterialApp(home: InviteActivationScreen(token: validToken)),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final list = find.byType(ListView);
    await tester.drag(list, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable)).first).position.pixels, greaterThan(0));
  });
}
