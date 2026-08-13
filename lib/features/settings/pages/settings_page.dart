import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/app_routes.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Pengaturan')),
      body: ListView(
        children: [
          const _SectionHeader('Data Keuangan'),
          ListTile(
            leading: const Icon(Icons.account_balance_wallet_outlined),
            title: const Text('Kelola Rekening'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(AppRoutes.accounts),
          ),
          ListTile(
            leading: const Icon(Icons.category_outlined),
            title: const Text('Kelola Kategori'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(AppRoutes.categories),
          ),
          const _SectionHeader('Otomatisasi'),
          ListTile(
            leading: const Icon(Icons.notifications_active_outlined),
            title: const Text('Baca Notifikasi Otomatis'),
            subtitle: const Text('Deteksi transaksi dari notifikasi e-wallet/bank (Android)'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Fitur ini belum aktif — lihat core/services/notification_listener_service.dart'),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.auto_awesome_outlined),
            title: const Text('AI Recommendation'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(AppRoutes.aiRecommendation),
          ),
          const _SectionHeader('Lainnya'),
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('Tentang BMKG'),
            subtitle: Text('Bisa Mengatur Keuangan Genz · v0.1.0'),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        title,
        style: Theme.of(context)
            .textTheme
            .labelMedium
            ?.copyWith(color: Theme.of(context).colorScheme.primary),
      ),
    );
  }
}
