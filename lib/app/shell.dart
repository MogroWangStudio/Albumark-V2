// 应用外壳：标题栏 + 舞台 + 浮动检查器 + 图库条 + 各类覆盖层。
//
// 层级自下而上：舞台（工作目录页 / 预览画布）→ 图库条 → 浮动检查器 →
// 全屏页（设置 / 水印工作台 / 模板管理）→ 拖放提示环 → 全局菜单与提示。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/tokens.dart';

class AppShell extends ConsumerWidget {
  const AppShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    return Material(
      color: t.bg,
      child: const Stack(children: [Positioned.fill(child: _Stage())]),
    );
  }
}

class _Stage extends StatelessWidget {
  const _Stage();

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return ColoredBox(color: t.canvas, child: const SizedBox.expand());
  }
}
