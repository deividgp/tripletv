import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/device.dart';

/// Text field that behaves well with a TV remote.
///
/// On Android (TV) the field is first only *highlighted* when the remote
/// reaches it, so the remote can keep moving past it; OK starts editing (and
/// shows the keyboard), and confirming (✓ / Enter) or ↑/↓ leaves edit mode.
/// On desktop it is a normal text field.
class TvTextField extends StatefulWidget {
  final TextEditingController? controller;
  final InputDecoration? decoration;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;
  final bool obscureText;
  final TextInputType? keyboardType;
  final TextStyle? style;
  final TextAlign textAlign;
  final TextCapitalization textCapitalization;

  const TvTextField({
    super.key,
    this.controller,
    this.decoration,
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
    this.obscureText = false,
    this.keyboardType,
    this.style,
    this.textAlign = TextAlign.start,
    this.textCapitalization = TextCapitalization.none,
  });

  /// Remote-friendly mode (Android TV / phones). Desktops type directly.
  static bool get tvMode => Device.isTv;

  @override
  State<TvTextField> createState() => _TvTextFieldState();
}

class _TvTextFieldState extends State<TvTextField> {
  final _outer = FocusNode(debugLabel: 'tv-field');
  late final _inner = FocusNode(debugLabel: 'tv-field-edit', skipTraversal: TvTextField.tvMode);
  bool _editing = false;
  bool _highlighted = false;

  @override
  void initState() {
    super.initState();
    _inner.addListener(() {
      // Leaving the text (✓, arrows, a tap elsewhere) ends edit mode.
      if (!_inner.hasFocus && _editing) setState(() => _editing = false);
    });
    _outer.addListener(() => setState(() => _highlighted = _outer.hasPrimaryFocus));
  }

  @override
  void dispose() {
    _outer.dispose();
    _inner.dispose();
    super.dispose();
  }

  void _startEditing() {
    setState(() => _editing = true);
    _inner.requestFocus();
    // The field is focused in the same frame: ask for the keyboard explicitly.
    WidgetsBinding.instance.addPostFrameCallback((_) => SystemChannels.textInput.invokeMethod('TextInput.show'));
  }

  void _stopEditing({bool keepFocus = true}) {
    setState(() => _editing = false);
    if (keepFocus) _outer.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final field = TextField(
      controller: widget.controller,
      focusNode: _inner,
      autofocus: !TvTextField.tvMode && widget.autofocus,
      readOnly: TvTextField.tvMode && !_editing,
      showCursor: !TvTextField.tvMode || _editing,
      obscureText: widget.obscureText,
      keyboardType: widget.keyboardType,
      style: widget.style,
      textAlign: widget.textAlign,
      textCapitalization: widget.textCapitalization,
      decoration: widget.decoration,
      onChanged: widget.onChanged,
      onTap: TvTextField.tvMode && !_editing ? _startEditing : null,
      onSubmitted: (v) {
        if (TvTextField.tvMode) _stopEditing();
        widget.onSubmitted?.call(v);
      },
    );
    if (!TvTextField.tvMode) return field;

    final scheme = Theme.of(context).colorScheme;
    return Focus(
      focusNode: _outer,
      autofocus: widget.autofocus,
      onKeyEvent: (node, e) {
        if (e is! KeyDownEvent || !_outer.hasPrimaryFocus) return KeyEventResult.ignored;
        final k = e.logicalKey;
        if (k == LogicalKeyboardKey.select ||
            k == LogicalKeyboardKey.enter ||
            k == LogicalKeyboardKey.numpadEnter ||
            k == LogicalKeyboardKey.gameButtonA) {
          _startEditing();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: _highlighted ? Colors.white : Colors.transparent, width: 3),
          color: _highlighted ? scheme.primary.withValues(alpha: 0.10) : null,
        ),
        child: field,
      ),
    );
  }
}
