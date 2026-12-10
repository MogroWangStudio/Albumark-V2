// 按钮：对应 V1 的 ui/AppButton.vue（primary / secondary / ghost / danger，sm / md）。

import 'package:material_ui/material_ui.dart';

import '../../core/theme/scale.dart';
import '../../core/theme/tokens.dart';
import 'pressable.dart';

enum AppButtonVariant { primary, secondary, ghost, danger }

enum AppButtonSize { sm, md }

class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.child,
    this.onPressed,
    this.variant = AppButtonVariant.secondary,
    this.size = AppButtonSize.md,
    this.icon,
    this.tooltip,
    this.expand = false,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final AppButtonVariant variant;
  final AppButtonSize size;

  /// 图标 + 文字的按钮：图标在文字左侧，间距 6（V1 的 btn gap）
  final IconData? icon;

  final String? tooltip;

  /// 撑满父级宽度（V1 里用 `width: 100%` 的地方）
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final small = size == AppButtonSize.sm;
    final enabled = onPressed != null;

    final height = small ? 26 * context.uiZoom : context.controlH;
    final radius = small ? 7.0 : 8.0;
    final fontSize = (small ? 12 : fsBody) * context.uiZoom;

    Color background(bool hovered) => switch (variant) {
      AppButtonVariant.primary => hovered ? t.accentStrong : t.accent,
      AppButtonVariant.secondary => hovered ? t.active : t.raised,
      AppButtonVariant.ghost => hovered ? t.hover : Colors.transparent,
      AppButtonVariant.danger =>
        hovered ? t.danger.withValues(alpha: 0.12) : Colors.transparent,
    };

    Color foreground(bool hovered) => switch (variant) {
      AppButtonVariant.primary => t.accentContrast,
      AppButtonVariant.secondary => t.text,
      AppButtonVariant.ghost => hovered ? t.text : t.text2,
      AppButtonVariant.danger => t.danger,
    };

    Border? border(bool hovered) => variant == AppButtonVariant.secondary
        ? Border.all(color: hovered ? t.lineStrong : t.line)
        : null;

    final content = Pressable(
      enabled: enabled,
      tooltip: tooltip,
      onTap: onPressed,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: durHover,
        curve: easeSoft,
        height: height,
        padding: EdgeInsets.symmetric(horizontal: small ? 10 : 14),
        decoration: BoxDecoration(
          color: background(hovered),
          borderRadius: BorderRadius.circular(radius),
          border: border(hovered),
        ),
        child: IconTheme.merge(
          data: IconThemeData(color: foreground(hovered), size: fontSize + 2),
          child: DefaultTextStyle.merge(
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w500,
              color: foreground(hovered),
              height: 1.2,
            ),
            child: Row(
              mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[Icon(icon), const SizedBox(width: 6)],
                Flexible(child: child),
              ],
            ),
          ),
        ),
      ),
    );

    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: expand
          ? SizedBox(width: double.infinity, child: content)
          : content,
    );
  }
}
