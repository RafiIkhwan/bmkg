/// FR-006 priority apps. Package names must stay in sync with the server rule table
/// (apps/api/src/lib/parsers/notification-rules.ts).
class MonitoredApp {
  const MonitoredApp({required this.id, required this.label, required this.kind, required this.packages});
  final String id;
  final String label;

  /// "Bank" or "E-Wallet", shown under the name.
  final String kind;
  final List<String> packages;
}

const monitoredApps = [
  MonitoredApp(id: 'bca', label: 'BCA', kind: 'Bank', packages: ['com.bca', 'com.bca.mybca.omni.android']),
  MonitoredApp(id: 'mandiri', label: 'Mandiri', kind: 'Bank', packages: ['id.bmri.livin']),
  MonitoredApp(id: 'jago', label: 'Jago', kind: 'Bank', packages: ['com.jago.digitalBanking']),
  MonitoredApp(id: 'gopay', label: 'GoPay', kind: 'E-Wallet', packages: ['com.gojek.gopay', 'com.gojek.app']),
  MonitoredApp(id: 'ovo', label: 'OVO', kind: 'E-Wallet', packages: ['ovo.id']),
  MonitoredApp(id: 'dana', label: 'DANA', kind: 'E-Wallet', packages: ['id.dana']),
  MonitoredApp(id: 'shopeepay', label: 'ShopeePay', kind: 'E-Wallet', packages: ['com.shopee.id', 'com.shopeepay.id']),
];

MonitoredApp? appForPackage(String packageName) => monitoredApps.where((a) => a.packages.contains(packageName)).firstOrNull;

/// Every Android package of the selected app ids.
List<String> packagesOf(Iterable<String> appIds) => [
  for (final a in monitoredApps)
    if (appIds.contains(a.id)) ...a.packages,
];
