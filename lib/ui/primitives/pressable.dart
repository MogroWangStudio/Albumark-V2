// 悬停 / 按下反馈：V1 靠 CSS 的 :hover / :active，Flutter 里集中成一个包装。
//
// 颜色过渡交给调用方（用 AnimatedContainer / AnimatedDefaultTextStyle），
// 这里只负责把 hovered / pressed 两个状态告诉 builder，并统一处理按下的缩放。

import 'package:material_ui/material_ui.dart';

import '../../core/theme/tokens.dart';

typedef PressableBuilder =
    Widget Function(BuildContext context, bool hovered, bool pressed);

class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.builder,
    this.onTap,
    this.onSecondaryTap,
    this.onLongPress,
    this.enabled = true,
    this.pressedScale = 0.97,
    this.pressedDuration = durFast,
    this.cursor,
    this.tooltip,
    this.semanticLabel,
  });

  final PressableBuilder builder;
  final VoidCallback? onTap;
  final VoidCallback? onSecondaryTap;
  final VoidCallback? onLongPress;
  final bool enabled;

  /// 按下时的缩放；传 1 即不缩放
  final double pressedScale;
  final Duration pressedDuration;
  final MouseCursor? cursor;

  /// 悬停说明（对应 V1 的 title 属性）
  final String? tooltip;
  final String? semanticLabel;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _hovered = false;
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.enabled;
    final child = widget.builder(
      context,
      _hovered && active,
      _pressed && active,
    );

    Widget result = Semantics(
      button: true,
      enabled: active,
      label: widget.semanticLabel,
      child: MouseRegion(
        cursor: active
            ? (widget.cursor ?? SystemMouseCursors.click)
            : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() {
          _hovered = false;
          _pressed = false;
        }),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: active ? (_) => _setPressed(true) : null,
          onTapUp: active ? (_) => _setPressed(false) : null,
          onTapCancel: active ? () => _setPressed(false) : null,
          onTap: active ? widget.onTap : null,
          onSecondaryTap: active ? widget.onSecondaryTap : null,
          onLongPress: active ? widget.onLongPress : null,
          child: AnimatedScale(
            scale: _pressed && active ? widget.pressedScale : 1,
            duration: widget.pressedDuration,
            curve: ease,
            child: child,
          ),
        ),
      ),
    );

    final tip = widget.tooltip;
    if (tip != null && tip.isNotEmpty) {
      result = Tooltip(message: tip, child: result);
    }
    return result;
  }
}
