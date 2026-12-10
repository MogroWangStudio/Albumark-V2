// 全局右键 / 长按菜单，对应 V1 的 src/stores/ctxMenu.ts。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class CtxMenuItem {
  const CtxMenuItem({
    this.label,
    this.icon,
    this.action,
    this.danger = false,
    this.disabled = false,
    this.separator = false,
  });

  /// 分隔线
  const CtxMenuItem.divider()
    : label = null,
      icon = null,
      action = null,
      danger = false,
      disabled = false,
      separator = true;

  final String? label;
  final IconData? icon;
  final VoidCallback? action;
  final bool danger;
  final bool disabled;
  final bool separator;
}

class CtxMenuState {
  const CtxMenuState({
    this.visible = false,
    this.x = 0,
    this.y = 0,
    this.items = const [],
  });

  final bool visible;
  final double x;
  final double y;
  final List<CtxMenuItem> items;
}

final ctxMenuProvider = NotifierProvider<CtxMenuStore, CtxMenuState>(
  CtxMenuStore.new,
);

class CtxMenuStore extends Notifier<CtxMenuState> {
  @override
  CtxMenuState build() => const CtxMenuState();

  void open(double x, double y, List<CtxMenuItem> items) {
    if (items.isEmpty) return;
    state = CtxMenuState(visible: true, x: x, y: y, items: items);
  }

  void close() {
    if (!state.visible) return;
    state = const CtxMenuState();
  }
}
