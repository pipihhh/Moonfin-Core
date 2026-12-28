import 'package:custom_tv_text_field/custom_tv_text_field.dart';
import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../util/focus/dpad_keys.dart';

/// A field a remote can rest on, with Select opening the TV keyboard. For TV
/// layouts only, phones and desktops keep their own text fields.
class TvTextField extends StatefulWidget {
  const TvTextField({
    super.key,
    required this.controller,
    required this.inputPurpose,
    required this.hint,
    this.focusNode,
    this.autofocus = false,
    this.textColor,
    this.prefixIcon,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final InputPurpose inputPurpose;
  final String hint;
  final FocusNode? focusNode;
  final bool autofocus;
  final Color? textColor;
  final Widget? prefixIcon;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<TvTextField> createState() => _TvTextFieldState();
}

class _TvTextFieldState extends State<TvTextField> {
  final _keyboard = GlobalKey<CustomTVTextFieldState>();
  FocusNode? _ownFocusNode;
  late String _reportedText;

  FocusNode get _focusNode =>
      widget.focusNode ?? (_ownFocusNode ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _reportedText = widget.controller.text;
    widget.controller.addListener(_reportChange);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_reportChange);
    _ownFocusNode?.dispose();
    super.dispose();
  }

  void _reportChange() {
    final text = widget.controller.text;
    if (text == _reportedText) return;
    _reportedText = text;
    widget.onChanged?.call(text);
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.textColor ?? AppColorScheme.onSurface;
    return Focus(
      focusNode: _focusNode,
      autofocus: widget.autofocus,
      onKeyEvent: (_, event) {
        if (!event.isActionable || !event.logicalKey.isSelectKey) {
          return KeyEventResult.ignored;
        }
        _keyboard.currentState?.openKeyboard();
        return KeyEventResult.handled;
      },
      child: ListenableBuilder(
        listenable: _focusNode,
        // Apple TV's adaptive dialogs bring no Material of their own.
        builder: (_, _) => Material(
          type: MaterialType.transparency,
          child: CustomTVTextField(
            key: _keyboard,
            controller: widget.controller,
            isFocused: _focusNode.hasFocus,
            inputPurpose: widget.inputPurpose,
            textFieldType: widget.inputPurpose == InputPurpose.password
                ? TextFieldType.password
                : TextFieldType.other,
            hint: widget.hint,
            prefixIcon: widget.prefixIcon,
            textStyle: TextStyle(color: color),
            hintStyle: TextStyle(color: color.withValues(alpha: 0.5)),
            borderColor: color.withValues(alpha: 0.2),
            focusedBorderColor: AppColorScheme.accent,
            popParentOnKeyboardClose: false,
            onFieldSubmitted: widget.onSubmitted,
          ),
        ),
      ),
    );
  }
}
