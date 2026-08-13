import 'package:flutter/material.dart';

import '../../../core/constants/app_colors.dart';

/// Placeholder untuk fitur roadmap: rekomendasi alokasi keuangan (mis.
/// skema 50/30/20) dan rekomendasi instrumen investasi berdasarkan
/// cashflow & data pribadi pengguna. Lihat README bagian "Rencana
/// Pengembangan (Roadmap)".
///
/// TODO: sambungkan ke layanan AI (mis. lewat backend yang memanggil LLM)
/// dengan input berupa ringkasan cashflow & pengkategorian pengguna.
class AiRecommendationPage extends StatelessWidget {
  const AiRecommendationPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('AI Recommendation')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.auto_awesome, size: 56, color: AppColors.primary),
              const SizedBox(height: 16),
              Text(
                'Segera Hadir',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              const Text(
                'Rekomendasi alokasi keuangan otomatis dan rekomendasi '
                'instrumen investasi yang disesuaikan dengan cashflow dan '
                'profil kamu, berdasarkan data pengkategorian transaksi.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
