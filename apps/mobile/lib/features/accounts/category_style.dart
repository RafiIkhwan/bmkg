import 'package:material_ui/material_ui.dart';

import '../../design_system/cards.dart';
import '../../design_system/icons.dart';
import '../../design_system/tokens.dart';
import 'accounts_repository.dart';

/// Foreground color of a category (for bars, legends, and donut segments). The API `icon` key maps to
/// a `category/<slug>` token slug; unknown keys (legacy custom categories) fall back to "Lainnya".
Color categoryColor(BuildContext context, String? iconKey) => context.bmkg.category(BmkgIcons.category(iconKey).slug).fg;

/// Solar icon (base name) for a category.
String categoryIconName(String? iconKey) => BmkgIcons.category(iconKey).icon;

/// Wallet type icon.
String accountIconName(AccountType type) => BmkgIcons.accountType(type.name);

/// Category icon badge (tinted squircle, `content`/duotone icon).
class CategoryBadge extends StatelessWidget {
  const CategoryBadge(this.iconKey, {super.key, this.size = 40});
  final String? iconKey;
  final double size;

  @override
  Widget build(BuildContext context) => BmkgIconBadge.category(context, iconKey, size: size);
}
