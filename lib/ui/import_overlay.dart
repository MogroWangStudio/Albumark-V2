// 空项目引导：对应 V1 的 ImportOverlay.vue。

import 'package:material_ui/material_ui.dart';

import '../core/i18n/i18n.dart';
import '../core/theme/scale.dart';
import '../core/theme/tokens.dart';
import 'brand/logo.dart';
import 'icons.dart';
import 'panel_side.dart';
import 'primitives/app_button.dart';

class ImportOverlay extends StatelessWidget {
  const ImportOverlay({
    super.key,
    required this.onPick,
    this.onOpenUrl,
    this.panelInset = 0,
    this.panelSide = PanelSide.right,
    this.panelBottomInset = 0,
  });

  final VoidCallback onPick;

  /// 从链接导入：未接入时传 null，按钮不出现
  final VoidCallback? onOpenUrl;

  /// 悬浮面板让出的宽度：0 = 面板收起
  final double panelInset;
  final PanelSide panelSide;

  /// 底部抽屉让出的高度：内容中心上移
  final double panelBottomInset;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final hour = DateTime.now().hour;
    final greeting = hour < 5
        ? '夜深了'
        : hour < 11
        ? '早上好'
        : hour < 13
        ? '中午好'
        : hour < 18
        ? '下午好'
        : '晚上好';

    // 与预览画布同规则：内容中心让位到面板之外的剩余空白
    final shift = panelInset > 0
        ? panelInset / 2 * (panelSide == PanelSide.left ? 1 : -1)
        : 0.0;
    final lift = panelBottomInset > 0 ? panelBottomInset / 2 : 0.0;
    final hero = fsOverlayHero * context.uiZoom;

    return AnimatedContainer(
      duration: dur,
      curve: easeSoft,
      transform: Matrix4.translationValues(shift, -lift, 0),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Opacity(opacity: 0.95, child: const LogoMark(width: 148)),
          ),
          Text(
            tr(context, greeting),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: hero,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.02 * hero,
              color: t.text,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Text(
              tr(context, '选择或拖入照片，开始今天的辑录。'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: fsBody * context.uiZoom,
                color: t.text2,
                height: 1.5,
              ),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppButton(
                variant: AppButtonVariant.primary,
                icon: LucideIcons.imagePlus,
                onPressed: onPick,
                child: Text(tr(context, '选择照片')),
              ),
              if (onOpenUrl != null) ...[
                const SizedBox(width: 10),
                AppButton(
                  icon: LucideIcons.link2,
                  onPressed: onOpenUrl,
                  child: Text(tr(context, '导入链接')),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
