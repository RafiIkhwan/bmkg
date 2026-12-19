import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';

import '../../design_system/buttons.dart';
import '../../design_system/feedback.dart';
import '../../design_system/sheets.dart';
import '../../design_system/theme.dart';
import '../../design_system/tokens.dart';
import 'app_update_service.dart';

/// Update sheet: changelog, download progress + cancel, verification, installer.
/// Mandatory sheets cannot be dismissed until an error gives the user a way out.
Future<void> showAppUpdateSheet(BuildContext context, {required AppUpdateService service, required UpdateManifest manifest, required bool mandatory}) async {
  // Sweep B4: drag/barrier lock follows the sheet phase live (busy or mandatory = locked),
  // and closing a non-mandatory sheet in idle/error records the dismissal however it was
  // closed (Nanti, drag, barrier) — except after a successful install hand-off.
  final guard = SheetGuardState(mandatory);
  var installed = false;
  await showBmkgGuardedBottomSheet<void>(
    context,
    guard: guard,
    builder: (_) => _AppUpdateSheet(service: service, manifest: manifest, mandatory: mandatory, guard: guard, onInstalled: () => installed = true),
  );
  if (!mandatory && !installed) await service.dismiss(manifest.latestBuildNumber);
}

enum _Phase { idle, downloading, verifying, permission, error }

class _AppUpdateSheet extends StatefulWidget {
  const _AppUpdateSheet({required this.service, required this.manifest, required this.mandatory, required this.guard, required this.onInstalled});
  final AppUpdateService service;
  final UpdateManifest manifest;
  final bool mandatory;
  final SheetGuardState guard;
  final VoidCallback onInstalled;

  @override
  State<_AppUpdateSheet> createState() => _AppUpdateSheetState();
}

class _AppUpdateSheetState extends State<_AppUpdateSheet> {
  _Phase _phase = _Phase.idle;
  String? _error;
  int _received = 0;
  int _total = -1;
  CancelToken? _cancel;
  bool _closing = false;

  bool get _busy => _phase == _Phase.downloading || _phase == _Phase.verifying;
  bool get _canClose => !widget.mandatory || _phase == _Phase.error || _phase == _Phase.permission;

  void _syncGuard() => widget.guard.value = _busy || !_canClose;

  /// Single-pop guard (sweep B4): double-tap Nanti/Tutup/success pops exactly once.
  void _close() {
    if (_closing || !mounted) return;
    _closing = true;
    Navigator.pop(context);
  }

  Future<void> _start() async {
    if (_busy) return;
    final cancel = CancelToken();
    setState(() {
      _phase = _Phase.downloading;
      _error = null;
      _received = 0;
      _total = -1;
      _cancel = cancel;
    });
    _syncGuard();
    try {
      await widget.service.downloadAndInstall(
        widget.manifest,
        cancelToken: cancel,
        onProgress: (received, total) {
          if (mounted) {
            setState(() {
              _received = received;
              _total = total;
            });
          }
        },
        onVerifying: () {
          if (mounted) setState(() => _phase = _Phase.verifying);
        },
      );
      widget.onInstalled();
      _close();
    } on UpdateFailure catch (e) {
      if (!mounted) return;
      setState(() {
        switch (e.kind) {
          case UpdateFailureKind.permissionNeeded:
            _phase = _Phase.permission;
          case UpdateFailureKind.cancelled:
            _phase = _Phase.idle;
          case UpdateFailureKind.downloadFailed:
            _phase = _Phase.error;
            _error = 'Unduhan gagal. Periksa koneksi lalu coba lagi.';
          case UpdateFailureKind.verificationFailed:
            _phase = _Phase.error;
            _error = 'File update tidak lolos verifikasi keamanan dan sudah dihapus.';
          case UpdateFailureKind.installerFailed:
            _phase = _Phase.error;
            _error = 'Installer tidak bisa dibuka. Coba lagi dari tombol Periksa Update.';
        }
      });
      _syncGuard();
    } catch (_) {
      // Sweep B1 sibling: no raw exception may leave the sheet busy-locked.
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _error = 'Unduhan gagal. Periksa koneksi lalu coba lagi.';
      });
      _syncGuard();
    }
  }

  Future<void> _openSettings() async {
    try {
      await widget.service.openInstallSettings();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _error = 'Installer tidak bisa dibuka. Coba lagi dari tombol Periksa Update.';
      });
      _syncGuard();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final percent = _total > 0 ? (_received * 100 ~/ _total).clamp(0, 100) : null;
    return PopScope(
      canPop: _canClose && !_busy,
      child: BmkgSheetBody(
        title: 'Update ke v${widget.manifest.latestVersion}',
        children: [
          if (widget.manifest.changelog.isEmpty)
            Text('Perbaikan dan peningkatan untuk BMKG.', style: BmkgText.body(c.textSecondary))
          else
            for (final item in widget.manifest.changelog)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('•  ', style: BmkgText.body(c.textSecondary)),
                    Expanded(child: Text(item, style: BmkgText.body(c.textSecondary))),
                  ],
                ),
              ),
          const SizedBox(height: 16),
          if (_phase == _Phase.permission) ...[
            BmkgCallout(
              tone: BmkgTone.warning,
              message: 'Izinkan BMKG memasang aplikasi dari sumber ini agar update bisa dipasang.',
              actionLabel: 'Buka Pengaturan',
              onAction: _openSettings,
            ),
            const SizedBox(height: 16),
          ],
          if (_phase == _Phase.error && _error != null) ...[BmkgCallout(tone: BmkgTone.error, message: _error!), const SizedBox(height: 16)],
          if (_busy) ...[
            Semantics(
              label: _phase == _Phase.verifying
                  ? 'Memverifikasi file'
                  : percent != null
                  ? 'Mengunduh update, $percent persen'
                  : 'Mengunduh update',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LinearProgressIndicator(value: _phase == _Phase.verifying || percent == null ? null : percent / 100),
                  const SizedBox(height: 8),
                  Text(
                    _phase == _Phase.verifying ? 'Memverifikasi file…' : 'Mengunduh update…${percent != null ? ' $percent%' : ''}',
                    style: BmkgText.caption(c.textSecondary, true),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            BmkgButton(label: 'Batal', variant: BmkgButtonVariant.secondary, onPressed: _phase == _Phase.downloading ? () => _cancel?.cancel() : null),
          ] else ...[
            BmkgButton(label: 'Update Sekarang', onPressed: _start),
            if (!widget.mandatory) ...[
              const SizedBox(height: 8),
              BmkgButton(label: 'Nanti', variant: BmkgButtonVariant.ghost, onPressed: _close),
            ] else if (_canClose) ...[
              const SizedBox(height: 8),
              BmkgButton(label: 'Tutup', variant: BmkgButtonVariant.ghost, onPressed: _close),
            ],
          ],
        ],
      ),
    );
  }
}
