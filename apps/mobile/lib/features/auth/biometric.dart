import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';

import '../../design_system/buttons.dart';
import 'auth_controller.dart';

abstract class BiometricService {
  Future<bool> get enabled;
  Future<bool> get supported;
  Future<bool> authenticate();
  Future<void> setEnabled(bool value);
}

class LocalBiometricService implements BiometricService {
  LocalBiometricService({LocalAuthentication? auth, FlutterSecureStorage? storage})
    : _auth = auth ?? LocalAuthentication(),
      _storage = storage ?? const FlutterSecureStorage();
  final LocalAuthentication _auth;
  final FlutterSecureStorage _storage;
  static const _key = 'biometric_enabled';
  @override
  Future<bool> get enabled async => await _storage.read(key: _key) == 'true';
  @override
  Future<bool> get supported async => await _auth.isDeviceSupported() && await _auth.canCheckBiometrics;
  @override
  Future<bool> authenticate() async {
    try {
      return await _auth.authenticate(localizedReason: 'Buka BMKG dengan biometrik');
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> setEnabled(bool value) => _storage.write(key: _key, value: '$value');
}

final biometricServiceProvider = Provider<BiometricService>((_) => LocalBiometricService());
final biometricEnabledProvider = FutureProvider<bool>((ref) => ref.watch(biometricServiceProvider).enabled);

class BiometricGate extends ConsumerStatefulWidget {
  const BiometricGate({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<BiometricGate> createState() => _BiometricGateState();
}

class _BiometricGateState extends ConsumerState<BiometricGate> {
  bool? _unlocked;
  String? _error;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    // An explicit password sign-in this session already proved who this is: never even ask the
    // sensor. build() alone was not enough, because initState ran _check() unconditionally and
    // the prompt appeared right after the password login.
    if (!ref.read(sessionUnlockedProvider)) _check();
  }

  Future<void> _check() async {
    if (_checking || ref.read(sessionUnlockedProvider)) return;
    _checking = true;
    final s = ref.read(biometricServiceProvider);
    try {
      // A secure-storage error or hang must land on the locked screen (retry + password),
      // never on a spinner forever and never silently open.
      final enabled = await s.enabled.timeout(const Duration(seconds: 3));
      // Gone, or unlocked by a password sign-in, while storage was being read: never ask the sensor.
      if (!mounted || ref.read(sessionUnlockedProvider)) return;
      final ok = !enabled || await s.authenticate();
      if (mounted) {
        setState(() {
          _unlocked = ok;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _unlocked = false;
          _error = 'Pengaturan biometrik tidak bisa dibaca. Coba lagi, atau masuk dengan kata sandi.';
        });
      }
    } finally {
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // If the session locks again while this gate stays mounted, run the check that was skipped
    // at initState instead of sitting on the spinner -- but only for someone still signed in.
    // Signing out also re-locks the session, and that must never prompt for a fingerprint.
    ref.listen(sessionUnlockedProvider, (_, unlocked) {
      if (unlocked || _unlocked != null) return;
      final auth = ref.read(authControllerProvider);
      if (auth.hasValue && auth.value!.user == null) return;
      _check();
    });
    if (ref.watch(sessionUnlockedProvider)) return widget.child;
    if (_unlocked == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_unlocked!) return widget.child;
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('BMKG terkunci'),
              if (_error != null) ...[const SizedBox(height: 8), Text(_error!, textAlign: TextAlign.center)],
              const SizedBox(height: 16),
              BmkgButton(label: 'Buka dengan Biometrik', onPressed: _check),
              const SizedBox(height: 8),
              BmkgButton(label: 'Masuk dengan Kata Sandi', variant: BmkgButtonVariant.secondary, onPressed: () => ref.read(authControllerProvider.notifier).logout()),
            ],
          ),
        ),
      ),
    );
  }
}
