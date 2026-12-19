import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/money.dart';
import 'buttons.dart';
import 'controls.dart';
import 'icons.dart';
import 'theme.dart';
import 'tokens.dart';

/// Live "1.500.000" grouping for a digits-only amount field.
class ThousandsFormatter extends TextInputFormatter {
  /// DECIMAL(15,2) fits 13 integer digits.
  ThousandsFormatter({this.maxDigits = 13});
  final int maxDigits;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.replaceFirst(RegExp(r'^0+'), '').length > maxDigits) return oldValue;
    final text = digits.isEmpty ? '' : groupThousands(digits.replaceFirst(RegExp(r'^0+(?=\d)'), ''));
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// Inline error row: `emphasis` icon + text (errors do not rely on color alone).
class BmkgFieldError extends StatelessWidget {
  const BmkgFieldError(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Semantics(
        liveRegion: true,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: BmkgIcon(BmkgIcons.dangerTriangle, role: BmkgIconRole.emphasis, size: 16, color: c.expenseText),
            ),
            const SizedBox(width: 6),
            Expanded(child: Text(message, style: BmkgText.caption(c.expenseText))),
          ],
        ),
      ),
    );
  }
}

/// BMKG text field: top label, `border/control` (3:1) border, `brand/primary` focus, inline error.
/// Supports `Form` via [validator]; [errorText] is for server errors (e.g. `field` from the API contract).
class BmkgTextField extends StatelessWidget {
  const BmkgTextField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.helper,
    this.errorText,
    this.validator,
    this.obscure = false,
    this.keyboardType,
    this.textInputAction = TextInputAction.next,
    this.autofillHints,
    this.enabled = true,
    this.readOnly = false,
    this.textCapitalization = TextCapitalization.none,
    this.onSubmitted,
    this.onChanged,
    this.inputFormatters,
    this.maxLength,
    this.suffix,
    this.prefix,
    this.focusNode,
    this.autofocus = false,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final String? helper;
  final String? errorText;
  final FormFieldValidator<String>? validator;
  final bool obscure;
  final TextInputType? keyboardType;
  final TextInputAction textInputAction;
  final Iterable<String>? autofillHints;
  final bool enabled;
  final bool readOnly;
  final TextCapitalization textCapitalization;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final List<TextInputFormatter>? inputFormatters;
  final int? maxLength;
  final Widget? suffix;
  final Widget? prefix;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    OutlineInputBorder border(Color color, [double w = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(BmkgRadius.r12),
      borderSide: BorderSide(color: color, width: w),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: BmkgText.caption(c.textSecondary)),
        const SizedBox(height: 8),
        TextFormField(
          controller: controller,
          focusNode: focusNode,
          autofocus: autofocus,
          obscureText: obscure,
          keyboardType: keyboardType,
          textInputAction: textInputAction,
          autofillHints: autofillHints,
          enabled: enabled,
          readOnly: readOnly,
          textCapitalization: textCapitalization,
          validator: validator,
          onFieldSubmitted: onSubmitted,
          onChanged: onChanged,
          inputFormatters: inputFormatters,
          maxLength: maxLength,
          style: BmkgText.body(enabled ? c.textPrimary : c.textDisabled),
          // Inline error = icon + text (BmkgFieldError), not plain errorText; `Form` validator uses errorBuilder.
          errorBuilder: (_, message) => BmkgFieldError(message),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: BmkgText.body(c.textMuted),
            helper: errorText == null && helper != null ? Padding(padding: const EdgeInsets.only(top: 6), child: Text(helper!, style: BmkgText.caption(c.textSecondary))) : null,
            error: errorText == null ? null : BmkgFieldError(errorText!),
            counterText: '',
            filled: true,
            fillColor: enabled ? c.bgSurface : c.bgSubtle,
            prefixIcon: prefix,
            suffixIcon: suffix,
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            border: border(c.borderSubtle),
            enabledBorder: border(c.borderSubtle),
            disabledBorder: border(c.borderSubtle),
            focusedBorder: border(c.brandPrimary, 2),
            errorBorder: border(c.expenseText),
            focusedErrorBorder: border(c.expenseText, 2),
          ),
        ),
      ],
    );
  }
}

/// Password field with eye toggle (show/hide). Used on Login, Activation, Reset, Change Password.
class BmkgPasswordField extends StatefulWidget {
  const BmkgPasswordField({
    super.key,
    required this.controller,
    this.label = 'Kata Sandi',
    this.hint,
    this.helper,
    this.errorText,
    this.validator,
    this.textInputAction = TextInputAction.done,
    this.autofillHints = const [AutofillHints.password],
    this.onSubmitted,
    this.onChanged,
    this.enabled = true,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final String? helper;
  final String? errorText;
  final FormFieldValidator<String>? validator;
  final TextInputAction textInputAction;
  final Iterable<String>? autofillHints;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final bool enabled;

  @override
  State<BmkgPasswordField> createState() => _BmkgPasswordFieldState();
}

class _BmkgPasswordFieldState extends State<BmkgPasswordField> {
  bool _visible = false;

  @override
  Widget build(BuildContext context) => BmkgTextField(
    label: widget.label,
    controller: widget.controller,
    hint: widget.hint,
    helper: widget.helper,
    errorText: widget.errorText,
    validator: widget.validator,
    obscure: !_visible,
    enabled: widget.enabled,
    textInputAction: widget.textInputAction,
    autofillHints: widget.autofillHints,
    onSubmitted: widget.onSubmitted,
    onChanged: widget.onChanged,
    keyboardType: TextInputType.visiblePassword,
    suffix: BmkgIconButton(
      icon: _visible ? BmkgIcons.eyeClosed : BmkgIcons.eye,
      iconSize: 22,
      semanticLabel: _visible ? 'Sembunyikan kata sandi' : 'Tampilkan kata sandi',
      onPressed: widget.enabled ? () => setState(() => _visible = !_visible) : null,
    ),
  );
}

/// Rupiah amount field in bottom sheets: `Rp` prefix, live thousand grouping, clear `×` button, optional presets,
/// and an iOS `Selesai` toolbar above the numeric keyboard (which lacks a done key).
class BmkgAmountField extends StatefulWidget {
  const BmkgAmountField({
    super.key,
    required this.controller,
    this.label = 'Nominal',
    this.errorText,
    this.validator,
    this.presets = const [],
    this.onChanged,
    this.textInputAction = TextInputAction.done,
    this.onSubmitted,
    this.autofocus = false,
    this.enabled = true,
  });

  final TextEditingController controller;
  final String label;
  final String? errorText;
  final FormFieldValidator<String>? validator;

  /// Contextual quick chips, e.g. `+10rb`, `25%`, `Maks`. Tapping invokes [BmkgAmountPreset.apply].
  final List<BmkgAmountPreset> presets;
  final ValueChanged<String>? onChanged;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;
  final bool enabled;

  @override
  State<BmkgAmountField> createState() => _BmkgAmountFieldState();
}

/// Preset chip: [apply] receives the current digits ("" if empty) and returns the new digits.
class BmkgAmountPreset {
  const BmkgAmountPreset(this.label, this.apply);
  final String label;
  final String Function(String currentDigits) apply;
}

class _BmkgAmountFieldState extends State<BmkgAmountField> {
  final _focus = FocusNode();
  OverlayEntry? _doneBar;

  bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_syncDoneBar);
    widget.controller.addListener(_rebuild);
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  void _syncDoneBar() {
    if (!_isIos) return;
    if (_focus.hasFocus && _doneBar == null) {
      _doneBar = OverlayEntry(builder: (ctx) => _IosDoneBar(onDone: _focus.unfocus));
      Overlay.of(context).insert(_doneBar!);
    } else if (!_focus.hasFocus) {
      _removeBar();
    }
  }

  void _removeBar() {
    _doneBar?.remove();
    _doneBar = null;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_rebuild);
    _focus.removeListener(_syncDoneBar);
    _removeBar();
    _focus.dispose();
    super.dispose();
  }

  void _setDigits(String digits) {
    final text = digits.isEmpty ? '' : groupThousands(digits.replaceFirst(RegExp(r'^0+(?=\d)'), ''));
    widget.controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    widget.onChanged?.call(text);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final hasText = widget.controller.text.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BmkgTextField(
          label: widget.label,
          controller: widget.controller,
          focusNode: _focus,
          hint: '0',
          errorText: widget.errorText,
          validator: widget.validator,
          enabled: widget.enabled,
          autofocus: widget.autofocus,
          keyboardType: TextInputType.number,
          textInputAction: widget.textInputAction,
          onSubmitted: widget.onSubmitted,
          onChanged: widget.onChanged,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, ThousandsFormatter()],
          prefix: Padding(
            padding: const EdgeInsets.only(left: 14, right: 8),
            child: Align(widthFactor: 1, child: Text('Rp', style: BmkgText.bodyStrong(c.textSecondary))),
          ),
          suffix: hasText ? BmkgIconButton(icon: BmkgIcons.closeCircle, iconSize: 20, semanticLabel: 'Hapus nominal', onPressed: () => _setDigits('')) : null,
        ),
        if (widget.presets.isNotEmpty) ...[
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            children: [for (final p in widget.presets) BmkgPillChip(label: p.label, onTap: widget.enabled ? () => _setDigits(p.apply(widget.controller.text.replaceAll('.', ''))) : null)],
          ),
        ],
      ],
    );
  }
}

/// Borderless TextField decoration for inputs already inside their own bordered container (amount, admin fee).
/// `InputDecoration.collapsed` alone is insufficient: the theme's `focusedBorder` still draws a second inner frame.
InputDecoration bmkgBareInputDecoration(String hint, TextStyle hintStyle) => InputDecoration(
  border: InputBorder.none,
  enabledBorder: InputBorder.none,
  focusedBorder: InputBorder.none,
  disabledBorder: InputBorder.none,
  filled: false,
  isCollapsed: true,
  hintText: hint,
  hintStyle: hintStyle,
);

/// `Selesai` bar pinned above the iOS keyboard.
class _IosDoneBar extends StatelessWidget {
  const _IosDoneBar({required this.onDone});
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return Positioned(
      left: 0,
      right: 0,
      bottom: MediaQuery.viewInsetsOf(context).bottom,
      child: Material(
        color: c.bgSurfaceElevated,
        elevation: 4,
        child: SizedBox(
          height: 44,
          child: Align(
            alignment: Alignment.centerRight,
            child: TextButton(onPressed: onDone, child: const Text('Selesai')),
          ),
        ),
      ),
    );
  }
}

/// Picker field that opens a bottom sheet (Wallet, Type, Frequency...). `chrome` chevron on the right.
class BmkgPickerField extends StatelessWidget {
  const BmkgPickerField({super.key, required this.label, required this.value, required this.onTap, this.placeholder = 'Pilih', this.errorText, this.leading, this.onClear, this.clearLabel = 'Hapus pilihan'});

  final String label;
  final String? value;
  final VoidCallback? onTap;
  final String placeholder;
  final String? errorText;
  final Widget? leading;
  final VoidCallback? onClear;
  final String clearLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    final shown = value ?? placeholder;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: BmkgText.caption(c.textSecondary)),
        const SizedBox(height: 8),
        Semantics(
          button: onTap != null,
          enabled: onTap != null,
          label: '$label, $shown',
          // Sweep C1 sibling: the clear button keeps its own semantics node instead of
          // being swallowed by excludeSemantics, so 'Hapus tanggal' is reachable.
          explicitChildNodes: true,
          onTap: onTap,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: BmkgSpace.tap),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: onTap == null ? c.bgSubtle : c.bgSurface,
                borderRadius: BorderRadius.circular(BmkgRadius.r12),
                border: Border.all(color: errorText == null ? c.borderSubtle : c.expenseText, width: errorText == null ? 1 : 1.5),
              ),
              child: Row(
                children: [
                  if (leading != null) ...[ExcludeSemantics(child: leading!), const SizedBox(width: 10)],
                  Expanded(
                    child: ExcludeSemantics(
                      child: Text(shown, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.body(value == null ? c.textMuted : c.textPrimary)),
                    ),
                  ),
                  if (onTap != null && onClear != null && value != null)
                    Semantics(
                      button: true,
                      label: clearLabel,
                      excludeSemantics: true,
                      onTap: onClear,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: onClear,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          child: BmkgIcon(BmkgIcons.closeCircle, size: 18, color: c.textMuted),
                        ),
                      ),
                    ),
                  ExcludeSemantics(child: BmkgIcon(BmkgIcons.altArrowDown, size: 20, color: c.textSecondary)),
                ],
              ),
            ),
          ),
        ),
        if (errorText != null) BmkgFieldError(errorText!),
      ],
    );
  }
}

/// 160x52 selector card for Category and Wallet on `SCR-03`: micro-label, value, chevron.
/// [auto] marks an auto-filled category ("Kategori · Auto" with sparkles icon).
class BmkgSelectorCard extends StatelessWidget {
  const BmkgSelectorCard({super.key, required this.label, required this.value, required this.onTap, this.leading, this.auto = false});

  final String label;
  final String value;
  final VoidCallback? onTap;
  final Widget? leading;
  final bool auto;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return Semantics(
      button: true,
      label: '$label${auto ? ', otomatis' : ''}, $value',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52), // grows with text scale instead of overflowing
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: c.bgSurface,
            borderRadius: BorderRadius.circular(BmkgRadius.r12),
            border: Border.all(color: c.borderSubtle),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (auto) ...[BmkgIcon(BmkgIcons.sparkles, role: BmkgIconRole.content, size: 12, color: c.brandPrimary), const SizedBox(width: 4)],
                  Flexible(
                    child: Text(auto ? '$label · Auto' : label, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.caption(c.textSecondary)),
                  ),
                ],
              ),
              Row(
                children: [
                  if (leading != null) ...[leading!, const SizedBox(width: 6)],
                  Expanded(
                    child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: BmkgText.bodyStrong(c.textPrimary)),
                  ),
                  BmkgIcon(BmkgIcons.altArrowDown, size: 18, color: c.textSecondary),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 48dp date pill beside Note: linear calendar icon + `Hari ini` / `4 Des`.
class BmkgDatePill extends StatelessWidget {
  const BmkgDatePill({super.key, required this.label, required this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.bmkg;
    return Semantics(
      button: true,
      label: 'Tanggal, $label',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: BmkgSpace.tap,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: c.bgSurface,
            borderRadius: BorderRadius.circular(BmkgRadius.r12),
            border: Border.all(color: c.borderSubtle),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              BmkgIcon(BmkgIcons.calendar, size: 20, color: c.brandPrimary),
              const SizedBox(width: 6),
              Text(label, style: BmkgText.bodyStrong(c.textPrimary, true)),
            ],
          ),
        ),
      ),
    );
  }
}
