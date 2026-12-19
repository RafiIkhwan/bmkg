import 'package:material_ui/material_ui.dart';

import 'buttons.dart';
import 'icons.dart';
import 'theme.dart';
import 'tokens.dart';

/// Standard BMKG bottom sheet: 24 top radius, drag handle, keyboard-safe, max 90% screen height.
/// Background follows `bottomSheetTheme` so theme changes interpolate smoothly.
Future<T?> showBmkgBottomSheet<T>(BuildContext context, {required WidgetBuilder builder, bool dismissible = true}) {
  final navigator = Navigator.of(context);
  return navigator.push(
    _BmkgSheetRoute<T>(
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: dismissible,
      enableDrag: dismissible,
      capturedThemes: InheritedTheme.capture(from: context, to: navigator.context),
      barrierLabel: MaterialLocalizations.of(context).scrimLabel,
      modalBarrierColor: Theme.of(context).bottomSheetTheme.modalBarrierColor ?? context.bmkg.bgScrim,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
      builder: (ctx) => _sheetChrome(ctx, builder(ctx)),
    ),
  );
}

/// Only the current sheet is painted. A parent form stays mounted, preserving
/// its input while a picker or confirmation temporarily takes its place.
class _BmkgSheetRoute<T> extends ModalBottomSheetRoute<T> {
  _BmkgSheetRoute({
    required super.builder,
    required super.isScrollControlled,
    super.useSafeArea,
    super.isDismissible,
    super.enableDrag,
    super.capturedThemes,
    super.barrierLabel,
    super.barrierOnTapHint,
    super.modalBarrierColor,
    super.constraints,
  });

  final _covered = ValueNotifier(false);

  @override
  bool didPop(T? result) {
    final popped = super.didPop(result);
    // Hide the departing sheet before the next action can present another one.
    if (popped) _covered.value = true;
    return popped;
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    super.didChangeNext(nextRoute);
    _covered.value = nextRoute != null;
  }

  @override
  void didPopNext(Route<dynamic> nextRoute) {
    super.didPopNext(nextRoute);
    if (nextRoute is TransitionRoute<dynamic>) {
      nextRoute.completed.then((_) {
        if (isActive && isCurrent) _covered.value = false;
      });
    } else {
      _covered.value = false;
    }
  }

  Widget _visibleWhenCurrent(Widget child) => ValueListenableBuilder<bool>(
    valueListenable: _covered,
    child: child,
    builder: (_, covered, child) => Offstage(offstage: covered, child: child),
  );

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      _visibleWhenCurrent(super.buildPage(context, animation, secondaryAnimation));

  @override
  Widget buildModalBarrier() => _visibleWhenCurrent(super.buildModalBarrier());

  @override
  void dispose() {
    _covered.dispose();
    super.dispose();
  }
}

Widget _sheetChrome(BuildContext context, Widget child, {ValueNotifier<bool>? dirty}) => Column(
  mainAxisSize: MainAxisSize.min,
  children: [
    GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragEnd: dirty == null
          ? null
          : (d) {
              if (dirty.value && (d.primaryVelocity ?? 0) > 250) Navigator.maybePop(context);
            },
      child: const SizedBox(width: double.infinity, child: Center(child: _Handle())),
    ),
    Flexible(child: child),
  ],
);

/// Unsaved-changes flag shared between a form and its sheet route. The form reports every change
/// (see [DirtyAwareBottomSheet]); the route reads it to guard drag/barrier dismissal via PopScope.
class SheetDirtyState extends ValueNotifier<bool> {
  SheetDirtyState() : super(false);
}

/// A form sheet without an `×` button: clean forms dismiss directly on slide-down or barrier tap,
/// while dirty forms intercept slide-down and barrier tap via `Navigator.maybePop` so
/// [DirtyAwareBottomSheet] asks before discarding unsaved edits.
Future<T?> showBmkgFormSheet<T>(BuildContext context, {required Widget Function(BuildContext, SheetDirtyState) builder}) {
  final dirty = SheetDirtyState();
  final navigator = Navigator.of(context);
  final localizations = MaterialLocalizations.of(context);
  final route = _DirtySheetRoute<T>(
    dirty: dirty,
    askOnBarrierTap: true,
    capturedThemes: InheritedTheme.capture(from: context, to: navigator.context),
    barrierLabel: localizations.scrimLabel,
    barrierOnTapHint: localizations.scrimOnTapHint(localizations.bottomSheetLabel),
    modalBarrierColor: Theme.of(context).bottomSheetTheme.modalBarrierColor ?? context.bmkg.bgScrim,
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
    builder: (ctx) => _sheetChrome(ctx, builder(ctx, dirty), dirty: dirty),
  );
  // Not disposed on pop: the exit animation still rebuilds the form after the future completes.
  return navigator.push(route);
}

/// Live lock flag for [showBmkgGuardedBottomSheet]: while true, drag/barrier dismissal is off.
class SheetGuardState extends ValueNotifier<bool> {
  SheetGuardState(super.value);
}

/// A bottom sheet whose drag/barrier dismissal follows [SheetGuardState] live (sweep B4):
/// the update sheet locks itself while downloading/verifying and unlocks on idle/error.
/// No close button is added; back handling stays with the child's PopScope.
Future<T?> showBmkgGuardedBottomSheet<T>(BuildContext context, {required SheetGuardState guard, required WidgetBuilder builder}) {
  final navigator = Navigator.of(context);
  final localizations = MaterialLocalizations.of(context);
  final route = _DirtySheetRoute<T>(
    dirty: guard,
    askOnBarrierTap: false,
    capturedThemes: InheritedTheme.capture(from: context, to: navigator.context),
    barrierLabel: localizations.scrimLabel,
    barrierOnTapHint: localizations.scrimOnTapHint(localizations.bottomSheetLabel),
    modalBarrierColor: Theme.of(context).bottomSheetTheme.modalBarrierColor ?? context.bmkg.bgScrim,
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
    builder: (ctx) => _sheetChrome(ctx, builder(ctx)),
  );
  return navigator.push(route);
}

class _DirtySheetRoute<T> extends _BmkgSheetRoute<T> {
  _DirtySheetRoute({
    required this.dirty,
    required this.askOnBarrierTap,
    required super.builder,
    super.capturedThemes,
    super.barrierLabel,
    super.barrierOnTapHint,
    super.modalBarrierColor,
    super.constraints,
  }) : super(isScrollControlled: true, useSafeArea: true) {
    dirty.addListener(_onDirty);
  }
  final ValueNotifier<bool> dirty;
  final bool askOnBarrierTap;

  void _onDirty() {
    changedInternalState();
    changedExternalState();
  }

  @override
  bool get enableDrag => !dirty.value;
  @override
  bool get isDismissible => askOnBarrierTap || !dirty.value;
  @override
  bool get barrierDismissible => askOnBarrierTap || !dirty.value;

  @override
  void dispose() {
    dirty.removeListener(_onDirty);
    super.dispose();
  }
}

class _Handle extends StatelessWidget {
  const _Handle();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 4),
    child: Container(
      width: 36,
      height: 4,
      decoration: BoxDecoration(color: context.bmkg.borderControl, borderRadius: BorderRadius.circular(2)),
    ),
  );
}

/// Form sheet content scaffold: title (plus optional [trailing] action), fields, keyboard-safe padding.
class BmkgSheetBody extends StatelessWidget {
  const BmkgSheetBody({super.key, required this.title, required this.children, this.formKey, this.trailing});

  final String title;
  final List<Widget> children;
  final GlobalKey<FormState>? formKey;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    // SingleChildScrollView (not ListView): when content fits, it won't steal drag-to-dismiss from the sheet.
    final list = SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(header: true, child: Text(title, style: BmkgText.headingSection(c.textPrimary))),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: formKey == null ? list : Form(key: formKey, child: list),
      ),
    );
  }
}

/// Tier 4: thumb-zone confirmation for important/destructive actions (delete tx, sign out, archive wallet, ...).
/// Returns true if confirmed; dismissing via `Batal`, swipe, or barrier tap returns false.
Future<bool> showBmkgConfirmSheet(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Batal',
  bool destructive = false,
  String? icon,
}) async {
  final result = await showBmkgBottomSheet<bool>(
    context,
    builder: (ctx) => BmkgConfirmSheetBody(
      title: title,
      message: message,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      destructive: destructive,
      icon: icon ?? (destructive ? BmkgIcons.trash : BmkgIcons.infoCircle),
      onConfirm: () => Navigator.of(ctx).pop(true),
      onCancel: () => Navigator.of(ctx).pop(false),
    ),
  );
  return result ?? false;
}

/// Single-action alert sheet (e.g. rejecting a transaction that would make balance negative).
Future<void> showBmkgAlertSheet(
  BuildContext context, {
  required String title,
  required String message,
  String buttonLabel = 'Mengerti',
  bool destructive = true,
  String icon = BmkgIcons.dangerTriangle,
}) => showBmkgBottomSheet<void>(
  context,
  builder: (ctx) {
    final c = ctx.bmkg;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  color: destructive ? c.expenseBg : c.warningBg,
                  shape: ContinuousRectangleBorder(borderRadius: BorderRadius.circular(22)),
                ),
                child: ExcludeSemantics(
                  child: BmkgIcon(icon, role: BmkgIconRole.content, size: 28, color: destructive ? c.expenseText : c.warningText),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(title, textAlign: TextAlign.center, style: BmkgText.headingSection(c.textPrimary)),
            const SizedBox(height: 6),
            Text(message, textAlign: TextAlign.center, style: BmkgText.body(c.textSecondary)),
            const SizedBox(height: 24),
            BmkgButton(label: buttonLabel, onPressed: () => Navigator.of(ctx).pop()),
          ],
        ),
      ),
    );
  },
);

/// Content body of [showBmkgConfirmSheet]; split out so it can be rendered directly (Figma/tests).
class BmkgConfirmSheetBody extends StatelessWidget {
  const BmkgConfirmSheetBody({
    super.key,
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.cancelLabel,
    required this.destructive,
    required this.icon,
    required this.onConfirm,
    required this.onCancel,
  });

  final String title;
  final String message;
  final String confirmLabel;
  final String cancelLabel;
  final bool destructive;
  final String icon;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  color: destructive ? c.expenseBg : c.brandSoft,
                  shape: ContinuousRectangleBorder(borderRadius: BorderRadius.circular(22)),
                ),
                child: ExcludeSemantics(
                  child: BmkgIcon(icon, role: BmkgIconRole.content, size: 28, color: destructive ? c.expenseText : c.brandPrimary),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(title, textAlign: TextAlign.center, style: BmkgText.headingSection(c.textPrimary)),
            const SizedBox(height: 6),
            Text(message, textAlign: TextAlign.center, style: BmkgText.body(c.textSecondary)),
            const SizedBox(height: 24),
            BmkgButton(label: confirmLabel, onPressed: onConfirm, variant: destructive ? BmkgButtonVariant.destructive : BmkgButtonVariant.primary),
            const SizedBox(height: 8),
            BmkgButton(label: cancelLabel, onPressed: onCancel, variant: BmkgButtonVariant.ghost),
          ],
        ),
      ),
    );
  }
}

/// The sole centered dialog: Session Expired (401). Non-dismissible; single `Masuk Lagi` button.
Future<void> showBmkgSessionExpiredModal(BuildContext context, {required VoidCallback onLogin}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  barrierColor: context.bmkg.bgScrim,
  builder: (ctx) {
    final c = ctx.bmkg;
    return PopScope(
      canPop: false,
      child: Dialog(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  color: c.brandSoft,
                  shape: ContinuousRectangleBorder(borderRadius: BorderRadius.circular(26)),
                ),
                child: ExcludeSemantics(
                  child: BmkgIcon(BmkgIcons.lockKeyhole, role: BmkgIconRole.content, size: 32, color: c.brandPrimary),
                ),
              ),
              const SizedBox(height: 16),
              Text('Sesi kamu berakhir', textAlign: TextAlign.center, style: BmkgText.headingScreen(c.textPrimary)),
              const SizedBox(height: 8),
              Text(
                'Demi keamanan data keuanganmu, silakan masuk lagi. Kamu akan kembali ke layar ini setelah masuk.',
                textAlign: TextAlign.center,
                style: BmkgText.body(c.textSecondary),
              ),
              const SizedBox(height: 24),
              BmkgButton(
                label: 'Masuk Lagi',
                onPressed: () {
                  Navigator.pop(ctx);
                  onLogin();
                },
              ),
            ],
          ),
        ),
      ),
    );
  },
);

/// Reports [dirty] to the sheet route (drag/barrier off while dirty) and asks before a back or
/// close-button pop discards unsaved changes. [state] is null only outside [showBmkgFormSheet].
class DirtyAwareBottomSheet extends StatefulWidget {
  const DirtyAwareBottomSheet({super.key, required this.dirty, required this.child, this.state});
  final bool dirty;
  final SheetDirtyState? state;
  final Widget child;
  @override
  State<DirtyAwareBottomSheet> createState() => _DirtyAwareBottomSheetState();
}

class _DirtyAwareBottomSheetState extends State<DirtyAwareBottomSheet> {
  bool _asking = false;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    if (state != null && state.value != widget.dirty) {
      // After this frame: flipping the route mid-build would rebuild it during its own build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && state.value != widget.dirty) state.value = widget.dirty;
      });
    }
    return PopScope(
      canPop: !widget.dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _asking) return;
        _asking = true;
        try {
          final discard = await showBmkgConfirmSheet(
            context,
            title: 'Buang perubahan?',
            message: 'Perubahan yang belum disimpan akan hilang.',
            confirmLabel: 'Buang',
            cancelLabel: 'Lanjut Edit',
            destructive: true,
          );
          if (discard && context.mounted) Navigator.of(context).pop();
        } finally {
          _asking = false;
        }
      },
      child: widget.child,
    );
  }
}
