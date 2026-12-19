import 'package:bmkg/design_system/sheets.dart';
import 'package:bmkg/design_system/theme.dart';
import 'package:bmkg/features/auth/biometric.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class FakeBio implements BiometricService {
  FakeBio(this.on, this.ok);
  bool on;
  bool ok;
  @override
  Future<bool> get enabled async => on;
  @override
  Future<bool> get supported async => true;
  @override
  Future<bool> authenticate() async => ok;
  @override
  Future<void> setEnabled(bool v) async => on = v;
}

void main() {
  testWidgets('biometric success unlocks, failure shows password fallback', (tester) async {
    for (final (ok, text) in [(true, 'Isi'), (false, 'Masuk dengan Kata Sandi')]) {
      await tester.pumpWidget(ProviderScope(overrides: [biometricServiceProvider.overrideWithValue(FakeBio(true, ok))], child: MaterialApp(key: ValueKey(ok), theme: buildBmkgTheme(Brightness.light), home: const BiometricGate(child: Text('Isi')))));
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget);
    }
  });
  testWidgets('dirty sheet blocks pop', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: buildBmkgTheme(Brightness.light), home: const Scaffold(body: DirtyAwareBottomSheet(dirty: true, child: Text('Form')))));
    expect(find.byWidgetPredicate((w) => w is PopScope && !w.canPop), findsOneWidget);
  });
}
