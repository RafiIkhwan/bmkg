import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Membungkus root aplikasi untuk transisi pergantian tema Terang <-> Gelap memakai **Circular Reveal Snapshot**:
/// menangkap tampilan tema lama sebagai tekstur GPU (`RepaintBoundary.toImage`), mengganti tema baru secara instan
/// (`themeAnimationDuration: Duration.zero`) sehingga kontras 100% langsung tajam, lalu menyapu foto tema lama dengan
/// klip lingkaran yang meluas — tanpa pernah melewati frame abu-abu berkontras rendah (~1:1) di tengah transisi.
class BmkgThemeTransition extends StatefulWidget {
  const BmkgThemeTransition({super.key, required this.child});
  final Widget child;

  /// Menjalankan [applyTheme] dengan animasi Circular Reveal dari titik [origin] (default tengah-bawah layar).
  /// Pada lingkungan test atau saat `disableAnimations` aktif, tema langsung diterapkan tanpa snapshot.
  static Future<void> run(BuildContext context, VoidCallback applyTheme, {Offset? origin}) async {
    final state = context.findAncestorStateOfType<_BmkgThemeTransitionState>();
    // Di flutter_test (AutomatedTestWidgetsFlutterBinding), toImage() membutuhkan frame raster nyata;
    // langsung terapkan tema agar widget test tetap deterministik tanpa timer menggantung.
    final isRealBinding = WidgetsBinding.instance.runtimeType == WidgetsFlutterBinding;
    if (state == null || !isRealBinding || MediaQuery.disableAnimationsOf(context)) {
      applyTheme();
      return;
    }
    await state._transition(applyTheme, origin: origin);
  }

  @override
  State<BmkgThemeTransition> createState() => _BmkgThemeTransitionState();
}

class _BmkgThemeTransitionState extends State<BmkgThemeTransition> with SingleTickerProviderStateMixin {
  final _boundaryKey = GlobalKey();
  late final AnimationController _ctl = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  ui.Image? _snapshot;
  Offset? _origin;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _ctl.addStatusListener((status) {
      if (status == AnimationStatus.completed) _clearSnapshot();
    });
  }

  void _clearSnapshot() {
    final old = _snapshot;
    _snapshot = null;
    _origin = null;
    _busy = false;
    if (mounted) setState(() {});
    old?.dispose();
  }

  Future<void> _transition(VoidCallback applyTheme, {Offset? origin}) async {
    if (_busy || !mounted) {
      applyTheme();
      return;
    }
    final boundary = _boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null || boundary.debugNeedsPaint || !boundary.hasSize) {
      applyTheme();
      return;
    }
    _busy = true;
    ui.Image? captured;
    try {
      // toImageSync mengambil handle tekstur GPU secara instan (tanpa jeda readback CPU ratusan ms)
      // dan dibatasi rasio <= 1.5x agar ringan di GPU saat animasi berjalan.
      final dpr = math.min(MediaQuery.devicePixelRatioOf(context), 1.5);
      captured = boundary.toImageSync(pixelRatio: dpr);
    } catch (_) {
      captured = null;
    }
    if (!mounted || captured == null) {
      captured?.dispose();
      _busy = false;
      applyTheme();
      return;
    }
    final old = _snapshot;
    _ctl.value = 0;
    setState(() {
      _snapshot = captured;
      _origin = origin;
    });
    old?.dispose();
    applyTheme();
    // Mulai animasi tepat SETELAH frame rebuild tema baru selesai terasterisasi di balik snapshot,
    // sehingga seluruh durasi 420ms berjalan mulus 60fps tanpa ada frame yang terlompati.
    final token = captured;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_snapshot, token)) _ctl.forward(from: 0);
    });
  }

  @override
  void dispose() {
    _ctl.dispose();
    _snapshot?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    return Stack(
      textDirection: TextDirection.ltr,
      children: [
        RepaintBoundary(key: _boundaryKey, child: widget.child),
        if (snapshot != null)
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _ctl,
                builder: (_, child) {
                  final progress = Curves.easeOutCubic.transform(_ctl.value);
                  return ClipPath(
                    clipper: _InvertedCircleClipper(origin: _origin, progress: progress),
                    child: child,
                  );
                },
                child: RawImage(image: snapshot, fit: BoxFit.fill),
              ),
            ),
          ),
      ],
    );
  }
}

/// Memotong lubang lingkaran yang meluas dari [origin]: di dalam lingkaran langsung tampil tema baru penuh kontras,
/// di luar lingkaran tetap foto tema lama penuh kontras.
class _InvertedCircleClipper extends CustomClipper<Path> {
  const _InvertedCircleClipper({required this.origin, required this.progress});
  final Offset? origin;
  final double progress;

  @override
  Path getClip(Size size) {
    final center = origin ?? Offset(size.width / 2, size.height * 0.72);
    final dx = math.max(center.dx, size.width - center.dx);
    final dy = math.max(center.dy, size.height - center.dy);
    final maxRadius = math.sqrt(dx * dx + dy * dy) + 2;
    final radius = maxRadius * progress.clamp(0.0, 1.0);
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addOval(Rect.fromCircle(center: center, radius: radius));
  }

  @override
  bool shouldReclip(_InvertedCircleClipper old) => old.progress != progress || old.origin != origin;
}
