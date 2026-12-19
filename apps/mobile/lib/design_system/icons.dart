import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:solar_iconkit/solar_iconkit.dart';

/// Single BMKG icon registry: ONE family (Solar) with three contextual style roles
/// (docs/DESIGN-BRIEF.md §7.5, Figma `Icons/Solar`). Screens in `features/` must not use `Icons.*`.
enum BmkgIconRole {
  /// `solar:*-bold-duotone`: expressive content icons in tinted containers or large sizes. 13 transaction categories,
  /// Home Quick Actions, wallet types, Settings menu squircles, Goal cards, Compact Inbox Strip,
  /// `BmkgEmptyState`, `BmkgConfirmSheet`, and Auth/Onboarding illustrations.
  content(SolarIconStyle.boldDuotone),

  /// `solar:*-linear` with stroke-width 1.85 (cached loader, spec B 22.1): chrome & utility controls. TopBar, Home header, Hero Balance (`?` & eye), inactive nav tabs,
  /// keypad, input clear, date pill, search/filter/chevron/chart toggle, row actions, `wi-fi-off`.
  chrome(SolarIconStyle.linear),

  /// `solar:*-bold`: active nav tab emphasis (`brand/primary`, no dot) and high-contrast status/alert icons in
  /// `BmkgStatusBanner`, `BmkgCallout`, `BmkgToast`.
  emphasis(SolarIconStyle.bold);

  const BmkgIconRole(this.style);
  final SolarIconStyle style;
}

/// Base Solar icon names (matching Figma without style suffix). Style is selected via [BmkgIconRole].
abstract final class BmkgIcons {
  // Navigation & chrome
  static const home = SolarIcons.home;
  static const pieChart = SolarIcons.pieChart;
  static const moneyBag = SolarIcons.moneyBag;
  static const settings = SolarIcons.settings;
  static const add = SolarIcons.add;
  static const close = SolarIcons.close;
  static const closeCircle = SolarIcons.closeCircle;
  static const arrowLeft = SolarIcons.arrowLeft;
  static const altArrowRight = SolarIcons.altArrowRight;
  static const altArrowDown = SolarIcons.altArrowDown;
  static const questionCircle = SolarIcons.questionCircle;
  static const camera = SolarIcons.camera;
  static const calendar = SolarIcons.calendar;
  static const inbox = SolarIcons.inbox;
  static const eye = SolarIcons.eye;
  static const eyeClosed = SolarIcons.eyeClosed;
  static const backspace = SolarIcons.backspace;
  static const magnifier = SolarIcons.magnifier;
  static const filter = SolarIcons.filter;
  static const chart2 = SolarIcons.chart2;
  static const pen = SolarIcons.pen;
  static const trash = SolarIcons.trashBinTrash;
  static const copy = SolarIcons.copy;
  static const refresh = SolarIcons.refresh;
  static const archive = SolarIcons.archive;
  static const logout = SolarIcons.logout2;
  static const menuDots = SolarIcons.menuDots;
  static const gallery = SolarIcons.gallery;
  static const bolt = SolarIcons.bolt;
  static const wifiOff = SolarIcons.wiFiOff;
  static const arrowRightUp = SolarIcons.arrowRightUp;
  static const arrowLeftDown = SolarIcons.arrowLeftDown;

  // Status & alerts
  static const dangerTriangle = SolarIcons.dangerTriangle;
  static const checkCircle = SolarIcons.checkCircle;
  static const infoCircle = SolarIcons.infoCircle;

  // Quick Actions, wallets, settings, illustrations
  static const addCircle = SolarIcons.addCircle;
  static const scanner = SolarIcons.scanner;
  static const transfer = SolarIcons.transferHorizontal;
  static const wallet = SolarIcons.wallet;
  static const bank = SolarIcons.bank;
  static const cash = SolarIcons.banknote2;
  static const smartphone = SolarIcons.smartphone;
  static const bell = SolarIcons.bell;
  static const bellRing = SolarIcons.bellRing;
  static const lock = SolarIcons.lock;
  static const lockKeyhole = SolarIcons.lockKeyhole;
  static const key = SolarIcons.key;
  static const letter = SolarIcons.letter;
  static const letterOpened = SolarIcons.letterOpened;
  static const send = SolarIcons.sendSquare;
  static const fileDownload = SolarIcons.fileDownload;
  static const target = SolarIcons.target;
  static const goal = SolarIcons.flag;
  static const userPlus = SolarIcons.userPlus;
  static const users = SolarIcons.usersGroupTwoRounded;
  static const user = SolarIcons.user;
  static const palette = SolarIcons.palette;
  static const moon = SolarIcons.moon;
  static const sun = SolarIcons.sun;
  static const repeat = SolarIcons.repeat;
  static const calendarMark = SolarIcons.calendarMark;
  static const clock = SolarIcons.clockCircle;
  static const shield = SolarIcons.shieldCheck;
  static const unlink = SolarIcons.unlink;
  static const sparkles = SolarIcons.starsMinimalistic;
  static const star = SolarIcons.star;

  /// System categories: API `icon` key -> Solar icon + `category/<slug>` token (docs/DESIGN-BRIEF.md §7.2).
  static const _categories = <String, ({String icon, String slug})>{
    'makan': (icon: SolarIcons.cupHot, slug: 'food'),
    'transportasi': (icon: SolarIcons.scooter, slug: 'transport'),
    'kos': (icon: SolarIcons.bolt, slug: 'housing'),
    'belanja': (icon: SolarIcons.bag, slug: 'shopping'),
    'hiburan': (icon: SolarIcons.clapperboardPlay, slug: 'entertainment'),
    'pendidikan': (icon: SolarIcons.squareAcademicCap, slug: 'education'),
    'kesehatan': (icon: SolarIcons.medicalKit, slug: 'health'),
    'admin': (icon: SolarIcons.billList, slug: 'admin'),
    'uang-saku': (icon: SolarIcons.handMoney, slug: 'allowance'),
    'gaji': (icon: SolarIcons.caseRound, slug: 'salary'),
    'hadiah': (icon: SolarIcons.gift, slug: 'gift'),
    'cashback': (icon: SolarIcons.undoLeftRound, slug: 'cashback'),
    'lainnya': (icon: SolarIcons.widget, slug: 'other'),
  };

  /// Icon and color slug for a category; unknown keys (legacy custom categories) fall back to "Lainnya".
  static ({String icon, String slug}) category(String? key) => _categories[key] ?? _categories['lainnya']!;

  /// All known category keys, in the same order as the system list.
  static Iterable<String> get categoryKeys => _categories.keys;

  /// Wallet type (`accounts.type`).
  static String accountType(String type) => switch (type) {
    'bank' => bank,
    'ewallet' => smartphone,
    _ => cash,
  };
}

/// The sole way to render icons in the app. Defaults to `chrome` (linear stroke 1.85).
class BmkgIcon extends StatelessWidget {
  const BmkgIcon(
    this.name, {
    super.key,
    this.role = BmkgIconRole.chrome,
    this.size = 24,
    this.color,
    this.semanticLabel,
    this.originalStroke = false,
  });

  final String name;
  final BmkgIconRole role;
  final double size;
  final Color? color;
  final String? semanticLabel;

  /// When true on [BmkgIconRole.chrome], uses the original Solar linear stroke (1.5) instead of 1.85.
  final bool originalStroke;

  @override
  Widget build(BuildContext context) {
    final resolved = color ?? IconTheme.of(context).color ?? DefaultTextStyle.of(context).style.color;
    if (role != BmkgIconRole.chrome || originalStroke) {
      return SolarIcon(name, style: role.style, size: size, color: resolved, semanticLabel: semanticLabel);
    }
    return _LinearIcon(name: name, size: size, color: resolved, semanticLabel: semanticLabel);
  }
}

/// Pure transform (spec B 22.1): only the exact `stroke-width="1.5"` substring is thickened.
@visibleForTesting
String linearSvgWithStroke(String svg) => svg.replaceAll('stroke-width="1.5"', 'stroke-width="1.85"');

/// Transformed linear SVG bytes per icon name, filled once and reused across builds.
final _linearCache = <String, Uint8List>{};
final _linearInFlight = <String, Future<Uint8List>>{};

@visibleForTesting
int get linearIconCacheSize => _linearCache.length;

@visibleForTesting
bool linearIconCached(String name) => _linearCache.containsKey(name);

@visibleForTesting
void clearLinearIconCache() {
  _linearCache.clear();
  _linearInFlight.clear();
}

/// Test seam (sweep B3): replaces the asset loader so races can be driven deterministically.
@visibleForTesting
Future<Uint8List> Function(String name)? linearIconLoaderOverride;

Future<Uint8List> _loadLinear(String name) {
  final cached = _linearCache[name];
  if (cached != null) return Future.value(cached);
  return _linearInFlight.putIfAbsent(name, () async {
    try {
      final raw = await rootBundle.loadString('packages/${SolarIcon.assetPackage}/${SolarIcon.assetPath(name, SolarIconStyle.linear)}');
      final bytes = Uint8List.fromList(utf8.encode(linearSvgWithStroke(raw)));
      _linearCache[name] = bytes;
      return bytes;
    } finally {
      _linearInFlight.remove(name);
    }
  });
}

class _LinearIcon extends StatefulWidget {
  const _LinearIcon({required this.name, required this.size, this.color, this.semanticLabel});
  final String name;
  final double size;
  final Color? color;
  final String? semanticLabel;

  @override
  State<_LinearIcon> createState() => _LinearIconState();
}

class _LinearIconState extends State<_LinearIcon> {
  Uint8List? _bytes;
  bool _failed = false;

  /// Sweep B3: only the latest requested name may apply its async result.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_LinearIcon old) {
    super.didUpdateWidget(old);
    if (old.name != widget.name) {
      _generation++;
      _bytes = null;
      _failed = false;
      _load();
    }
  }

  void _load() {
    final cached = _linearCache[widget.name];
    if (cached != null) {
      _bytes = cached;
      return;
    }
    final name = widget.name;
    final generation = _generation;
    bool current() => mounted && generation == _generation && name == widget.name;
    (linearIconLoaderOverride ?? _loadLinear)(name)
        .then((bytes) {
          if (current()) setState(() => _bytes = bytes);
        })
        .catchError((Object _) {
          // Fail-soft per render: default SolarIcon (stroke 1.5), never blank, failure not cached.
          // A stale name's failure must not mark the current icon as failed (sweep B3).
          if (current()) setState(() => _failed = true);
        });
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return _fallback();
    final bytes = _bytes;
    if (bytes == null) return SizedBox(width: widget.size, height: widget.size);
    final picture = SvgPicture.memory(
      bytes,
      width: widget.size,
      height: widget.size,
      colorFilter: widget.color == null ? null : ColorFilter.mode(widget.color!, BlendMode.srcIn),
      semanticsLabel: widget.semanticLabel,
      placeholderBuilder: (_) => SizedBox(width: widget.size, height: widget.size),
      errorBuilder: (_, _, _) => _fallback(),
    );
    return widget.semanticLabel == null ? ExcludeSemantics(child: picture) : picture;
  }

  /// Default linear asset (stroke 1.5), rendered directly so an unknown name cannot throw
  /// SolarIcon's debug assert into the screen; a missing asset degrades to an empty box.
  Widget _fallback() {
    final picture = SvgPicture.asset(
      SolarIcon.assetPath(widget.name, SolarIconStyle.linear),
      package: SolarIcon.assetPackage,
      width: widget.size,
      height: widget.size,
      colorFilter: widget.color == null ? null : ColorFilter.mode(widget.color!, BlendMode.srcIn),
      semanticsLabel: widget.semanticLabel,
      placeholderBuilder: (_) => SizedBox(width: widget.size, height: widget.size),
      errorBuilder: (_, _, _) => SizedBox(width: widget.size, height: widget.size),
    );
    return widget.semanticLabel == null ? ExcludeSemantics(child: picture) : picture;
  }
}

/// Warms the SVG cache for navigation icons (bold + linear) plus the linear Quick Action /
/// FAB-menu / inbox icons, through the same cached loader. Fail-soft: startup never depends on it.
Future<void> precacheNavigationIcons() async {
  try {
    await Future.wait<void>([
      for (final name in [BmkgIcons.home, BmkgIcons.pieChart, BmkgIcons.moneyBag, BmkgIcons.settings])
        SvgAssetLoader(SolarIcon.assetPath(name, SolarIconStyle.bold), packageName: SolarIcon.assetPackage).loadBytes(null),
      for (final name in [BmkgIcons.home, BmkgIcons.pieChart, BmkgIcons.moneyBag, BmkgIcons.settings, BmkgIcons.add])
        SvgAssetLoader(SolarIcon.assetPath(name, SolarIconStyle.linear), packageName: SolarIcon.assetPackage).loadBytes(null),
      for (final name in [
        BmkgIcons.addCircle,
        BmkgIcons.scanner,
        BmkgIcons.wallet,
        BmkgIcons.inbox,
        BmkgIcons.fileDownload,
      ])
        _loadLinear(name).then((_) {}),
    ]).timeout(const Duration(seconds: 2));
  } catch (_) {
    // Icons still load lazily if precaching fails.
  }
}
