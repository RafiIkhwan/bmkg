import 'package:go_router/go_router.dart';

import '../../features/accounts/pages/accounts_page.dart';
import '../../features/ai_recommendation/pages/ai_recommendation_page.dart';
import '../../features/categories/pages/categories_page.dart';
import '../../features/dashboard/pages/dashboard_page.dart';
import '../../features/pockets/pages/pockets_page.dart';
import '../../features/reports/pages/reports_page.dart';
import '../../features/scan_receipt/pages/scan_receipt_page.dart';
import '../../features/settings/pages/settings_page.dart';
import '../../features/transactions/pages/add_transaction_page.dart';
import '../../features/transactions/pages/transaction_list_page.dart';
import '../../shared/widgets/app_shell.dart';
import 'app_routes.dart';

/// Konfigurasi navigasi aplikasi.
///
/// Tab utama (Home, Transaksi, Laporan, Pocket, Pengaturan) dibungkus
/// [AppShell] lewat [ShellRoute] agar bottom navigation & FAB tetap tampil.
/// Halaman lain (tambah transaksi, scan nota, kelola rekening/kategori,
/// AI recommendation) di-push penuh layar di atasnya.
final appRouter = GoRouter(
  initialLocation: AppRoutes.dashboard,
  routes: [
    ShellRoute(
      builder: (context, state, child) => AppShell(child: child),
      routes: [
        GoRoute(
          path: AppRoutes.dashboard,
          builder: (context, state) => const DashboardPage(),
        ),
        GoRoute(
          path: AppRoutes.transactions,
          builder: (context, state) => const TransactionListPage(),
        ),
        GoRoute(
          path: AppRoutes.reports,
          builder: (context, state) => const ReportsPage(),
        ),
        GoRoute(
          path: AppRoutes.pockets,
          builder: (context, state) => const PocketsPage(),
        ),
        GoRoute(
          path: AppRoutes.settings,
          builder: (context, state) => const SettingsPage(),
        ),
      ],
    ),
    GoRoute(
      path: AppRoutes.addTransaction,
      builder: (context, state) => const AddTransactionPage(),
    ),
    GoRoute(
      path: AppRoutes.scanReceipt,
      builder: (context, state) => const ScanReceiptPage(),
    ),
    GoRoute(
      path: AppRoutes.accounts,
      builder: (context, state) => const AccountsPage(),
    ),
    GoRoute(
      path: AppRoutes.categories,
      builder: (context, state) => const CategoriesPage(),
    ),
    GoRoute(
      path: AppRoutes.aiRecommendation,
      builder: (context, state) => const AiRecommendationPage(),
    ),
  ],
);
