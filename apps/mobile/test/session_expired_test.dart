import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/pockets/pockets_repository.dart';
import 'package:bmkg/features/transactions/transactions_repository.dart';
import 'package:bmkg/main.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

/// Signs in again as whichever user id the test asks for, without the network.
class ReloginAuth extends FakeAuth {
  int nextUserId = 1;

  @override
  Future<void> login(String email, String password) async {
    state = AsyncData(
      AuthState(
        user: AuthUser(id: nextUserId, name: 'Dina Putri', email: email),
      ),
    );
  }
}

void main() {
  late ReloginAuth auth;

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(() => auth = ReloginAuth()),
          dashboardProvider.overrideWith((ref) => dashboard()),
          pocketsProvider.overrideWith((ref) => pocketsData()),
          accountsProvider.overrideWith((ref) => AccountsData(testAccounts, '3450000.00')),
          categoriesProvider.overrideWith((ref) => testCategories),
          ...shellOverrides(),
        ],
        child: const MaterialApp(home: AuthGate()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openFormWith45k(WidgetTester tester) async {
    await tester.tap(find.text('Catat'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('amount-field')), '45000');
    await tester.pump();
    expect(find.text('45.000'), findsOneWidget);
  }

  Future<void> signInAgain(WidgetTester tester) async {
    auth.sessionExpired();
    await tester.pumpAndSettle();
    expect(find.text('Sesi kamu berakhir'), findsOneWidget);
    expect(find.text('45.000'), findsOneWidget); // the form is still underneath

    await tester.tap(find.text('Masuk Lagi'));
    await tester.pumpAndSettle();
    expect(find.text('dina@test.bmkg'), findsOneWidget); // email sebelumnya sudah terisi
    await tester.enterText(find.byType(TextFormField), 'rahasia123');
    await tester.tap(find.widgetWithText(FilledButton, 'Masuk'));
    await tester.pumpAndSettle();
  }

  testWidgets('same user signs in again and returns to the form with its input', (tester) async {
    await pumpApp(tester);
    await openFormWith45k(tester);
    await signInAgain(tester);
    expect(find.text('Catat Transaksi'), findsOneWidget);
    expect(find.text('45.000'), findsOneWidget);
  });

  testWidgets('a different user signing in starts from Beranda, not the previous form', (tester) async {
    await pumpApp(tester);
    await openFormWith45k(tester);
    auth.nextUserId = 2;
    await signInAgain(tester);
    expect(find.text('45.000'), findsNothing);
    expect(find.text('Aman Dipakai'), findsOneWidget);
  });
}
