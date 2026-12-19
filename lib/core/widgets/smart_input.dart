import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../text_direction.dart';

/// A semantic input kind, rather than a screen-owned direction override.
enum InputContent { text, identifier }

/// The only editable-text direction policy in the app. Decorations/icons remain
/// in UI order; identifiers render LTR at the UI start. Empty/cleared fields use
/// UI direction. Listening never rewrites selection or an IME composing range.
class SmartInput extends StatefulWidget {
  const SmartInput({
    super.key,
    this.controller,
    this.initialValue,
    this.focusNode,
    this.content = InputContent.text,
    this.decoration = const InputDecoration(),
    this.style,
    this.keyboardType,
    this.textInputAction,
    this.autofillHints,
    this.inputFormatters,
    this.onChanged,
    this.onSubmitted,
    this.onEditingComplete,
    this.enabled,
    this.readOnly = false,
    this.autofocus = false,
    this.obscureText = false,
    this.autocorrect,
    this.enableSuggestions = true,
    this.minLines,
    this.maxLines = 1,
    this.maxLength,
    this.textAlignVertical,
    this.expands = false,
    this.scrollPadding = const EdgeInsets.all(20),
    this.textCapitalization = TextCapitalization.none,
    this.validator,
    this.autovalidateMode,
  });
  final TextEditingController? controller;
  final String? initialValue;
  final FocusNode? focusNode;
  final InputContent content;
  final InputDecoration? decoration;
  final TextStyle? style;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onChanged, onSubmitted;
  final VoidCallback? onEditingComplete;
  final bool? enabled, autocorrect;
  final bool readOnly, autofocus, obscureText, enableSuggestions, expands;
  final int? minLines, maxLines, maxLength;
  final TextAlignVertical? textAlignVertical;
  final EdgeInsets scrollPadding;
  final TextCapitalization textCapitalization;
  final FormFieldValidator<String>? validator;
  final AutovalidateMode? autovalidateMode;
  @override
  State<SmartInput> createState() => _SmartInputState();
}

class _SmartInputState extends State<SmartInput> {
  static final _arabicDigits = RegExp(r'[\u0660-\u0669\u06f0-\u06f9]');
  TextEditingController? _owned;
  TextEditingController? _attached;
  late TextDirection _uiDir = TextDirection.ltr;
  late TextDirection _direction = TextDirection.ltr;
  late TextAlign _alignment = TextAlign.start;
  late final List<TextInputFormatter> _formatters = [
    TextInputFormatter.withFunction(_formatEdit),
  ];

  TextEditingController get _controller =>
      widget.controller ?? (_owned ??= TextEditingController(text: widget.initialValue));

  bool get _isTechnical =>
      widget.content == InputContent.identifier ||
      widget.obscureText ||
      widget.keyboardType == TextInputType.emailAddress ||
      widget.keyboardType == TextInputType.url ||
      widget.keyboardType == TextInputType.number ||
      widget.keyboardType == TextInputType.phone;

  (TextDirection, TextAlign) _computeLayout(String text, TextDirection ui) {
    final technical = _isTechnical;
    final direction = text.isEmpty
        ? ui
        : technical
        ? TextDirection.ltr
        : contentDirection(text, ui);
    final alignment = technical && text.isNotEmpty && direction != ui ? TextAlign.end : TextAlign.start;
    return (direction, alignment);
  }

  void _attachController() {
    final next = _controller;
    if (identical(_attached, next)) return;
    _attached?.removeListener(_onTextChanged);
    _attached = next;
    _attached!.addListener(_onTextChanged);
  }

  void _onTextChanged() {
    final (dir, align) = _computeLayout(_controller.text, _uiDir);
    if (dir != _direction || align != _alignment) {
      setState(() {
        _direction = dir;
        _alignment = align;
      });
    }
  }

  TextEditingValue _formatEdit(TextEditingValue oldValue, TextEditingValue newValue) {
    // Do not truncate, filter or rewrite an in-progress IME composition.
    if (newValue.composing.isValid && !newValue.composing.isCollapsed) return newValue;
    var next = newValue;
    if (widget.keyboardType == TextInputType.number) {
      final normalized = next.text.replaceAllMapped(_arabicDigits, (m) {
        final code = m[0]!.codeUnitAt(0);
        return '${code - (code >= 0x6f0 ? 0x6f0 : 0x660)}';
      });
      next = next.copyWith(text: normalized);
    }
    for (final formatter in widget.inputFormatters ?? const <TextInputFormatter>[]) {
      next = formatter.formatEditUpdate(oldValue, next);
    }
    return next;
  }

  @override
  void initState() {
    super.initState();
    _attachController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _uiDir = Directionality.of(context);
    final (dir, align) = _computeLayout(_controller.text, _uiDir);
    _direction = dir;
    _alignment = align;
  }

  @override
  void didUpdateWidget(SmartInput old) {
    super.didUpdateWidget(old);
    if (widget.controller != null && _owned != null) {
      _attached?.removeListener(_onTextChanged);
      _attached = null;
      _owned!.dispose();
      _owned = null;
    }
    _attachController();
    final (dir, align) = _computeLayout(_controller.text, _uiDir);
    _direction = dir;
    _alignment = align;
  }

  @override
  void dispose() {
    _attached?.removeListener(_onTextChanged);
    _owned?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = Directionality.of(context);
    if (ui != _uiDir) {
      _uiDir = ui;
      final (dir, align) = _computeLayout(_controller.text, ui);
      _direction = dir;
      _alignment = align;
    }
    final style = (widget.style ?? DefaultTextStyle.of(context).style).copyWith(
      fontFamily: 'Inter',
      fontFamilyFallback: const ['IBMPlexSansArabic', 'Noto Color Emoji'],
      height: 1.6,
      letterSpacing: 0,
    );
    if (widget.validator != null || widget.autovalidateMode != null) {
      return TextFormField(
        controller: _controller,
        focusNode: widget.focusNode,
        textDirection: _direction,
        textAlign: _alignment,
        style: style,
        decoration: widget.decoration?.copyWith(
          hintTextDirection: ui,
          hintMaxLines: widget.decoration?.hintMaxLines ?? (widget.maxLines == 1 ? 2 : widget.maxLines),
          hintStyle: (widget.decoration?.hintStyle ?? style).copyWith(
            fontFamily: 'Inter',
            fontFamilyFallback: const ['IBMPlexSansArabic', 'Noto Color Emoji'],
            height: 1.6,
            letterSpacing: 0,
          ),
        ),
        enabled: widget.enabled,
        readOnly: widget.readOnly,
        autofocus: widget.autofocus,
        keyboardType: widget.keyboardType,
        textInputAction: widget.textInputAction,
        autofillHints: widget.autofillHints,
        inputFormatters: _formatters,
        obscureText: widget.obscureText,
        autocorrect: widget.autocorrect ?? true,
        enableSuggestions: widget.enableSuggestions,
        onChanged: widget.onChanged,
        onFieldSubmitted: widget.onSubmitted,
        onEditingComplete: widget.onEditingComplete,
        minLines: widget.minLines,
        maxLines: widget.maxLines,
        maxLength: widget.maxLength,
        textAlignVertical: widget.textAlignVertical,
        expands: widget.expands,
        scrollPadding: widget.scrollPadding,
        textCapitalization: widget.textCapitalization,
        validator: widget.validator,
        autovalidateMode: widget.autovalidateMode,
      );
    }
    return TextField(
      controller: _controller,
      focusNode: widget.focusNode,
      textDirection: _direction,
      textAlign: _alignment,
      style: style,
      decoration: widget.decoration?.copyWith(
        hintTextDirection: ui,
        hintMaxLines: widget.decoration?.hintMaxLines ?? (widget.maxLines == 1 ? 2 : widget.maxLines),
        hintStyle: (widget.decoration?.hintStyle ?? style).copyWith(
          fontFamily: 'Inter',
          fontFamilyFallback: const ['IBMPlexSansArabic', 'Noto Color Emoji'],
          height: 1.6,
          letterSpacing: 0,
        ),
      ),
      enabled: widget.enabled,
      readOnly: widget.readOnly,
      autofocus: widget.autofocus,
      keyboardType: widget.keyboardType,
      textInputAction: widget.textInputAction,
      autofillHints: widget.autofillHints,
      inputFormatters: _formatters,
      obscureText: widget.obscureText,
      autocorrect: widget.autocorrect,
      enableSuggestions: widget.enableSuggestions,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      onEditingComplete: widget.onEditingComplete,
      minLines: widget.minLines,
      maxLines: widget.maxLines,
      maxLength: widget.maxLength,
      textAlignVertical: widget.textAlignVertical,
      expands: widget.expands,
      scrollPadding: widget.scrollPadding,
      textCapitalization: widget.textCapitalization,
    );
  }
}
