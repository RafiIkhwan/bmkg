import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bmkg/core/money.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/inbox/inbox_repository.dart';
import 'package:bmkg/features/notifications/notification_bridge.dart';
import 'package:bmkg/features/scan/scan_services.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bmkg/features/pockets/pockets_repository.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/auth/biometric.dart';
import 'package:bmkg/features/reports/reports_repository.dart';
import 'package:bmkg/features/settings/app_update_service.dart';
import 'package:bmkg/features/settings/daily_nudge.dart';
import 'package:bmkg/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show AsyncData;
import 'package:flutter_riverpod/misc.dart' show Override;

Account account(
  int id,
  String name,
  String type,
  String balance, {
  bool archived = false,
  String allocatedAmount = '0.00',
  String? unallocatedAmount,
  List<Map<String, dynamic>> pockets = const [],
}) => Account.fromJson({
  'id': id,
  'name': name,
  'type': type,
  'balance': balance,
  'allocatedAmount': allocatedAmount,
  'unallocatedAmount': unallocatedAmount ?? fromCents(toCents(balance) - toCents(allocatedAmount)),
  'pockets': pockets,
  'isArchived': archived,
});

Category category(int id, String name, String type, {String icon = 'lainnya', bool archived = false}) =>
    Category.fromJson({'id': id, 'name': name, 'type': type, 'icon': icon, 'isDefault': true, 'isArchived': archived});

Txn txn(
  int id,
  String type,
  String amount,
  int accountId, {
  int? categoryId,
  int? destinationAccountId,
  String adminFee = '0.00',
  String? note,
  String? merchant,
  String source = 'manual',
  int? pocketId,
  String pocketDeductionAmount = '0.00',
  bool hasReceipt = false,
  DateTime? at,
}) => Txn.fromJson({
  'id': id,
  'type': type,
  'amount': amount,
  'adminFee': adminFee,
  'accountId': accountId,
  'destinationAccountId': destinationAccountId,
  'categoryId': categoryId,
  'note': note,
  'merchant': merchant,
  'source': source,
  'pocketId': pocketId,
  'pocketDeductionAmount': pocketDeductionAmount,
  'hasReceipt': hasReceipt,
  'transactedAt': (at ?? DateTime.now()).toUtc().toIso8601String(),
});

/// Records Daily Nudge OS calls instead of touching the platform.
class FakeNudgeScheduler implements NudgeScheduler {
  FakeNudgeScheduler({this.granted = false, this.grantOnRequest = false});
  bool granted;
  bool grantOnRequest;
  Object? failSchedule;
  final calls = <String>[];

  @override
  Future<bool> hasPermission() async => granted;

  @override
  Future<bool> requestPermission() async {
    calls.add('request');
    return granted = grantOnRequest;
  }

  @override
  Future<void> scheduleDaily(int hour, int minute) async {
    if (failSchedule != null) throw failSchedule!;
    calls.add('schedule $hour:$minute');
  }

  @override
  Future<void> cancel() async => calls.add('cancel');

  @override
  Future<void> openSettings() async => calls.add('settings');
}

Map<String, dynamic> cashflowJson({
  String from = '2026-12-01',
  String to = '2026-12-31',
  String income = '0.00',
  String expense = '0.00',
  String? net,
  String? monthlySurplus,
  String? surplusSource,
  List<Map<String, dynamic>> categories = const [],
}) => {
  'period': {'from': from, 'to': to},
  'income': income,
  'expense': expense,
  'netSurplus': net ?? fromCents(toCents(income) - toCents(expense)),
  'monthlySurplus': monthlySurplus,
  'surplusSource': surplusSource,
  'categories': categories,
};

/// Biometric stand-in: disabled by default, so the gate never touches secure storage in tests.
class FakeBiometric implements BiometricService {
  FakeBiometric({this.on = false, this.ok = true, this.isSupported = true, this.failEnabled = false});
  bool on;
  bool ok;
  bool isSupported;
  bool failEnabled;
  int authenticateCalls = 0;
  @override
  Future<bool> get enabled async => failEnabled ? throw StateError('secure storage unavailable') : on;
  @override
  Future<bool> get supported async => isSupported;
  @override
  Future<bool> authenticate() async {
    authenticateCalls++;
    return ok;
  }

  @override
  Future<void> setEnabled(bool v) async => on = v;
}

/// Overrides that keep HomeShell's other tabs (Laporan, Pengaturan) off the network and the OS.
class MemoryUpdateStorage implements UpdateStorage {
  MemoryUpdateStorage([Map<String, String>? values]) : values = values ?? {};
  final Map<String, String> values;
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class FakeAppUpdateNative implements AppUpdateNative {
  FakeAppUpdateNative({this.canInstall = true});
  bool canInstall;
  final installedPaths = <String>[];
  var settingsOpened = 0;
  @override
  Future<bool> canInstallPackages() async => canInstall;
  @override
  Future<void> openInstallSettings() async => settingsOpened++;
  @override
  Future<void> installApk(String path) async => installedPaths.add(path);
}

/// Update service that never touches network/OS: throttle stamp is fresh, version is 1.0.1+2.
AppUpdateService fakeAppUpdateService({
  UpdateStorage? storage,
  AppUpdateNative? native,
  Dio? dio,
  InstalledVersion installed = const InstalledVersion('1.0.1', 2),
}) => AppUpdateService(
  dio: dio ?? Dio(),
  installedVersionLoader: () async => installed,
  tempDirProvider: () async => Directory.systemTemp,
  native: native ?? FakeAppUpdateNative(),
  storage: storage ?? MemoryUpdateStorage({AppUpdateService.lastCheckKey: '${DateTime.now().millisecondsSinceEpoch}'}),
);

List<Override> shellOverrides({NudgeScheduler? nudge, NotificationBridge? bridge, BiometricService? biometric}) => [
  appUpdateServiceProvider.overrideWithValue(fakeAppUpdateService()),
  biometricServiceProvider.overrideWithValue(biometric ?? FakeBiometric()),
  cashflowProvider.overrideWith((ref) => CashflowReport.fromJson(cashflowJson())),
  historyProvider.overrideWith(() => FixedHistory(const [])),
  nudgeSchedulerProvider.overrideWithValue(nudge ?? FakeNudgeScheduler()),
  notificationBridgeProvider.overrideWithValue(bridge ?? FakeNotificationBridge()),
];

/// Android listener stand-in: records calls and keeps the device buffer in memory.
class FakeNotificationBridge implements NotificationBridge {
  FakeNotificationBridge({
    this.supported = true,
    this.permissionGranted = false,
    this.connected = true,
    this.batteryOptimized = false,
    this.enabled = false,
    Set<String>? appIds,
    List<CapturedNotification>? buffer,
  }) : appIds = appIds ?? {},
       buffer = buffer ?? [];
  final bool supported;
  bool permissionGranted;
  bool connected;
  bool batteryOptimized;
  bool enabled;
  Set<String> appIds;
  final List<CapturedNotification> buffer;
  final calls = <String>[];
  final captured = StreamController<void>.broadcast();

  @override
  bool get isSupported => supported;

  @override
  Future<ListenerStatus> status() async => supported
      ? ListenerStatus(
          supported: true,
          permissionGranted: permissionGranted,
          connected: connected,
          batteryOptimized: batteryOptimized,
          enabled: enabled,
          appIds: {...appIds},
          buffered: buffer.length,
        )
      : const ListenerStatus(supported: false);

  @override
  Future<void> configure({required bool enabled, required Set<String> appIds}) async {
    calls.add('configure $enabled ${(appIds.toList()..sort()).join(',')}');
    this.enabled = enabled;
    this.appIds = {...appIds};
  }

  @override
  Future<void> openListenerSettings() async => calls.add('listenerSettings');

  @override
  Future<void> openBatterySettings() async => calls.add('batterySettings');

  @override
  Future<List<CapturedNotification>> buffered() async => [...buffer];

  @override
  Future<void> acknowledge(List<String> ids) async {
    calls.add('ack ${ids.join(',')}');
    buffer.removeWhere((n) => ids.contains(n.id));
  }

  @override
  Stream<void> get onCaptured => captured.stream;
}

CapturedNotification notif(String id, String packageName, String text, {String title = ''}) =>
    CapturedNotification(id: id, packageName: packageName, title: title, text: text, postedAt: DateTime(2026, 12, 12, 10));

Map<String, dynamic> inboxJson(
  int id, {
  String source = 'notification',
  String? sourceLabel = 'BCA',
  String? type = 'expense',
  String? amount = '25000.00',
  String? merchant = 'KOPI KENANGAN',
  String? note,
  int? accountId = 1,
  int? categoryId = 10,
  bool duplicate = false,
  bool hasReceipt = false,
  String? preview,
  DateTime? at,
}) => {
  'id': id,
  'source': source,
  'sourceApp': source == 'notification' ? 'bca' : null,
  'sourceLabel': source == 'notification' ? sourceLabel : null,
  'status': 'pending',
  'type': type,
  'amount': amount,
  'merchant': merchant,
  'note': note,
  'accountId': accountId,
  'categoryId': categoryId,
  'isPossibleDuplicate': duplicate,
  'hasReceipt': hasReceipt,
  'preview': preview,
  'transactedAt': (at ?? DateTime.now()).toUtc().toIso8601String(),
};

/// Inbox API stand-in: serves [items] and records approve/reject/upload calls.
class FakeInboxRepo extends InboxRepository {
  FakeInboxRepo([List<InboxItem>? items]) : items = items ?? [], super(Dio());
  List<InboxItem> items;
  final calls = <String>[];
  final approvals = <Map<String, dynamic>?>[];
  final uploads = <({String text, int? imageBytes})>[];

  /// Fails fetchPending.
  Object? failWith;

  /// Fails approve, reject and sendNotification.
  Object? failActionWith;
  Object? failUploadWith;
  Completer<List<InboxItem>>? hold;
  Uint8List receipt = Uint8List.fromList(tinyPng);
  Object? failReceiptWith;
  String notificationStatus = 'created';
  final sent = <CapturedNotification>[];

  @override
  Future<List<InboxItem>> fetchPending() async {
    if (hold != null) return hold!.future;
    if (failWith != null) throw failWith!;
    return [...items];
  }

  @override
  Future<void> approve(int id, [InboxApproval? edits]) async {
    if (failActionWith != null) throw failActionWith!;
    calls.add('approve $id');
    approvals.add(edits?.toJson());
    items = items.where((i) => i.id != id).toList();
  }

  @override
  Future<void> reject(int id) async {
    if (failActionWith != null) throw failActionWith!;
    calls.add('reject $id');
    items = items.where((i) => i.id != id).toList();
  }

  @override
  Future<InboxItem> uploadReceipt({required String text, Uint8List? image, String format = 'jpeg'}) async {
    uploads.add((text: text, imageBytes: image?.length));
    final failure = failUploadWith;
    if (failure != null) {
      failUploadWith = null;
      throw failure;
    }
    final item = InboxItem.fromJson(inboxJson(99, source: 'ocr', merchant: 'INDOMARET', accountId: null, hasReceipt: image != null));
    items = [item, ...items];
    return item;
  }

  @override
  Future<Uint8List> fetchReceipt(ReceiptRef r) async {
    calls.add('receipt ${r.transaction ? 'tx' : 'inbox'} ${r.id}');
    if (failReceiptWith != null) throw failReceiptWith!;
    return receipt;
  }

  @override
  Future<String> sendNotification(CapturedNotification n) async {
    if (failActionWith != null) throw failActionWith!;
    sent.add(n);
    return notificationStatus;
  }
}

/// 1x1 transparent PNG.
const tinyPng = [
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
];

/// Scan Nota without camera, ML Kit or the image codec.
class FakeScanServices implements ScanServices {
  FakeScanServices({this.cameraError, this.ocrText = 'INDOMARET\nTOTAL 22.500', this.compressed});
  Object? cameraError;
  Object? galleryError;
  bool torchWorks = true;
  String? galleryPath = '/tmp/gallery.jpg';
  String ocrText;
  Object? ocrError;
  Uint8List? compressed;
  final calls = <String>[];

  @override
  ReceiptCamera createCamera() => _FakeCamera(this);

  @override
  Future<String?> pickFromGallery() async {
    calls.add('gallery');
    if (galleryError != null) throw galleryError!;
    return galleryPath;
  }

  /// Holds OCR open so a test can see the staged loading.
  Completer<void>? ocrHold;

  @override
  Future<String> recognizeText(String path) async {
    calls.add('ocr $path');
    await ocrHold?.future;
    if (ocrError != null) throw ocrError!;
    return ocrText;
  }

  @override
  Future<Uint8List> compress(String path) async {
    calls.add('compress $path');
    return compressed ?? Uint8List.fromList(List.filled(320 * 1024, 7)..setAll(0, tinyPng));
  }

  @override
  Future<void> openAppSettings() async => calls.add('appSettings');
}

class _FakeCamera implements ReceiptCamera {
  _FakeCamera(this.services);
  final FakeScanServices services;

  @override
  Future<void> initialize() async {
    services.calls.add('camera');
    if (services.cameraError != null) throw services.cameraError!;
  }

  @override
  Widget buildPreview() => const ColoredBox(color: Color(0xFF333333), child: SizedBox.expand());

  @override
  Future<String> takePicture() async {
    services.calls.add('shutter');
    return '/tmp/capture.jpg';
  }

  @override
  Future<bool> setTorch(bool on) async {
    services.calls.add(on ? 'torch on' : 'torch off');
    return on && services.torchWorks;
  }

  @override
  Future<void> dispose() async {}
}

/// History that loads [items] without the network; `loadMore` still goes through the real controller.
class FixedHistory extends HistoryController {
  FixedHistory(this.items, {this.nextCursor});
  final List<Txn> items;
  final String? nextCursor;

  @override
  Future<HistoryState> build() async => HistoryState(items: items, nextCursor: nextCursor);
}

final testAccounts = [account(1, 'BCA', 'bank', '3000000.00'), account(2, 'GoPay', 'ewallet', '450000.00')];

final testCategories = [
  category(10, 'Makan & Minum', 'expense', icon: 'makan'),
  category(11, 'Belanja', 'expense', icon: 'belanja'),
  category(12, 'Biaya Admin', 'expense', icon: 'admin'),
  category(20, 'Uang Saku', 'income', icon: 'uang-saku'),
];

/// Signed in as "Dina Putri" without touching storage or the network.
class FakeAuth extends AuthController {
  @override
  Future<void> logout() async => state = const AsyncData(AuthState());

  @override
  Future<AuthState> build() async => const AuthState(
    user: AuthUser(id: 1, name: 'Dina Putri', email: 'dina@test.bmkg'),
  );
}

DashboardData dashboard({
  List<Txn> recent = const [],
  List<Account>? accounts,
  String total = '3450000.00',
  String allocated = '0.00',
  String? free,
  Map<String, dynamic>? priorityGoal,
  String? monthlySurplus,
  int pending = 0,
}) => DashboardData(
  summary: DashboardSummary.fromJson({
    'totalBalance': total,
    'allocated': allocated,
    'freeBalance': free ?? total,
    'monthlySurplus': monthlySurplus,
    'priorityGoal': priorityGoal,
    'recentTransactions': <Object>[],
    'pendingInboxCount': pending,
  })..recent.addAll(recent),
  accounts: accounts ?? testAccounts,
  categories: testCategories,
);

Map<String, dynamic> estimate(String status, {int? months, String? reachMonth, String? requiredMonthly, String? basis, bool exceedsSurplus = false}) => {
  'status': status,
  'months': months,
  'reachMonth': reachMonth,
  'requiredMonthly': requiredMonthly,
  'basis': basis,
  'exceedsSurplus': exceedsSurplus,
};

Map<String, dynamic> pocketJson(
  int id,
  String name, {
  String kind = 'goal',
  String allocated = '0.00',
  String? target,
  String? targetDate,
  bool priority = false,
  String status = 'active',
  Map<String, dynamic>? est,
  String? monthlyTarget,
  String? lockedAt,
  List<Map<String, dynamic>> accounts = const [],
}) => {
  'id': id,
  'name': name,
  'kind': kind,
  'allocatedAmount': allocated,
  'targetAmount': target,
  'monthlyTarget': monthlyTarget,
  'lockedAt': lockedAt,
  'accounts': accounts,
  'targetDate': targetDate,
  'isPriority': priority,
  'status': status,
  'estimate': est,
};

/// Figma SCR-06 · Default: Rp 4.850.000 real balance, Rp 2.500.000 allocated, Rp 860.000/mo surplus.
final laptopJson = pocketJson(
  1,
  'Laptop Baru',
  allocated: '1200000.00',
  target: '8000000.00',
  targetDate: '2027-08-31',
  priority: true,
  est: estimate('estimated', months: 8, reachMonth: '2027-08', requiredMonthly: '850000.00', basis: 'monthlyTarget'),
  accounts: [
    {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '1200000.00'},
  ],
);
final figmaPockets = [
  Pocket.fromJson(laptopJson),
  Pocket.fromJson(
    pocketJson(
      2,
      'Uang Makan Bulanan',
      kind: 'pocket',
      allocated: '800000.00',
      accounts: [
        {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '800000.00'},
      ],
    ),
  ),
  Pocket.fromJson(
    pocketJson(
      3,
      'Liburan Bali',
      allocated: '500000.00',
      target: '5000000.00',
      targetDate: '2027-06-30',
      est: estimate('insufficient', requiredMonthly: '750000.00', basis: 'monthlyTarget'),
      accounts: [
        {'accountId': 2, 'accountName': 'GoPay', 'allocatedAmount': '500000.00'},
      ],
    ),
  ),
];

PocketsData pocketsData({
  List<Pocket>? pockets,
  String total = '4850000.00',
  String allocated = '2500000.00',
  String? free,
  String? monthlySavingTarget = '500000.00',
  String? monthlySurplus,
  String? surplusSource,
}) => PocketsData(
  pockets ?? figmaPockets,
  PocketsSummary.fromJson({
    'totalBalance': total,
    'allocated': allocated,
    'freeBalance': free ?? fromCents(toCents(total) - toCents(allocated)),
    'monthlySavingTarget': monthlySavingTarget,
    'monthlySurplus': monthlySurplus,
    'surplusSource': surplusSource,
  }),
);
