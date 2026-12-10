// 图标：V1 全量用 lucide（1.0.0），V2 用同名图标，尺寸与配色沿用 V1 的习惯
// （主尺寸 13 / 14 / 15，默认 14）。

import 'package:flutter/widgets.dart';

export 'package:lucide_icons_flutter/lucide_icons.dart' show LucideIcons;

class AppIcon extends StatelessWidget {
  const AppIcon(this.icon, {super.key, this.size = 14, this.color});

  final IconData icon;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => Icon(icon, size: size, color: color);
}
