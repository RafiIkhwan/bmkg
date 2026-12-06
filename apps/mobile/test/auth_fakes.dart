import 'package:bmkg/core/mail_app.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:mocktail/mocktail.dart';

class MockAuthRepository extends Mock implements AuthRepository {}

/// Pengganti "Buka Aplikasi Email": mencatat pemanggilan tanpa menyentuh plugin native.
class FakeMailApp implements MailAppLauncher {
  FakeMailApp({this.result = true});
  bool result;
  int opened = 0;

  @override
  Future<bool> open() async {
    opened++;
    return result;
  }
}

/// Token undangan/reset sungguhan berbentuk 43 karakter base64url.
const validToken = 'AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-AbCdE';
