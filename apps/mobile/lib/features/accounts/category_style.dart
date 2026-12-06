import 'package:material_ui/material_ui.dart';

import '../../design_system/cards.dart';
import '../../design_system/icons.dart';
import '../../design_system/tokens.dart';
import 'accounts_repository.dart';

/// Warna latar-depan satu kategori (untuk bar, legenda, dan segmen donut). Kunci `icon` dari API dipetakan ke
/// slug token `category/<slug>`; kunci tak dikenal (kategori kustom lama) jatuh ke "Lainnya".
Color categoryColor(BuildContext context, String? iconKey) => context.bmkg.category(BmkgIcons.category(iconKey).slug).fg;

/// Ikon Solar (nama dasar) satu kategori.
String categoryIconName(String? iconKey) => BmkgIcons.category(iconKey).icon;

/// Ikon jenis dompet.
String accountIconName(AccountType type) => BmkgIcons.accountType(type.name);

/// Badge ikon kategori (squircle bertint, ikon `content`/duotone).
class CategoryBadge extends StatelessWidget {
  const CategoryBadge(this.iconKey, {super.key, this.size = 40});
  final String? iconKey;
  final double size;

  @override
  Widget build(BuildContext context) => BmkgIconBadge.category(context, iconKey, size: size);
}
