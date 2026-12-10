// 锚定浮层：对应 V1 的 ui/AppDropdown.vue 与 ui/AppPopover.vue。
//
// 两者同构——触发器下方 6px 展开、外点关闭、Esc 关闭；区别只是内容是菜单项
// 还是自定义控件。窗口尺寸变化时直接收起（V1 是重新定位，这里不追那一帧）。

import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/scale.dart';
import '../../core/theme/tokens.dart';
import 'pressable.dart';

enum AnchoredAlign { left, right }

/// 下拉菜单项
class AppDropdownItem {
  const AppDropdownItem({
    required this.label,
    required this.action,
    this.danger = false,
    this.disabled = false,
  });

  final String label;
  final VoidCallback action;
  final bool danger;
  final bool disabled;
}

/// 下拉菜单：最小宽度 208，菜单项 13px
class AppDropdown extends StatelessWidget {
  const AppDropdown({
    super.key,
    required this.items,
    required this.triggerBuilder,
    this.align = AnchoredAlign.left,
  });

  final List<AppDropdownItem> items;
  final Widget Function(BuildContext context, VoidCallback toggle)
  triggerBuilder;
  final AnchoredAlign align;

  @override
  Widget build(BuildContext context) => _Anchored(
    align: align,
    triggerBuilder: triggerBuilder,
    contentBuilder: (context, close) => _DropdownMenu(
      items: items,
      onPick: (item) {
        close();
        item.action();
      },
    ),
  );
}

/// 锚定面板：默认宽 296，可带标题
class AppPopover extends StatelessWidget {
  const AppPopover({
    super.key,
    required this.triggerBuilder,
    required this.child,
    this.align = AnchoredAlign.right,
    this.width = 296,
    this.title,
  });

  final Widget Function(BuildContext context, VoidCallback toggle)
  triggerBuilder;
  final Widget child;
  final AnchoredAlign align;
  final double width;

  /// 面板标题；空则不显示
  final String? title;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final heading = title;
    return _Anchored(
      align: align,
      width: width,
      triggerBuilder: triggerBuilder,
      contentBuilder: (context, close) => Container(
        width: width,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        decoration: BoxDecoration(
          color: t.surfaceSolid,
          borderRadius: BorderRadius.circular(rM),
          border: Border.all(color: t.line),
          boxShadow: t.shadow2,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (heading != null && heading.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  heading,
                  style: TextStyle(
                    fontSize: fsLabel * context.uiZoom,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.04 * fsLabel * context.uiZoom,
                    color: t.text3,
                    height: 1.2,
                  ),
                ),
              ),
            child,
          ],
        ),
      ),
    );
  }
}

/* ------------------------------------------------------------------ 机制 */

class _Anchored extends StatefulWidget {
  const _Anchored({
    required this.triggerBuilder,
    required this.contentBuilder,
    this.align = AnchoredAlign.left,
    this.width,
  });

  final Widget Function(BuildContext context, VoidCallback toggle)
  triggerBuilder;
  final Widget Function(BuildContext context, VoidCallback close)
  contentBuilder;
  final AnchoredAlign align;
  final double? width;

  @override
  State<_Anchored> createState() => _AnchoredState();
}

class _AnchoredState extends State<_Anchored>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _triggerKey = GlobalKey();
  final _group = Object();
  OverlayEntry? _entry;
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: durFast,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _entry?.remove();
    _entry = null;
    _anim.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() => _close();

  void _toggle() => _entry == null ? _open() : _close();

  void _close() {
    final entry = _entry;
    if (entry == null) return;
    _entry = null;
    entry.remove();
  }

  void _open() {
    final triggerBox =
        _triggerKey.currentContext?.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(context);
    final overlayBox = overlay.context.findRenderObject() as RenderBox?;
    if (triggerBox == null || overlayBox == null) return;

    final rect = triggerBox.localToGlobal(Offset.zero) & triggerBox.size;
    final origin = overlayBox.localToGlobal(Offset.zero);
    final width = widget.width ?? 208.0;
    final rawLeft = widget.align == AnchoredAlign.right
        ? rect.right - origin.dx - width
        : rect.left - origin.dx;
    final left = rawLeft
        .clamp(8.0, math.max(8.0, overlayBox.size.width - width - 8))
        .toDouble();

    _entry = OverlayEntry(
      builder: (ctx) => Positioned(
        top: rect.bottom - origin.dy + 6,
        left: left,
        width: widget.width,
        child: TapRegion(
          groupId: _group,
          onTapOutside: (_) => _close(),
          child: Focus(
            autofocus: true,
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.escape) {
                _close();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: Material(
              type: MaterialType.transparency,
              child: FadeTransition(
                opacity: _anim,
                child: ScaleTransition(
                  scale: Tween<double>(
                    begin: 0.96,
                    end: 1,
                  ).animate(CurvedAnimation(parent: _anim, curve: ease)),
                  alignment: widget.align == AnchoredAlign.right
                      ? Alignment.topRight
                      : Alignment.topLeft,
                  child: widget.contentBuilder(ctx, _close),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(_entry!);
    _anim.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) => TapRegion(
    groupId: _group,
    child: KeyedSubtree(
      key: _triggerKey,
      child: widget.triggerBuilder(context, _toggle),
    ),
  );
}

class _DropdownMenu extends StatelessWidget {
  const _DropdownMenu({required this.items, required this.onPick});

  final List<AppDropdownItem> items;
  final ValueChanged<AppDropdownItem> onPick;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Container(
      constraints: const BoxConstraints(minWidth: 208),
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: t.surfaceSolid,
        borderRadius: BorderRadius.circular(rM),
        border: Border.all(color: t.line),
        boxShadow: t.shadow2,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item in items)
            Opacity(
              opacity: item.disabled ? 0.4 : 1,
              child: Pressable(
                enabled: !item.disabled,
                pressedScale: 1,
                onTap: () => onPick(item),
                builder: (context, hovered, _) => AnimatedContainer(
                  duration: durHover,
                  curve: easeSoft,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: hovered ? t.hover : Colors.transparent,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(
                    item.label,
                    style: TextStyle(
                      fontSize: fsBody * context.uiZoom,
                      color: item.danger ? t.danger : t.text,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
