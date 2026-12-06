import 'package:material_ui/material_ui.dart';
import 'package:solar_iconkit/solar_iconkit.dart';

/// Registry ikon tunggal BMKG: SATU keluarga (Solar) dengan tiga peran gaya yang kontekstual
/// (docs/DESIGN-BRIEF.md §7.5, Figma `Icons/Solar`). Layar di `features/` dilarang memakai `Icons.*`.
enum BmkgIconRole {
  /// `solar:*-bold-duotone`: ikon konten/ekspresif di container tint atau berukuran besar. 13 kategori transaksi,
  /// Quick Actions Beranda, jenis dompet, squircle menu Pengaturan, kartu Goal, Compact Inbox Strip,
  /// `BmkgEmptyState`, `BmkgConfirmSheet`, ilustrasi Auth/Onboarding.
  content(SolarIconStyle.boldDuotone),

  /// `solar:*-linear`: chrome & kontrol utilitas. TopBar, header Beranda, Hero Balance (`?` dan mata), tab nav
  /// non-aktif, keypad, clear input, date pill, search/filter/chevron/toggle chart, aksi baris, `wi-fi-off`.
  chrome(SolarIconStyle.linear),

  /// `solar:*-bold`: penegas tab nav aktif (`brand/primary`, tanpa titik) dan ikon status/alert kontras tinggi di
  /// `BmkgStatusBanner`, `BmkgCallout`, `BmkgToast`.
  emphasis(SolarIconStyle.bold);

  const BmkgIconRole(this.style);
  final SolarIconStyle style;
}

/// Nama dasar Solar (sama dengan nama di Figma tanpa akhiran gaya). Gaya dipilih lewat [BmkgIconRole].
abstract final class BmkgIcons {
  // Navigasi & chrome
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

  // Status & alert
  static const dangerTriangle = SolarIcons.dangerTriangle;
  static const checkCircle = SolarIcons.checkCircle;
  static const infoCircle = SolarIcons.infoCircle;

  // Quick Actions, dompet, pengaturan, ilustrasi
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

  /// Kategori sistem: kunci `icon` dari API -> ikon Solar + slug token `category/<slug>` (docs/DESIGN-BRIEF.md §7.2).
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

  /// Ikon dan slug warna untuk satu kategori; kunci tak dikenal (kategori kustom lama) jatuh ke "Lainnya".
  static ({String icon, String slug}) category(String? key) => _categories[key] ?? _categories['lainnya']!;

  /// Semua kunci kategori yang dikenal, urutan sama dengan daftar sistem.
  static Iterable<String> get categoryKeys => _categories.keys;

  /// Jenis dompet (`accounts.type`).
  static String accountType(String type) => switch (type) {
    'bank' => bank,
    'ewallet' => smartphone,
    _ => cash,
  };
}

/// Satu-satunya cara menampilkan ikon di aplikasi. Default `chrome` (linear), karena paling banyak dipakai.
class BmkgIcon extends StatelessWidget {
  const BmkgIcon(this.name, {super.key, this.role = BmkgIconRole.chrome, this.size = 24, this.color, this.semanticLabel});

  final String name;
  final BmkgIconRole role;
  final double size;
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) =>
      SolarIcon(name, style: role.style, size: size, color: color ?? IconTheme.of(context).color ?? DefaultTextStyle.of(context).style.color, semanticLabel: semanticLabel);
}
