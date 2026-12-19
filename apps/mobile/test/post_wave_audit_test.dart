import 'dart:async';

import 'package:bmkg/core/api.dart';
import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/design_system/sheets.dart';
import 'package:bmkg/design_system/theme.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/accounts/accounts_screen.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/auth/biometric.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

class _AuthRepo extends AuthRepository {
  _AuthRepo() : super(Dio(), TokenStore());
  static const user = AuthUser(id: 1, name: 'Dina', email: 'dina@test.bmkg');
  @override
  Future<AuthUser?> restore() async => user;
  @override
  AuthUser? readCachedUser() => null;
  @override
  bool get hasPreloadedEmptySession => false;
  @override
  Future<AuthUser> login(String email, String password) async => user;
  @override
  Future<void> logout() async {}
}

/// Logout whose network call the test holds open.
class _HeldLogoutRepo extends _AuthRepo {
  final hold = Completer<void>();
  @override
  Future<void> logout() => hold.future;
}

class _HangingBiometric extends FakeBiometric {
  @override
  Future<bool> get enabled => Completer<bool>().future;
}

class _AccountsRepo extends AccountsRepository {
  _AccountsRepo() : super(Dio());
  final adjustments = <(int, String)>[];
  @override
  Future<void> adjustBalance(int id, String balance) async => adjustments.add((id, balance));
}

void main() {
  group('biometric gate (audit)', () {
    Future<ProviderContainer> pumpGate(WidgetTester tester, BiometricService bio, {Key? key}) async {
      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          key: key,
          overrides: [biometricServiceProvider.overrideWithValue(bio), authRepositoryProvider.overrideWithValue(_AuthRepo())],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return MaterialApp(theme: buildBmkgTheme(Brightness.light), home: const BiometricGate(child: Text('Isi aplikasi')));
            },
          ),
        ),
      );
      return container;
    }

    testWidgets('password fallback does not loop: explicit sign-in unlocks this session, a fresh launch gates again', (tester) async {
      final bio = FakeBiometric(on: true, ok: false);
      final container = await pumpGate(tester, bio);
      await tester.pumpAndSettle();
      expect(find.text('BMKG terkunci'), findsOneWidget);
      await tester.tap(find.text('Masuk dengan Kata Sandi'));
      await tester.pumpAndSettle();
      expect(container.read(authControllerProvider).value?.user, isNull);
      await container.read(authControllerProvider.notifier).login('dina@test.bmkg', 'rahasia123');
      await tester.pumpAndSettle();
      expect(find.text('Isi aplikasi'), findsOneWidget);
      expect(bio.on, isTrue); // the setting itself stays on
      expect(bio.authenticateCalls, 1); // only the first locked launch asked; the login did not re-prompt

      // Fresh process: a new scope starts locked again.
      await pumpGate(tester, bio, key: const ValueKey('fresh-launch'));
      await tester.pumpAndSettle();
      expect(find.text('BMKG terkunci'), findsOneWidget);
    });

    testWidgets('a gate mounted after a password login never calls the sensor at all', (tester) async {
      // The real flow: password login first, then the home shell mounts the gate. initState used
      // to run the check unconditionally, so the prompt appeared right after the login.
      final bio = FakeBiometric(on: true, ok: false);
      final container = ProviderContainer(overrides: [biometricServiceProvider.overrideWithValue(bio), authRepositoryProvider.overrideWithValue(_AuthRepo())]);
      addTearDown(container.dispose);
      await container.read(authControllerProvider.notifier).login('dina@test.bmkg', 'rahasia123');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(theme: buildBmkgTheme(Brightness.light), home: const BiometricGate(child: Text('Isi aplikasi'))),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Isi aplikasi'), findsOneWidget);
      expect(bio.authenticateCalls, 0);
    });

    testWidgets('signing out after a password login never prompts, even while logout is in flight', (tester) async {
      // The real flow: password login, the shell mounts the gate unlocked, then logout whose
      // network call hangs. Re-locking the session first made the still-mounted gate ask for a
      // fingerprint in the middle of signing out.
      final bio = FakeBiometric(on: true, ok: false);
      final repo = _HeldLogoutRepo();
      final container = ProviderContainer(overrides: [biometricServiceProvider.overrideWithValue(bio), authRepositoryProvider.overrideWithValue(repo)]);
      addTearDown(container.dispose);
      await container.read(authControllerProvider.notifier).login('dina@test.bmkg', 'rahasia123');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildBmkgTheme(Brightness.light),
            // The same routing as main(): no user, no gate.
            home: Consumer(
              builder: (context, ref, _) => ref.watch(authControllerProvider).value?.user == null ? const Text('Layar masuk') : const BiometricGate(child: Text('Isi aplikasi')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Isi aplikasi'), findsOneWidget);
      expect(bio.authenticateCalls, 0);

      final signingOut = container.read(authControllerProvider.notifier).logout();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(bio.authenticateCalls, 0, reason: 'logout in flight');
      expect(find.text('Isi aplikasi'), findsOneWidget);

      repo.hold.complete();
      await signingOut;
      await tester.pumpAndSettle();
      expect(find.text('Layar masuk'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(bio.authenticateCalls, 0);
    });

    testWidgets('a fresh launch with biometrics on asks the sensor exactly once', (tester) async {
      final bio = FakeBiometric(on: true, ok: true);
      await pumpGate(tester, bio);
      await tester.pumpAndSettle();
      expect(find.text('Isi aplikasi'), findsOneWidget);
      expect(bio.authenticateCalls, 1);
    });

    testWidgets('secure-storage error lands on the locked screen, not a spinner', (tester) async {
      await pumpGate(tester, FakeBiometric(on: true, failEnabled: true));
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.textContaining('tidak bisa dibaca'), findsOneWidget);
      expect(find.text('Masuk dengan Kata Sandi'), findsOneWidget);
    });

    testWidgets('a hanging enabled read times out to the locked screen', (tester) async {
      await pumpGate(tester, _HangingBiometric());
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('BMKG terkunci'), findsOneWidget);
      expect(find.text('Masuk dengan Kata Sandi'), findsOneWidget);
    });
  });

  group('dirty form sheet (audit)', () {
    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildBmkgTheme(Brightness.light),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showBmkgFormSheet<void>(ctx, builder: (_, dirty) => _TinyForm(dirtyState: dirty)),
                  child: const Text('Buka'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Buka'));
      await tester.pumpAndSettle();
    }

    testWidgets('clean sheet still drags away', (tester) async {
      await open(tester);
      await tester.fling(find.text('Form kecil'), const Offset(0, 500), 1500);
      await tester.pumpAndSettle();
      expect(find.text('Form kecil'), findsNothing);
    });

    testWidgets('dirty sheet: drag and barrier cannot discard, back and close ask first', (tester) async {
      await open(tester);
      await tester.enterText(find.byType(TextField), 'berubah');
      await tester.pumpAndSettle();

      await tester.fling(find.text('Form kecil'), const Offset(0, 500), 1500);
      await tester.pumpAndSettle();
      expect(find.text('Form kecil'), findsOneWidget, reason: 'drag must not discard a dirty form');

      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(find.text('Form kecil'), findsOneWidget, reason: 'barrier must not discard a dirty form');

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Buang perubahan?'), findsOneWidget);
      await tester.tap(find.text('Lanjut Edit'));
      await tester.pumpAndSettle();
      expect(find.text('Form kecil'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Tutup'));
      await tester.pumpAndSettle();
      expect(find.text('Buang perubahan?'), findsOneWidget);
      await tester.tap(find.text('Buang'));
      await tester.pumpAndSettle();
      expect(find.text('Form kecil'), findsNothing);
    });
  });

  group('edit saldo (audit)', () {
    late _AccountsRepo repo;
    Future<void> pump(WidgetTester tester, String balance) async {
      repo = _AccountsRepo();
      tester.view.physicalSize = const Size(1080, 2400);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            privacyPrefsProvider.overrideWithValue(PrivacyPrefs()),
            accountsRepositoryProvider.overrideWithValue(repo),
            accountsProvider.overrideWith((ref) => AccountsData([account(1, 'BCA', 'bank', balance)], balance)),
            categoriesProvider.overrideWith((ref) => testCategories),
          ],
          child: const MaterialApp(home: AccountsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('BCA'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit Saldo'));
      await tester.pumpAndSettle();
    }

    testWidgets('empty input is an error, never a silent Rp 0; explicit 0 works', (tester) async {
      await pump(tester, '3000000.00');
      await tester.enterText(find.byType(TextFormField), '');
      await tester.tap(find.text('Simpan Saldo'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Saldo wajib diisi'), findsOneWidget);
      expect(repo.adjustments, isEmpty);
      await tester.enterText(find.byType(TextFormField), '0');
      await tester.tap(find.text('Simpan Saldo'));
      await tester.pumpAndSettle();
      expect(repo.adjustments, [(1, '0')]);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('stored cents are shown and kept when untouched', (tester) async {
      await pump(tester, '150000.50');
      expect(find.textContaining('Saldo tercatat Rp 150.000,50'), findsOneWidget);
      await tester.tap(find.text('Simpan Saldo'));
      await tester.pumpAndSettle();
      expect(repo.adjustments, [(1, '150000.50')]);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('a stored 0.50 can be zeroed explicitly', (tester) async {
      await pump(tester, '0.50');
      expect(find.textContaining('Saldo tercatat Rp 0,50'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '');
      await tester.enterText(find.byType(TextFormField), '0');
      await tester.tap(find.text('Simpan Saldo'));
      await tester.pumpAndSettle();
      expect(repo.adjustments, [(1, '0')]);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('a negative stored balance is shown as-is and must be corrected explicitly', (tester) async {
      await pump(tester, '-50000.00');
      expect(find.textContaining('Saldo tercatat -Rp 50.000'), findsOneWidget);
      await tester.tap(find.text('Simpan Saldo'));
      await tester.pumpAndSettle();
      expect(repo.adjustments, isEmpty);
      await tester.enterText(find.byType(TextFormField), '100000');
      await tester.tap(find.text('Simpan Saldo'));
      await tester.pumpAndSettle();
      expect(repo.adjustments, [(1, '100000')]);
      await tester.pump(const Duration(seconds: 6));
    });
  });
}

class _TinyForm extends StatefulWidget {
  const _TinyForm({required this.dirtyState});
  final SheetDirtyState dirtyState;
  @override
  State<_TinyForm> createState() => _TinyFormState();
}

class _TinyFormState extends State<_TinyForm> {
  final _text = TextEditingController();
  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DirtyAwareBottomSheet(
    dirty: _text.text.isNotEmpty,
    state: widget.dirtyState,
    child: BmkgSheetBody(title: 'Form kecil', children: [TextField(controller: _text), const SizedBox(height: 60)]),
  );
}
