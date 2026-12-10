// 全局右键 / 长按菜单：对应 V1 的 src/components/AppContextMenu.vue。
//
// 与 Toast 一样挂在 Navigator 之上；关闭条件照 V1：点外面、Escape、页面滚动、
// 选中某一项。

import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/scale.dart';
import '../../core/theme/tokens.dart';
import '../../state/ctx_menu_store.dart';
import '../icons.dart';

class CtxMenuHost extends ConsumerWidget {
  const CtxMenuHost({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ctxMenuProvider);
    if (!state.visible) return const SizedBox.shrink();

    void close() => ref.read(ctxMenuProvider.notifier).close();

    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          close();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTapDown: (_) => close(),
              onSecondaryTapDown: (_) => close(),
              child: const SizedBox.expand(),
            ),
          ),
          CustomSingleChildLayout(
            delegate: _CtxMenuLayout(x: state.x, y: state.y),
            child: _CtxMenu(
              items: state.items,
              onPick: (item) {
                close();
                item.action?.call();
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// 菜单在指针处弹出，靠近边缘时向内收；量到实际高度后防止下方溢出
class _CtxMenuLayout extends SingleChildLayoutDelegate {
  const _CtxMenuLayout({required this.x, required this.y});

  final double x;
  final double y;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: constraints.maxWidth,
        maxHeight: constraints.maxHeight,
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final left = x
        .clamp(8.0, math.max(8.0, size.width - childSize.width - 8))
        .toDouble();
    final below = y + 4;
    final top = below + childSize.height + 8 > size.height
        ? y - childSize.height - 6
        : below;
    return Offset(
      left,
      top.clamp(8.0, math.max(8.0, size.height - childSize.height - 8)),
    );
  }

  @override
  bool shouldRelayout(_CtxMenuLayout oldDelegate) =>
      oldDelegate.x != x || oldDelegate.y != y;
}

class _CtxMenu extends StatefulWidget {
  const _CtxMenu({required this.items, required this.onPick});

  final List<CtxMenuItem> items;
  final ValueChanged<CtxMenuItem> onPick;

  @override
  State<_CtxMenu> createState() => _CtxMenuState();
}

class _CtxMenuState extends State<_CtxMenu>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: durFast,
  )..forward();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final v = CurvedAnimation(parent: _controller, curve: ease).value;
    return Opacity(
      opacity: v,
      child: Transform.scale(
        scale: 0.96 + 0.04 * v,
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 190),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: t.surfaceSolid,
              border: Border.all(color: t.line),
              borderRadius: BorderRadius.circular(rM),
              boxShadow: t.shadow2,
            ),
            child: Padding(
              padding: const EdgeInsets.all(5),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final item in widget.items)
                    if (item.separator)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: SizedBox(
                          height: 1,
                          child: ColoredBox(color: t.line),
                        ),
                      )
                    else
                      _CtxItem(item: item, onPick: widget.onPick),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CtxItem extends StatefulWidget {
  const _CtxItem({required this.item, required this.onPick});

  final CtxMenuItem item;
  final ValueChanged<CtxMenuItem> onPick;

  @override
  State<_CtxItem> createState() => _CtxItemState();
}

class _CtxItemState extends State<_CtxItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final item = widget.item;
    final enabled = !item.disabled && item.action != null;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => widget.onPick(item) : null,
        child: AnimatedContainer(
          duration: durHover,
          curve: easeSoft,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: _hovered && enabled ? t.hover : null,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Opacity(
            opacity: item.disabled ? 0.4 : 1,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (item.icon != null) ...[
                  AppIcon(
                    item.icon!,
                    size: 13,
                    color: item.danger ? t.danger : t.text2,
                  ),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    item.label ?? '',
                    style: TextStyle(
                      fontSize: context.fs(fsBody),
                      color: item.danger ? t.danger : t.text,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
