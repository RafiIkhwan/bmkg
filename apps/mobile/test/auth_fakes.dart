import 'package:bmkg/core/mail_app.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:mocktail/mocktail.dart';

class MockAuthRepository extends Mock implements AuthRepository {}

/// Stand-in for "Buka Aplikasi Email": records calls without touching the native plugin.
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

/// Real invite/reset tokens are 43-character base64url strings.
const validToken = 'AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-AbCdE';
