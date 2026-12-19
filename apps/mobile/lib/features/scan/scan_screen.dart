import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/calendar.dart';
import '../../core/money.dart';
import '../../core/privacy.dart';
import '../../design_system/buttons.dart';
import '../../design_system/cards.dart';
import '../../design_system/feedback.dart';
import '../../design_system/icons.dart';
import '../../design_system/navigation.dart';
import '../../design_system/theme.dart';
import '../../design_system/tokens.dart';
import '../accounts/accounts_repository.dart';
import '../inbox/inbox_repository.dart';
import '../inbox/inbox_screen.dart';
import '../transactions/transactions_repository.dart' show dashboardProvider;
import 'compression.dart';
import 'ocr_engine.dart';
import 'receipt_guess.dart';
import 'scan_services.dart';

/// What the caller should do after SCR-04 closes. A successful upload replaces this screen with
/// Inbox Review instead of returning.
enum ScanResult { manual }

Future<ScanResult?> openScanScreen(BuildContext context) => Navigator.push<ScanResult>(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => const ScanScreen()));

enum _Stage { starting, viewfinder, noCamera, noPermission, processing, preview, error }

/// Staged loading (FR-007, Figma 2 steps): read text (including on-device compression), then save & analyze on the server.
const _steps = ['Membaca teks nota…', 'Menyimpan & menganalisis…'];

class _Failure {
  const _Failure(this.title, this.message, {this.retryUpload = false, this.storageFull = false});
  final String title;
  final String message;

  /// Network trouble: the same photo can be sent again.
  final bool retryUpload;

  /// HTTP 507: offer sending the text without the photo.
  final bool storageFull;
}

/// SCR-04 · Scan Nota: viewfinder with a receipt guide frame, torch, gallery, on-device OCR, an Instant Local
/// Preview (what the phone read) and compression to <= 500 KB, then upload to Inbox Review. There is no
/// "Simpan Langsung": every scan goes through Inbox Review (bmkg-platform-ocr-boundaries rule 3).
class ScanScreen extends ConsumerStatefulWidget {
  const ScanScreen({super.key});

  @override
  ConsumerState<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends ConsumerState<ScanScreen> {
  late final ScanServices _services = ref.read(scanServicesProvider);
  late final AppLifecycleListener _lifecycle;
  ReceiptCamera? _camera;
  _Stage _stage = _Stage.starting;
  bool _galleryDenied = false;
  bool _permanent = false;
  bool _capturing = false;
  bool _torch = false;
  int _step = 0;
  String _text = '';
  ReceiptGuess _guess = const ReceiptGuess();
  Uint8List? _photo;
  _Failure? _failure;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      // The camera is released in the background; coming back (maybe from the OS settings) retries it.
      onInactive: () {
        if (_stage == _Stage.viewfinder) _closeCamera();
      },
      onResume: () {
        if (_stage == _Stage.viewfinder || (_stage == _Stage.noPermission && !_galleryDenied)) _startCamera();
      },
    );
    _startCamera();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _closeCamera();
    super.dispose();
  }

  void _closeCamera() {
    final c = _camera;
    _camera = null;
    _torch = false;
    c?.dispose();
  }

  Future<void> _startCamera() async {
    _closeCamera();
    final camera = _services.createCamera();
    _camera = camera;
    if (_stage != _Stage.starting) setState(() => _stage = _Stage.starting);
    // Every await below re-checks that this camera is still the current one: a restart (resume,
    // Foto Ulang) or a gallery pick may have replaced or closed it meanwhile.
    try {
      await camera.initialize();
      if (!mounted || _camera != camera) return;
      setState(() => _stage = _Stage.viewfinder);
    } on ScanPermissionDenied catch (e) {
      if (!mounted || _camera != camera) return;
      _closeCamera();
      setState(() {
        _stage = _Stage.noPermission;
        _galleryDenied = false;
        _permanent = e.permanent;
      });
    } catch (_) {
      if (!mounted || _camera != camera) return;
      _closeCamera();
      setState(() => _stage = _Stage.noCamera);
    }
  }

  Future<void> _toggleTorch() async {
    final camera = _camera;
    if (camera == null) return;
    final on = await camera.setTorch(!_torch);
    if (mounted && _camera == camera) setState(() => _torch = on);
  }

  Future<void> _capture() async {
    final camera = _camera;
    if (camera == null || _capturing) return;
    setState(() => _capturing = true);
    try {
      final path = await camera.takePicture();
      if (mounted) await _process(path);
    } catch (_) {
      if (mounted) _fail(const _Failure('Gagal mengambil foto', 'Kamera tidak merespons. Coba foto ulang atau pilih dari galeri.'));
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _pickGallery() async {
    try {
      final path = await _services.pickFromGallery();
      if (path != null && mounted) await _process(path);
    } on ScanPermissionDenied catch (e) {
      if (!mounted) return;
      _closeCamera();
      setState(() {
        _stage = _Stage.noPermission;
        _galleryDenied = true;
        _permanent = e.permanent;
      });
    } catch (_) {
      if (mounted) _fail(const _Failure('Gagal membuka galeri', 'Foto tidak bisa dibuka. Coba pilih foto lain atau foto ulang.'));
    }
  }

  Future<void> _process(String path) async {
    _closeCamera();
    setState(() {
      _stage = _Stage.processing;
      _step = 0;
      _photo = null;
      _failure = null;
    });
    try {
      _text = await _services.recognizeText(path);
    } on OcrFailure catch (e) {
      debugPrint('Receipt OCR failed: ${e.code}');
      return _fail(const _Failure('Gagal membaca nota', 'Teks struk tidak bisa dibaca di perangkat ini. Foto ulang, atau catat manual.'));
    } catch (_) {
      return _fail(const _Failure('Gagal membaca nota', 'Teks struk tidak bisa dibaca di perangkat ini. Foto ulang, atau catat manual.'));
    }
    if (!mounted) return;
    if (_text.trim().isEmpty) {
      // No text at all: a preview with nothing read helps nobody, and compressing/uploading it
      // would only create an empty Inbox candidate. Foto Ulang / Input Manual are the recovery.
      return _fail(const _Failure('Teks struk tidak terbaca', 'Tidak ada teks yang terbaca dari foto ini. Foto ulang lebih dekat dengan cahaya cukup, atau catat manual.'));
    }
    try {
      final photo = await _services.compress(path);
      if (!mounted) return;
      setState(() {
        _photo = photo;
        _guess = guessReceipt(_text);
        _stage = _Stage.preview;
      });
    } catch (_) {
      _fail(const _Failure('Foto terlalu besar', 'Foto tidak bisa dikompres di bawah 500 KB. Foto ulang dengan jarak lebih dekat ke struk.'));
    }
  }

  void _fail(_Failure f) {
    if (!mounted) return;
    setState(() {
      _failure = f;
      _stage = _Stage.error;
    });
  }

  Future<void> _upload({bool withPhoto = true}) async {
    setState(() {
      _stage = _Stage.processing;
      _step = 1;
      _failure = null;
    });
    try {
      await ref.read(inboxRepositoryProvider).uploadReceipt(text: _text, image: withPhoto ? _photo : null);
      ref.invalidate(dashboardProvider); // Home badge
      if (!mounted) return;
      await Navigator.pushReplacement(context, MaterialPageRoute<void>(builder: (_) => const InboxScreen(notice: 'Struk masuk Inbox Review. Cek nominalnya, lalu setujui.')));
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.status == 401) return setState(() => _stage = _Stage.preview); // the session dialog takes over
      _fail(switch (e.status) {
        507 => _Failure('Penyimpanan struk penuh', e.message, storageFull: true),
        null => const _Failure('Gagal mengunggah struk', 'Server tidak terjangkau. Foto & teks nota masih tersimpan di sini, coba kirim lagi.', retryUpload: true),
        int s when s >= 500 => _Failure('Gagal mengunggah struk', '${e.message} Coba kirim lagi sebentar.', retryUpload: true),
        _ => _Failure('Gagal mengunggah struk', e.message),
      });
    }
  }

  void _manual() => Navigator.pop(context, ScanResult.manual);

  @override
  Widget build(BuildContext context) {
    if (_stage == _Stage.viewfinder || _stage == _Stage.starting) return _viewfinder(context);
    final preview = _stage == _Stage.preview;
    return Scaffold(
      backgroundColor: context.bmkg.bgCanvas,
      // Preview: back arrow = retake photo (return to viewfinder), not closing the screen.
      appBar: preview ? BmkgTopBar(title: 'Pratinjau Nota', onLeading: _startCamera) : const BmkgTopBar(title: 'Scan Nota', type: BmkgTopBarType.modal),
      body: SafeArea(
        child: switch (_stage) {
          _Stage.noPermission => _noPermission(),
          _Stage.noCamera => _noCamera(),
          _Stage.processing => _processing(context),
          _Stage.preview => _preview(context),
          _ => _error(),
        },
      ),
    );
  }

  Widget _viewfinder(BuildContext context) {
    final c = context.bmkg;
    final ready = _stage == _Stage.viewfinder && _camera != null;
    // excludeSemantics drops the child's tap action, so Semantics carries onTap itself (TalkBack/VoiceOver).
    Widget side(String icon, String label, VoidCallback onTap) => Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: InkResponse(
        onTap: onTap,
        radius: 36,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 80, maxWidth: 96, minHeight: 72),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: c.overlayOnBrand16, shape: BoxShape.circle),
                child: BmkgIcon(icon, color: c.textOnHero),
              ),
              const SizedBox(height: 4),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.caption(c.textOnHero)),
            ],
          ),
        ),
      ),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: c.bgCamera,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: c.bgCamera,
        body: Stack(
          children: [
            Positioned.fill(
              child: ready
                  ? _camera!.buildPreview()
                  : Center(
                      child: CircularProgressIndicator(color: c.textOnHero, semanticsLabel: 'Menyiapkan kamera'),
                    ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _GuideFramePainter(corner: c.textOnHero),
                ),
              ),
            ),
            // Subtle top & bottom gradients so buttons stay readable over the full-bleed camera feed.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 156,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black.withValues(alpha: 0.65), Colors.transparent]),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 196,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Colors.black.withValues(alpha: 0.72), Colors.transparent]),
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Row(
                      children: [
                        BmkgIconButton(icon: BmkgIcons.close, semanticLabel: 'Tutup', style: BmkgIconButtonStyle.onBrand, onPressed: () => Navigator.pop(context)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text('Scan Nota', textAlign: TextAlign.center, style: BmkgText.headingScreen(c.textOnHero)),
                        ),
                        const SizedBox(width: 8),
                        BmkgIconButton(
                          icon: BmkgIcons.bolt,
                          semanticLabel: _torch ? 'Matikan senter' : 'Nyalakan senter',
                          style: _torch ? BmkgIconButtonStyle.tonal : BmkgIconButtonStyle.onBrand,
                          onPressed: ready ? _toggleTorch : null,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(color: c.bgCamera.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(BmkgRadius.full)),
                    child: Text('Posisikan struk di dalam bingkai', style: BmkgText.body(c.textOnHero)),
                  ),
                  const Spacer(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        side(BmkgIcons.gallery, 'Galeri', _pickGallery),
                        Semantics(
                          button: true,
                          label: 'Ambil foto struk',
                          enabled: ready && !_capturing,
                          excludeSemantics: true,
                          onTap: ready ? _capture : null,
                          child: GestureDetector(
                            onTap: ready ? _capture : null,
                            child: Container(
                              width: 72,
                              height: 72,
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(color: c.textOnHero, width: 4),
                              ),
                              child: DecoratedBox(
                                decoration: BoxDecoration(color: ready && !_capturing ? c.textOnHero : c.textOnHeroMuted, shape: BoxShape.circle),
                              ),
                            ),
                          ),
                        ),
                        side(BmkgIcons.pen, 'Manual', _manual),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _centered(List<Widget> children) => ListView(padding: const EdgeInsets.fromLTRB(BmkgSpace.s16, BmkgSpace.s12, BmkgSpace.s16, BmkgSpace.s24), children: children);

  Widget _hero(String icon, String title, String message) => BmkgEmptyState(icon: icon, title: title, message: message, compact: true);

  /// Permission denied state: explain the permission, a way to the OS settings, and the other two routes.
  Widget _noPermission() {
    final camera = !_galleryDenied;
    return _centered([
      _hero(
        camera ? BmkgIcons.camera : BmkgIcons.gallery,
        camera ? 'Izinkan akses kamera' : 'Izinkan akses galeri',
        camera
            ? 'BMKG butuh kamera untuk memfoto struk. Teksnya dibaca langsung di HP-mu, lalu fotonya disimpan privat (hanya kamu yang bisa melihat).'
            : 'BMKG butuh akses galeri untuk memilih foto struk. Foto hanya dipakai untuk membaca nota dan disimpan privat.',
      ),
      if (_permanent || !camera) BmkgButton(label: 'Buka Pengaturan', onPressed: _services.openAppSettings) else BmkgButton(label: 'Izinkan Kamera', onPressed: _startCamera),
      const SizedBox(height: 12),
      if (camera)
        BmkgButton(label: 'Pilih dari Galeri', variant: BmkgButtonVariant.secondary, onPressed: _pickGallery)
      else
        BmkgButton(label: 'Foto dengan Kamera', variant: BmkgButtonVariant.secondary, onPressed: _startCamera),
      const SizedBox(height: 4),
      BmkgButton(label: 'Catat Manual', variant: BmkgButtonVariant.ghost, onPressed: _manual),
    ]);
  }

  Widget _noCamera() => _centered([
    _hero(BmkgIcons.camera, 'Kamera tidak tersedia', 'Kamera tidak bisa dibuka di perangkat ini. Kamu masih bisa memilih foto struk dari galeri.'),
    BmkgButton(label: 'Pilih dari Galeri', onPressed: _pickGallery),
    const SizedBox(height: 12),
    BmkgButton(label: 'Coba Kamera Lagi', variant: BmkgButtonVariant.secondary, onPressed: _startCamera),
    const SizedBox(height: 4),
    BmkgButton(label: 'Catat Manual', variant: BmkgButtonVariant.ghost, onPressed: _manual),
  ]);

  Widget _processing(BuildContext context) {
    final c = context.bmkg;
    return Semantics(
      liveRegion: true,
      label: _steps[_step],
      child: _centered([
        if (_photo case final photo?) ...[
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(BmkgRadius.r12),
              child: Image.memory(photo, height: 160, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox.shrink()),
            ),
          ),
          const SizedBox(height: BmkgSpace.s24),
        ],
        BmkgCard(
          child: Column(
            children: [
              for (var i = 0; i < _steps.length; i++)
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: BmkgSpace.tap),
                  child: Row(
                    children: [
                      SizedBox.square(
                        dimension: 24,
                        child: i < _step
                            ? BmkgIcon(BmkgIcons.checkCircle, role: BmkgIconRole.emphasis, color: c.incomeFg)
                            : i == _step
                            ? CircularProgressIndicator(strokeWidth: 3, color: c.brandPrimary)
                            : DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(color: c.borderControl, width: 2),
                                ),
                              ),
                      ),
                      const SizedBox(width: BmkgSpace.s12),
                      Expanded(child: Text(_steps[i], style: i == _step ? BmkgText.bodyStrong(c.textPrimary) : BmkgText.body(i > _step ? c.textSecondary : c.textPrimary))),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ]),
    );
  }

  /// Instant Local Preview: thumbnail, size, and what the phone itself read. Sending is the only way forward.
  Widget _preview(BuildContext context) {
    final c = context.bmkg;
    final photo = _photo!;
    final hidden = ref.watch(hideBalanceProvider);
    final categories = ref.watch(categoriesProvider).value ?? const <Category>[];
    final g = _guess;
    final category = categories.where((k) => k.type == CategoryType.expense && !k.isArchived && k.icon == g.categoryIcon).firstOrNull;
    Widget row(String label, String? value) => ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 36),
      child: Row(
        children: [
          SizedBox(
            width: 88,
            child: Text(label, style: BmkgText.caption(c.textSecondary).copyWith(fontWeight: FontWeight.w400)),
          ),
          Expanded(
            child: Text(value ?? 'Tidak terbaca', maxLines: 1, overflow: TextOverflow.ellipsis, style: value == null ? BmkgText.body(c.textMuted) : BmkgText.bodyStrong(c.textPrimary, true)),
          ),
        ],
      ),
    );
    return _centered([
      ClipRRect(
        borderRadius: BorderRadius.circular(BmkgRadius.r16),
        child: Image.memory(
          photo,
          height: 240,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          semanticLabel: 'Pratinjau foto struk terkompresi',
          errorBuilder: (_, _, _) => Container(
            height: 240,
            color: c.bgSubtle,
            alignment: Alignment.center,
            child: BmkgIcon(BmkgIcons.gallery, role: BmkgIconRole.content, size: 32, color: c.textMuted),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Text('Dikompres ${formatKb(photo.length)} · JPEG · batas 500 KB', textAlign: TextAlign.center, style: BmkgText.caption(c.textSecondary, true)),
      const SizedBox(height: BmkgSpace.s16),
      ...[
        BmkgCallout(
          tone: BmkgTone.info,
          title: 'Teks nota terbaca',
          message: '${_text.trim().split('\n').where((l) => l.trim().isNotEmpty).length} baris dibaca di HP-mu. Ini perkiraan; server memeriksanya lagi, lalu kamu cek di Inbox Review.',
        ),
        const SizedBox(height: BmkgSpace.s12),
        BmkgCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Terbaca di HP-mu', style: BmkgText.headingSection(c.textPrimary)),
              const SizedBox(height: 4),
              row('Merchant', g.merchant),
              row('Nominal', g.amount == null ? null : (hidden ? maskedAmount : formatRupiah(g.amount!))),
              row('Tanggal', g.date == null ? null : formatDate(g.date!)),
              row('Kategori', category?.name),
            ],
          ),
        ),
      ],
      const SizedBox(height: BmkgSpace.s16),
      BmkgButton(label: 'Kirim ke Inbox Review', icon: BmkgIcons.send, onPressed: _upload),
      const SizedBox(height: 12),
      BmkgButton(label: 'Foto Ulang', icon: BmkgIcons.refresh, variant: BmkgButtonVariant.secondary, onPressed: _startCamera),
    ]);
  }

  Widget _error() {
    final f = _failure ?? const _Failure('Terjadi kesalahan', 'Coba lagi.');
    return _centered([
      BmkgCallout(tone: BmkgTone.error, title: f.title, message: _privateError(ref, f.message)),
      const SizedBox(height: BmkgSpace.s16),
      if (f.storageFull)
        BmkgButton(label: 'Kirim tanpa Foto', onPressed: () => _upload(withPhoto: false))
      else if (f.retryUpload)
        BmkgButton(label: 'Coba Lagi', onPressed: _upload)
      else
        BmkgButton(label: 'Foto Ulang', onPressed: _startCamera),
      const SizedBox(height: 12),
      BmkgButton(label: 'Input Manual', variant: BmkgButtonVariant.secondary, onPressed: _manual),
      if (f.retryUpload || f.storageFull) ...[const SizedBox(height: 4), BmkgButton(label: 'Foto Ulang', variant: BmkgButtonVariant.ghost, onPressed: _startCamera)],
    ]);
  }
}

/// Dims the area outside the receipt frame and shows only 4 clean rounded corners (no overlapping box border).
class _GuideFramePainter extends CustomPainter {
  const _GuideFramePainter({required this.corner});
  final Color corner;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width * 0.78;
    final height = (width * 1.38).clamp(0.0, size.height * 0.50);
    final rect = Rect.fromCenter(center: Offset(size.width / 2, size.height * 0.47), width: width, height: height);
    const r = BmkgRadius.r20;
    const arm = 18.0;
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(r));

    canvas.drawPath(
      Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), Path()..addRRect(rrect)),
      Paint()..color = const Color(0x7A000000),
    );

    final l = rect.left;
    final t = rect.top;
    final ri = rect.right;
    final b = rect.bottom;
    const rad = Radius.circular(r);
    final corners = Path()
      // Top left
      ..moveTo(l, t + r + arm)
      ..lineTo(l, t + r)
      ..arcToPoint(Offset(l + r, t), radius: rad, clockwise: true)
      ..lineTo(l + r + arm, t)
      // Top right
      ..moveTo(ri - r - arm, t)
      ..lineTo(ri - r, t)
      ..arcToPoint(Offset(ri, t + r), radius: rad, clockwise: true)
      ..lineTo(ri, t + r + arm)
      // Bottom right
      ..moveTo(ri, b - r - arm)
      ..lineTo(ri, b - r)
      ..arcToPoint(Offset(ri - r, b), radius: rad, clockwise: true)
      ..lineTo(ri - r - arm, b)
      // Bottom left
      ..moveTo(l + r + arm, b)
      ..lineTo(l + r, b)
      ..arcToPoint(Offset(l, b - r), radius: rad, clockwise: true)
      ..lineTo(l, b - r - arm);

    // Subtle shadow so white corners remain legible over bright receipt paper.
    canvas.drawPath(
      corners,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.5
        ..strokeCap = StrokeCap.round
        ..color = const Color(0x55000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );
    canvas.drawPath(
      corners,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round
        ..color = corner,
    );
  }

  @override
  bool shouldRepaint(covariant _GuideFramePainter oldDelegate) => oldDelegate.corner != corner;
}

String _privateError(WidgetRef ref, String message) => ref.watch(hideBalanceProvider) ? maskRupiahIn(message) : message;
