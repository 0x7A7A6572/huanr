import 'package:material_ui/material_ui.dart';

import '../app_theme.dart';

/// 全 App 统一输入框：外层容器负责圆角 / 1px 边框 / 背景，内层 TextField 无边框；
/// 聚焦时外框变成强调色，避免主题边框 + 容器边框叠出双层 border。
class OrcaInput extends StatefulWidget {
  const OrcaInput({
    this.controller,
    this.initialValue,
    this.focusNode,
    this.hintText,
    this.prefixIcon,
    this.suffixIcon,
    this.onChanged,
    this.onSubmitted,
    this.keyboardType,
    this.textInputAction,
    this.obscureText = false,
    this.minLines,
    this.maxLines = 1,
    this.textAlign = TextAlign.start,
    this.enabled = true,
    this.autofocus = false,
    this.style,
    this.hintStyle,
    this.cursorColor,
    this.contentPadding = const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    this.radius = orcaRadius,
    this.backgroundColor = orcaBackground,
    this.borderColor = orcaBorder,
    this.focusedBorderColor = orcaForeground,
    this.showBorder = true,
    this.prefixIconColor,
    this.suffixIconColor,
    this.errorText,
    super.key,
  });

  final TextEditingController? controller;
  final String? initialValue;
  final FocusNode? focusNode;
  final String? hintText;
  final Widget? prefixIcon;
  final Widget? suffixIcon;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final bool obscureText;
  final int? minLines;
  final int? maxLines;
  final TextAlign textAlign;
  final bool enabled;
  final bool autofocus;
  final TextStyle? style;
  final TextStyle? hintStyle;
  final Color? cursorColor;
  final EdgeInsetsGeometry contentPadding;
  final double radius;
  final Color backgroundColor;
  final Color borderColor;
  final Color focusedBorderColor;

  /// 是否画外层容器的 1px 边框。置 false 时普通 / 聚焦 / 错误态都不画框，
  /// 只保留背景色、圆角与内边距（资料编辑页正文用）。默认 true，
  /// 全 App 其它输入框样式不受影响。
  final bool showBorder;
  final Color? prefixIconColor;
  final Color? suffixIconColor;
  final String? errorText;

  @override
  State<OrcaInput> createState() => _OrcaInputState();
}

class _OrcaInputState extends State<OrcaInput> {
  late final FocusNode _focusNode;
  late final TextEditingController _controller;
  late final bool _ownsFocusNode;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsFocusNode = widget.focusNode == null;
    _focusNode = widget.focusNode ?? FocusNode();
    _focusNode.addListener(_onFocusChanged);
    _ownsController = widget.controller == null;
    _controller =
        widget.controller ?? TextEditingController(text: widget.initialValue ?? '');
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    if (_ownsFocusNode) _focusNode.dispose();
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool focused = _focusNode.hasFocus;
    final Color border = widget.errorText != null
        ? orcaDestructive
        : (focused ? widget.focusedBorderColor : widget.borderColor);
    final Widget box = AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
      decoration: BoxDecoration(
        color: widget.backgroundColor,
        borderRadius: BorderRadius.circular(widget.radius),
        border:
            widget.showBorder ? Border.all(color: border, width: 1) : null,
      ),
      child: TextField(
        controller: _controller,
        focusNode: _focusNode,
        enabled: widget.enabled,
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
        obscureText: widget.obscureText,
        keyboardType: widget.keyboardType,
        textInputAction: widget.textInputAction,
        minLines: widget.minLines,
        maxLines: widget.maxLines,
        textAlign: widget.textAlign,
        autofocus: widget.autofocus,
        style: widget.style ??
            const TextStyle(fontSize: 14, height: 1.45, color: ink),
        cursorColor: widget.cursorColor ?? orcaForeground,
        decoration: InputDecoration(
          hintText: widget.hintText,
          hintStyle: widget.hintStyle ??
              const TextStyle(fontSize: 14, height: 1.45, color: orcaRing),
          prefixIcon: widget.prefixIcon,
          suffixIcon: widget.suffixIcon,
          prefixIconColor: widget.prefixIconColor ?? orcaMutedForeground,
          suffixIconColor: widget.suffixIconColor ?? orcaMutedForeground,
          prefixIconConstraints:
              const BoxConstraints(minWidth: 38, minHeight: 38),
          suffixIconConstraints:
              const BoxConstraints(minWidth: 38, minHeight: 38),
          isDense: true,
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          disabledBorder: InputBorder.none,
          errorBorder: InputBorder.none,
          focusedErrorBorder: InputBorder.none,
          contentPadding: widget.contentPadding,
        ),
      ),
    );
    if (widget.errorText == null) return box;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        box,
        Padding(
          padding: const EdgeInsets.only(left: 4, top: 4),
          child: Text(widget.errorText!,
              style: const TextStyle(fontSize: 11, color: orcaDestructive)),
        ),
      ],
    );
  }
}
