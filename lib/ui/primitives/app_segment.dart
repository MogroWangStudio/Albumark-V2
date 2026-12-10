// 文字分段控件：对应 V1 的 ui/AppSegment.vue。

import 'package:material_ui/material_ui.dart';

import '../../core/theme/scale.dart';
import '../../core/theme/tokens.dart';
import 'pressable.dart';

class AppSegmentOption<T> {
  const AppSegmentOption({
    required this.value,
    required this.label,
    this.disabled = false,
  });

  final T value;
  final String label;
  final bool disabled;
}

class AppSegment<T> extends StatelessWidget {
  const AppSegment({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.small = false,
    this.wrap = false,
  });

  final List<AppSegmentOption<T>> options;
  final T value;
  final ValueChanged<T> onChanged;
  final bool small;

  /// 选项多到一行放不下时换行，每项等宽分摊一行
  final bool wrap;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final buttons = [
      for (final option in options)
        _SegmentButton(
          option: option,
          selected: option.value == value,
          small: small,
          onTap: () => onChanged(option.value),
        ),
    ];

    final container = Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.hover,
        borderRadius: BorderRadius.circular(8),
      ),
      child: wrap
          ? _WrappedRows(minWidth: 52 * context.uiZoom, children: buttons)
          : Row(mainAxisSize: MainAxisSize.min, children: buttons),
    );

    return wrap
        ? SizedBox(width: double.infinity, child: container)
        : container;
  }
}

/// 把子项按可用宽度折成若干行，每行内等宽分摊
class _WrappedRows extends StatelessWidget {
  const _WrappedRows({required this.children, required this.minWidth});

  final List<Widget> children;
  final double minWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 2.0;
      final perRow = (constraints.maxWidth / (minWidth + gap)).floor().clamp(
        1,
        children.length,
      );
      final rows = <Widget>[];
      for (var i = 0; i < children.length; i += perRow) {
        final slice = children.sublist(
          i,
          (i + perRow).clamp(0, children.length),
        );
        rows.add(
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : gap),
            child: Row(
              children: [
                for (var j = 0; j < slice.length; j++) ...[
                  if (j > 0) const SizedBox(width: gap),
                  Expanded(child: slice[j]),
                ],
              ],
            ),
          ),
        );
      }
      return Column(mainAxisSize: MainAxisSize.min, children: rows);
    },
  );
}

class _SegmentButton<T> extends StatelessWidget {
  const _SegmentButton({
    required this.option,
    required this.selected,
    required this.small,
    required this.onTap,
  });

  final AppSegmentOption<T> option;
  final bool selected;
  final bool small;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Pressable(
      enabled: !option.disabled,
      onTap: onTap,
      pressedScale: 0.96,
      pressedDuration: const Duration(milliseconds: 90),
      builder: (context, hovered, _) => AnimatedContainer(
        duration: durHover,
        curve: easeSoft,
        height: (small ? 24 : 26) * context.uiZoom,
        padding: EdgeInsets.symmetric(horizontal: small ? 9 : 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? t.raised : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          // 选中块要在分段底上浮出来：细描边勾边界 + 微投影提示凸起
          boxShadow: selected
              ? [
                  BoxShadow(color: t.lineStrong, spreadRadius: 1),
                  const BoxShadow(
                    offset: Offset(0, 1),
                    blurRadius: 3,
                    color: Color(0x4D000000),
                  ),
                ]
              : null,
        ),
        child: Text(
          option.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: (small ? 12 : fsControl) * context.uiZoom,
            color: selected || hovered ? t.text : t.text2,
            height: 1.2,
          ),
        ),
      ),
    );
  }
}
