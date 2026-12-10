// 小图标按钮：页头返回、设置入口、列表操作共用（V1 的 icon-chip）。

import 'package:material_ui/material_ui.dart';

import '../../core/theme/tokens.dart';
import 'pressable.dart';

class IconChip extends StatelessWidget {
  const IconChip({
    super.key,
    required this.icon,
    this.onTap,
    this.tooltip,
    this.semanticLabel,
    this.size = 28,
    this.iconSize = 16,
    this.danger = false,
    this.selected = false,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final String? semanticLabel;
  final double size;
  final double iconSize;
  final bool danger;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final idle = danger ? t.danger : t.text2;
    final active = danger ? t.danger : t.text;
    return Pressable(
      onTap: onTap,
      tooltip: tooltip,
      semanticLabel: semanticLabel,
      pressedScale: 0.94,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: durHover,
        curve: easeSoft,
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? t.active : (hovered ? t.hover : Colors.transparent),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? t.lineStrong : Colors.transparent,
          ),
        ),
        child: Icon(
          icon,
          size: iconSize,
          color: hovered || selected ? active : idle,
        ),
      ),
    );
  }
}
