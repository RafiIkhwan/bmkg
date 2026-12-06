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
import 'design_system/sheets.dart';
import 'design_system/theme.dart';
import 'design_system/theme_transition.dart';
import 'design_system/tokens.dart';
import 'features/accounts/accounts_repository.dart';
import 'features/auth/auth_controller.dart';
import 'features/auth/invite_activation_screen.dart';
import 'features/auth/login_screen.dart';
import 'features/auth/reset_password_screen.dart';
import 'features/home/home_shell.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/settings/daily_nudge.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Muat preferensi perangkat dan sesi tersimpan selagi splash native Android/iOS masih tampil,
  // supaya frame Flutter pertama langsung ke Beranda / Masuk tanpa double splash screen.
  final tokenStore = TokenStore();
  final (privacy, nudge, theme, _) = await (PrivacyPrefs.load(), NudgePrefs.load(), ThemePrefs.load(), tokenStore.preload()).wait;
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
    // Transisi warna ditangani oleh BmkgThemeTransition (Circular Reveal Snapshot) agar tidak
    // pernah melewati frame abu-abu berkontras rendah (~1:1) di tengah interpolasi Color.lerp.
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
/// Gate ini juga menangani Magic Link email (REVAMP-PLAN §4): undangan membuka `Selesaikan Akun`, link reset membuka
/// `Buat Kata Sandi Baru`. Link menunggu di `pendingDeepLinkProvider` (memori) sampai status sesi diketahui dan tetap di
/// sana selama layar tujuan terbuka, jadi `Coba Lagi` saat offline tidak perlu membuka email lagi.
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
    // Link yang sudah menunggu saat gate pertama dibangun (aplikasi dibuka dari link).
    WidgetsBinding.instance.addPostFrameCallback((_) => _handleLink());
  }

  Future<void> _push(Widget screen) => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => screen));

  Future<void> _handleLink() async {
    if (!mounted || _handlingLink) return;
    final link = ref.read(pendingDeepLinkProvider);
    final auth = ref.read(authControllerProvider);
    if (link == null || !auth.hasValue) return; // tunggu sampai status sesi diketahui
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
          unawaited(_handleLink()); // link lain tiba selagi yang ini ditangani
        }
      }
    }
  }

  Future<void> _openInvite(String token, AuthUser? user) async {
    if (user == null) return _push(InviteActivationScreen(token: token));
    // Sudah masuk: bandingkan dulu dengan pemilik undangan, jangan diam-diam berpindah akun.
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

/// Beranda untuk pengguna yang sudah masuk. Pengguna baru (belum punya dompet aktif) mendapat Onboarding 2 Langkah satu
/// kali; Beranda tampil lebih dulu supaya pengguna lama tidak menunggu pemeriksaan ini.
class SignedInEntry extends ConsumerStatefulWidget {
  const SignedInEntry({super.key, required this.user});
  final AuthUser user;

  @override
  ConsumerState<SignedInEntry> createState() => _SignedInEntryState();
}

class _SignedInEntryState extends ConsumerState<SignedInEntry> {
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

/// Tanpa Izin state for signed-in screens (SCR-02, SCR-03, ...): the screen and its input stay underneath.
/// Satu-satunya dialog terpusat di aplikasi (Tier 4 hanya untuk Sesi Berakhir 401). Masuk Lagi langsung ke Step 2A
/// dengan email sebelumnya, jadi pengguna hanya mengetik kata sandi.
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
