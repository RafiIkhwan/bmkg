import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/api.dart';
import 'core/deep_links.dart';
import 'core/privacy.dart';
import 'core/theme_mode.dart';
import 'design_system/cards.dart';
import 'design_system/feedback.dart';
import 'design_system/icons.dart';
import 'design_system/sheets.dart';
import 'design_system/theme.dart';
import 'design_system/theme_transition.dart';
import 'design_system/tokens.dart';
import 'features/accounts/accounts_repository.dart';
import 'features/auth/auth_controller.dart';
import 'features/auth/biometric.dart';
import 'features/auth/invite_activation_screen.dart';
import 'features/auth/login_screen.dart';
import 'features/auth/reset_password_screen.dart';
import 'features/home/home_shell.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/settings/daily_nudge.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Load device preferences and stored session while the native Android/iOS splash is still visible,
  // so the first Flutter frame goes straight to Home / Login without a double splash screen.
  final tokenStore = TokenStore();
  final (privacy, nudge, theme, _, _) = await (PrivacyPrefs.load(), NudgePrefs.load(), ThemePrefs.load(), tokenStore.preload(), precacheNavigationIcons()).wait;
  runApp(
    ProviderScope(
      overrides: [
        privacyPrefsProvider.overrideWithValue(privacy),
        nudgePrefsProvider.overrideWithValue(nudge),
        themePrefsProvider.overrideWithValue(theme),
        tokenStoreProvider.overrideWithValue(tokenStore),
      ],
      child: const BmkgApp(),
    ),
  );
}

class BmkgApp extends ConsumerWidget {
  const BmkgApp({super.key});

  static final ThemeData _lightTheme = buildBmkgTheme(Brightness.light);
  static final ThemeData _darkTheme = buildBmkgTheme(Brightness.dark);

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp(
    title: 'BMKG',
    debugShowCheckedModeBanner: false,
    theme: _lightTheme,
    darkTheme: _darkTheme,
    themeMode: ref.watch(themeModeProvider),
    // Color transitions are handled by BmkgThemeTransition (Circular Reveal Snapshot) so it never
    // flashes a low-contrast gray frame (~1:1) mid Color.lerp interpolation.
    themeAnimationDuration: Duration.zero,
    builder: (context, child) => BmkgThemeTransition(
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: bmkgOverlayStyle(Theme.of(context).brightness),
        child: child ?? const SizedBox.shrink(),
      ),
    ),
    home: const AuthGate(),
  );
}

const _reloginRoute = 'relogin';

/// Signed out -> Login; signed in -> app. Popping back to the root when the user changes means
/// protected screens never stay on top of Login. An expired session instead prompts "Masuk Lagi"
/// over the current screen and returns there after signing in as the same user.
///
/// Also handles email Magic Links: invitations open `Selesaikan Akun`, reset links open
/// `Buat Kata Sandi Baru`. Links wait in `pendingDeepLinkProvider` (in memory) until the session status is known and remain
/// there while the target screen is open, so retrying offline doesn't require reopening the email.
class AuthGate extends ConsumerStatefulWidget {
  const AuthGate({super.key});

  @override
  ConsumerState<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends ConsumerState<AuthGate> {
  bool _handlingLink = false;

  @override
  void initState() {
    super.initState();
    // Link already pending when the gate is first built (app launched from a link).
    WidgetsBinding.instance.addPostFrameCallback((_) => _handleLink());
  }

  Future<void> _push(Widget screen) => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => screen));

  Future<void> _handleLink() async {
    if (!mounted || _handlingLink) return;
    final link = ref.read(pendingDeepLinkProvider);
    final auth = ref.read(authControllerProvider);
    if (link == null || !auth.hasValue) return; // wait until session status is known
    _handlingLink = true;
    try {
      switch (link) {
        case InviteLink(:final token):
          await _openInvite(token, auth.requireValue.user);
        case ResetPasswordLink(:final token):
          await _push(ResetPasswordScreen(token: token));
      }
    } finally {
      _handlingLink = false;
      if (mounted) {
        if (identical(ref.read(pendingDeepLinkProvider), link)) {
          ref.read(pendingDeepLinkProvider.notifier).consume();
        } else {
          unawaited(_handleLink()); // another link arrived while this one was being handled
        }
      }
    }
  }

  Future<void> _openInvite(String token, AuthUser? user) async {
    if (user == null) return _push(InviteActivationScreen(token: token));
    // Already signed in: check the invite owner first instead of silently switching accounts.
    final InviteInfo info;
    try {
      info = await ref.read(authRepositoryProvider).verifyInvite(token);
    } on ApiException catch (e) {
      if (!mounted) return;
      final retry = await showBmkgConfirmSheet(
        context,
        title: e.title ?? 'Undangan belum bisa dibuka',
        message: e.message,
        confirmLabel: e.isRetryable ? 'Coba Lagi' : 'Mengerti',
        cancelLabel: 'Tutup',
      );
      if (retry && e.isRetryable && mounted) return _openInvite(token, ref.read(authControllerProvider).value?.user);
      return;
    }
    if (!mounted) return;
    if (info.email.toLowerCase() == user.email.toLowerCase()) {
      showBmkgToast(context, message: 'Akun ini sudah aktif dan kamu sudah masuk.', tone: BmkgTone.info);
      return;
    }
    final switchAccount = await showBmkgConfirmSheet(
      context,
      title: 'Aktifkan akun lain?',
      message: 'Kamu sedang masuk sebagai ${user.name}, sedangkan undangan ini untuk ${info.email}. Keluar untuk mengaktifkan akun baru?',
      confirmLabel: 'Keluar & Aktifkan',
      cancelLabel: 'Tetap di Akun Ini',
    );
    if (!switchAccount || !mounted) return;
    await ref.read(authControllerProvider.notifier).logout();
    if (mounted) await _push(InviteActivationScreen(token: token));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(pendingDeepLinkProvider, (_, link) {
      if (link != null) _handleLink();
    });
    ref.listen(authControllerProvider, (prev, next) {
      final before = prev?.value;
      final now = next.value;
      final nav = Navigator.of(context);
      if (before?.user?.id != now?.user?.id) {
        nav.popUntil((r) => r.isFirst);
      } else if (now?.user != null && now!.expired && before?.expired != true) {
        showSessionExpiredDialog(context);
      } else if (before?.expired == true && now?.expired == false) {
        nav.popUntil((r) => r.settings.name != _reloginRoute);
      }
      if (prev?.hasValue != true && next.hasValue) WidgetsBinding.instance.addPostFrameCallback((_) => _handleLink());
    });
    final c = context.bmkg;
    return switch (ref.watch(authControllerProvider)) {
      AsyncValue(:final value?) when value.user != null => SignedInEntry(user: value.user!),
      AsyncValue(:final value?) => LoginScreen(notice: value.notice),
      AsyncValue(:final error?) => Scaffold(
        backgroundColor: c.bgCanvas,
        body: SafeArea(
          child: BmkgLoadError(
            title: 'Server tidak terjangkau',
            message: ApiException.from(error).message,
            onRetry: () => ref.invalidate(authControllerProvider),
          ),
        ),
      ),
      _ => const BmkgSplashView(),
    };
  }
}

/// Home for signed-in users. New users (without an active wallet) get the 2-step Onboarding once;
/// Home renders first so returning users don't wait for this check.
class SignedInEntry extends StatelessWidget {
  const SignedInEntry({super.key, required this.user});
  final AuthUser user;

  @override
  // Onboarding lives inside the unlocked child, so it can never appear over the biometric gate.
  Widget build(BuildContext context) => BiometricGate(child: _SignedInHome(user: user));
}

class _SignedInHome extends ConsumerStatefulWidget {
  const _SignedInHome({required this.user});
  final AuthUser user;
  @override
  ConsumerState<_SignedInHome> createState() => _SignedInEntryState();
}

class _SignedInEntryState extends ConsumerState<_SignedInHome> {
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeOnboard());
  }

  void _maybeOnboard() {
    if (_shown || !mounted) return;
    final done = ref.read(onboardingDoneProvider(widget.user.id)).value;
    final accounts = ref.read(accountsProvider).value;
    if (done == null || accounts == null || done || accounts.accounts.any((a) => !a.isArchived)) return;
    _shown = true;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        fullscreenDialog: true,
        settings: const RouteSettings(name: 'onboarding'),
        builder: (_) => OnboardingScreen(userId: widget.user.id),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(accountsProvider, (_, _) => _maybeOnboard());
    ref.listen(onboardingDoneProvider(widget.user.id), (_, _) => _maybeOnboard());
    return const HomeShell();
  }
}

/// Unauthorized state for signed-in screens (SCR-02, SCR-03, ...): the screen and its input stay underneath.
/// The only centered modal dialog in the app (Tier 4 reserved for Session Expired 401). Sign In Again goes straight to Step 2A
/// with the previous email, so the user only types their password.
Future<void> showSessionExpiredDialog(BuildContext context) {
  final email = ProviderScope.containerOf(context).read(authControllerProvider).value?.user?.email;
  return showBmkgSessionExpiredModal(
    context,
    onLogin: () => Navigator.push(
      context,
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: _reloginRoute),
        fullscreenDialog: true,
        builder: (_) => PopScope(
          canPop: false,
          child: LoginScreen(notice: AuthController.expiredNotice, initialEmail: email),
        ),
      ),
    ),
  );
}
