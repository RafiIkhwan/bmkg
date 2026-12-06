import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'icons.dart';
import 'theme.dart';
import 'tokens.dart';

/// Kartu dasar: permukaan putih (Light, bayangan difus) atau permukaan gelap + hairline (Dark), radius 16.
/// Bila [onTap] diisi, seluruh kartu bisa diketuk (tap target >= 48dp mengikuti isi).
class BmkgCard extends StatelessWidget {
  const BmkgCard({super.key, required this.child, this.padding = const EdgeInsets.all(BmkgSpace.s16), this.onTap, this.semanticLabel, this.color, this.radius = BmkgRadius.r16});

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final String? semanticLabel;
  final Color? color;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: bmkgDarkBorderSide(c),
    );
    // Warna ada di Material (bukan di kotak bayangan) supaya ink ListTile/InkWell di dalam kartu tetap terlihat.
    // animationDuration: Duration.zero agar Material mengikuti interpolasi AnimatedTheme tanpa delay 200ms ganda.
    final padded = Padding(padding: padding, child: child);
    final body = DecoratedBox(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(radius), boxShadow: bmkgCardShadow(c)),
      child: Material(
        color: color ?? c.bgSurface,
        shape: shape,
        animationDuration: Duration.zero,
        clipBehavior: Clip.antiAlias,
        child: onTap == null ? padded : InkWell(onTap: onTap, child: padded),
      ),
    );
    if (onTap == null) return body;
    return Semantics(button: true, label: semanticLabel, child: body);
  }
}

enum BmkgBadgeShape { squircle, circle }

/// Wadah ikon bertint. Ikon `content` (bold-duotone) di atas tint lembut; ukuran 32/40/48/64.
class BmkgIconBadge extends StatelessWidget {
  const BmkgIconBadge({super.key, required this.icon, required this.fg, required this.bg, this.size = 40, this.shape = BmkgBadgeShape.squircle, this.iconSize});

  /// Kategori sistem: kunci `icon` API ("makan", "gaji", ...) -> ikon dan warna `category/<slug>`.
  factory BmkgIconBadge.category(BuildContext context, String? key, {double size = 40, BmkgBadgeShape shape = BmkgBadgeShape.squircle}) {
    final cat = BmkgIcons.category(key);
    final colors = context.bmkg.category(cat.slug);
    return BmkgIconBadge(icon: cat.icon, fg: colors.fg, bg: colors.bg, size: size, shape: shape);
  }

  final String icon;
  final Color fg;
  final Color bg;
  final double size;
  final BmkgBadgeShape shape;
  final double? iconSize;

  // Align(widthFactor/heightFactor: 1) menjaga ukuran tetap saat orang tuanya memberi constraint ketat
  // (ListView, Column stretch): tanpa ini Container melar selebar layar.
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    widthFactor: 1,
    heightFactor: 1,
    child: Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: shape == BmkgBadgeShape.circle
          ? BoxDecoration(color: bg, shape: BoxShape.circle)
          : ShapeDecoration(
              color: bg,
              shape: ContinuousRectangleBorder(borderRadius: BorderRadius.circular(size * 0.42)),
            ),
      child: ExcludeSemantics(
        child: BmkgIcon(icon, role: BmkgIconRole.content, size: iconSize ?? size * 0.5, color: fg),
      ),
    ),
  );
}

/// Judul seksi + aksi teks opsional ("Lihat semua").
class BmkgSectionHeader extends StatelessWidget {
  const BmkgSectionHeader(this.title, {super.key, this.actionLabel, this.onAction});
  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    // Tinggi 24: jarak judul ke isi seksi cukup 8 (SizedBox pemanggil), lebih rapat daripada jarak antar-seksi (24).
    // Tampilan tetap 24, tapi area sentuh aksi 48 (24 + 16 di atas + 8 di bawah): hanya memakai celah kosong 24 di atas dan 8 di bawah header.
    return _HitOutset(
      outset: const EdgeInsets.only(top: 16, bottom: 8),
      child: SizedBox(
        height: 24,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Semantics(
                  header: true,
                  child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.headingSection(c.textPrimary)),
                ),
              ),
            ),
            if (actionLabel != null)
              Semantics(
                button: true,
                child: InkWell(
                  onTap: onAction,
                  borderRadius: BorderRadius.circular(BmkgRadius.r8),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: BmkgSpace.tap),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Padding(
                        // Teks rata dengan tepi kanan konten (margin 16); lebar sentuh tetap >= 48 lewat minWidth.
                        padding: const EdgeInsets.only(left: 12),
                        child: Text(actionLabel!, maxLines: 1, style: BmkgText.bodyStrong(c.brandText)),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Memperluas area sentuh [child] melewati batas tata letaknya ([outset]) tanpa menggeser tata letak. Titik di zona perluasan
/// diarahkan ke tepi terdekat child, jadi aksi di tepi child ikut menerima ketukan.
class _HitOutset extends SingleChildRenderObjectWidget {
  const _HitOutset({required this.outset, required super.child});
  final EdgeInsets outset;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHitOutset(outset);

  @override
  void updateRenderObject(BuildContext context, _RenderHitOutset renderObject) => renderObject.outset = outset;
}

class _RenderHitOutset extends RenderProxyBox {
  _RenderHitOutset(this.outset);
  EdgeInsets outset;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!outset.inflateRect(Offset.zero & size).contains(position)) return false;
    final inside = Offset(position.dx.clamp(0.0, size.width - 0.01), position.dy.clamp(0.0, size.height - 0.01));
    return super.hitTest(result, position: inside);
  }
}

enum BmkgInsightTone { onTrack, warning }

/// Baris insight di dalam kartu Goal: `OnTrack` (tint brand) atau `Warning` (tint amber), radius 12.
class BmkgInsightStrip extends StatelessWidget {
  const BmkgInsightStrip({super.key, required this.text, this.tone = BmkgInsightTone.onTrack});
  final String text;
  final BmkgInsightTone tone;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final ok = tone == BmkgInsightTone.onTrack;
    final fg = ok ? c.brandText : c.warningText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: ok ? c.brandSoft : c.warningBg, borderRadius: BorderRadius.circular(BmkgRadius.r12)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: ok ? BmkgIcon(BmkgIcons.arrowRightUp, size: 16, color: fg) : BmkgIcon(BmkgIcons.dangerTriangle, role: BmkgIconRole.emphasis, size: 16, color: fg),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: BmkgText.caption(fg, true).copyWith(height: 1.4))),
        ],
      ),
    );
  }
}

/// Logo mark BMKG (Figma `Mark` 48x48, radius 16): gradien Midnight-to-Iris, glow Iris, cincin terbuka putih + titik mint.
/// Digambar langsung (bukan ikon) supaya identik dengan aset ikon aplikasi di `android/.../mipmap-*` dan `ios/.../AppIcon`.
class BmkgLogoMark extends StatelessWidget {
  const BmkgLogoMark({super.key, this.size = 48});
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return Semantics(
      label: 'BMKG',
      image: true,
      child: ExcludeSemantics(
        child: CustomPaint(
          size: Size.square(size),
          painter: _MarkPainter(start: c.brandHeroStart, end: c.brandHeroEnd, glow: c.glowIris, ring: c.textOnHero, dot: c.incomeFg),
        ),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter({required this.start, required this.end, required this.glow, required this.ring, required this.dot});
  final Color start, end, glow, ring, dot;

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 48;
    final box = Offset.zero & size;
    canvas.clipRRect(RRect.fromRectAndRadius(box, Radius.circular(16 * u)));
    canvas.drawRect(box, Paint()..shader = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [start, end]).createShader(box));
    canvas.drawCircle(Offset(40 * u, 2 * u), 20 * u, Paint()..color = glow..maskFilter = MaskFilter.blur(BlurStyle.normal, 7 * u));
    // Cincin: radius 12, stroke 5, busur 274 derajat dari -13 derajat searah jarum jam; celah di kanan atas ditempati titik.
    canvas.drawArc(
      Rect.fromCircle(center: Offset(24 * u, 24 * u), radius: 12 * u),
      -13 * math.pi / 180,
      274 * math.pi / 180,
      false,
      Paint()
        ..color = ring
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5 * u
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(Offset(31 * u, 14 * u), 4 * u, Paint()..color = dot);
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.start != start || old.end != end || old.glow != glow || old.ring != ring || old.dot != dot;
}

/// Layar awal (sesi sedang diperiksa): kanvas BMKG + Mark di tengah, sama dengan splash native Android/iOS supaya
/// peralihan dari splash ke aplikasi mulus tanpa layar kosong atau spinner.
class BmkgSplashView extends StatelessWidget {
  const BmkgSplashView({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.bmkg.bgCanvas,
    body: const Center(child: BmkgLogoMark(size: 112)),
  );
}

/// Kartu hero `SCR-02` (tinggi 184, radius 20): gradien Midnight-to-Iris + glow Iris & Mint (blur) dan dua disc putih 8% di
/// kanan, label "Aman Dipakai" dengan `?` dan mata (`Hide Balance`), nominal hero, dan dua tile kaca yang bisa diketuk.
/// Semua teks sudah diformat/disamarkan pemanggil, jadi kartu tidak pernah membocorkan nominal saat disembunyikan.
class BmkgHeroBalanceCard extends StatelessWidget {
  const BmkgHeroBalanceCard({
    super.key,
    required this.freeLabel,
    required this.freeText,
    required this.totalText,
    required this.allocatedText,
    required this.hidden,
    required this.onToggleHidden,
    this.onHelp,
    this.onTotalTap,
    this.onAllocatedTap,
    this.badgeText,
  });

  final String freeLabel;
  final String freeText;
  final String totalText;
  final String allocatedText;
  final bool hidden;
  final VoidCallback onToggleHidden;
  final VoidCallback? onHelp;
  final VoidCallback? onTotalTap;
  final VoidCallback? onAllocatedTap;

  /// Pil kecil di samping label, mis. "47%".
  final String? badgeText;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return Container(
      constraints: const BoxConstraints(minHeight: 184),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(BmkgRadius.r20),
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [c.brandHeroStart, c.brandHeroEnd]),
        border: bmkgDarkBorder(c),
      ),
      child: Stack(
        children: [
          // Koordinat Figma (kartu 328x184): glow Iris 240 @(180,-130) blur 60, Mint 150 @(232,-60) blur 50; cincin putih 8% 180 @(196,-64) dan 72 @(268,96).
          Positioned(top: -130, right: -92, child: _Glow(color: c.glowIris, size: 240, sigma: 30)),
          Positioned(top: -60, right: -54, child: _Glow(color: c.glowMint, size: 150, sigma: 25)),
          Positioned(top: -64, right: -48, child: _Ring(color: c.overlayOnBrand8, size: 180, stroke: 30)),
          Positioned(bottom: 16, right: -12, child: _Ring(color: c.overlayOnBrand8, size: 72, stroke: 12)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 40,
                  child: Row(
                    children: [
                      Text(freeLabel, style: BmkgText.bodyStrong(c.textOnHeroMuted)),
                      // Area ketuk 28x40 (ikon 16 dengan jarak 6 ke label dan ke pil, sesuai Figma).
                      Semantics(
                        button: onHelp != null,
                        label: 'Apa itu $freeLabel?',
                        excludeSemantics: true,
                        onTap: onHelp,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onHelp,
                          child: SizedBox(
                            width: 28,
                            height: 40,
                            child: Center(child: BmkgIcon(BmkgIcons.questionCircle, size: 16, color: c.textOnHeroMuted)),
                          ),
                        ),
                      ),
                      if (badgeText != null)
                        Container(
                          height: 22,
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          decoration: BoxDecoration(color: c.overlayOnBrand16, borderRadius: BorderRadius.circular(BmkgRadius.full)),
                          child: Text(badgeText!, style: BmkgText.caption(c.textOnHero, true)),
                        ),
                      const Spacer(),
                      Semantics(
                        button: true,
                        label: hidden ? 'Tampilkan saldo' : 'Sembunyikan saldo',
                        excludeSemantics: true,
                        onTap: onToggleHidden,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onToggleHidden,
                          child: Container(
                            width: 40,
                            height: 40,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: c.overlayOnBrand16, shape: BoxShape.circle),
                            child: BmkgIcon(hidden ? BmkgIcons.eyeClosed : BmkgIcons.eye, size: 20, color: c.textOnHero),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 40),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(freeText, style: BmkgText.amountHero(c.textOnHero)),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _GlassTile(label: 'Total Saldo', value: totalText, onTap: onTotalTap),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _GlassTile(label: 'Disisihkan', value: allocatedText, onTap: onAllocatedTap),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Elips solid yang di-blur (Figma: layer blur 60/50; sigma Flutter = blur / 2).
class _Glow extends StatelessWidget {
  const _Glow({required this.color, required this.size, required this.sigma});
  final Color color;
  final double size;
  final double sigma;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: IgnorePointer(
      child: ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
      ),
    ),
  );
}

class _Ring extends StatelessWidget {
  const _Ring({required this.color, required this.size, required this.stroke});
  final Color color;
  final double size;
  final double stroke;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: color, width: stroke),
      ),
    ),
  );
}

class _GlassTile extends StatelessWidget {
  const _GlassTile({required this.label, required this.value, required this.onTap});
  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return Semantics(
      button: onTap != null,
      label: '$label, $value',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
            color: c.overlayOnBrand12,
            borderRadius: BorderRadius.circular(BmkgRadius.r12),
            border: Border.all(color: c.overlayOnBrand16),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Chevron 14 inline tepat setelah label (Figma), bukan di ujung kanan tile.
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.caption(c.textOnHeroMuted))),
                  if (onTap != null) ...[const SizedBox(width: 2), BmkgIcon(BmkgIcons.altArrowRight, size: 14, color: c.textOnHeroMuted)],
                ],
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(value, style: BmkgText.bodyStrong(c.textOnHero, true)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
