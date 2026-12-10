// 开关：对应 V1 的 ui/AppSwitch.vue（34×20，滑块 16px）。

import 'package:material_ui/material_ui.dart';

import '../../core/theme/scale.dart';
import '../../core/theme/tokens.dart';
import 'pressable.dart';

class AppSwitch extends StatelessWidget {
  const AppSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.disabled = false,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final bool disabled;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final height = 20 * context.uiZoom;
    return Opacity(
      opacity: disabled ? 0.45 : 1,
      child: Pressable(
        enabled: !disabled,
        onTap: () => onChanged(!value),
        pressedScale: 1,
        semanticLabel: semanticLabel,
        builder: (context, _, _) => AnimatedContainer(
          duration: durHover,
          curve: easeSoft,
          width: 34,
          height: height,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: value ? t.accent : t.lineStrong,
            borderRadius: BorderRadius.circular(height / 2),
          ),
          child: AnimatedAlign(
            duration: durHover,
            curve: easeSoft,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 16,
              height: 16 * context.uiZoom,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    offset: Offset(0, 1),
                    blurRadius: 3,
                    color: Color(0x59000000),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
