// 图标分段标签：对应 V1 的 ui/AppTabs.vue（药丸容器、只显示图标）。

import 'package:material_ui/material_ui.dart';

import '../../core/theme/scale.dart';
import '../../core/theme/tokens.dart';
import 'pressable.dart';

class AppTabOption {
  const AppTabOption({
    required this.value,
    required this.label,
    required this.icon,
  });

  final String value;
  final String label;
  final IconData icon;
}

class AppTabs extends StatelessWidget {
  const AppTabs({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final List<AppTabOption> options;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: t.hover,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: t.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final option in options)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: _Tab(
                option: option,
                selected: option.value == value,
                onTap: () => onChanged(option.value),
              ),
            ),
        ],
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final AppTabOption option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Pressable(
      onTap: onTap,
      tooltip: option.label,
      semanticLabel: option.label,
      pressedScale: 1,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: durHover,
        curve: easeSoft,
        height: 30 * context.uiZoom,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: selected ? t.accentSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          // 选中项：柔色底 + 主题色图标 + 1px 35% 描边（不引入新色相）
          border: selected
              ? Border.all(color: t.accent.withValues(alpha: 0.35))
              : null,
        ),
        child: Icon(
          option.icon,
          size: 16,
          color: selected ? t.accent : (hovered ? t.text : t.text3),
        ),
      ),
    );
  }
}
