// 对话框：对应 V1 的 ui/AppDialog.vue（半透明遮罩 + 居中面板 + 标题栏关闭按钮）。

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/scale.dart';
import '../../core/theme/tokens.dart';
import '../icons.dart';
import 'pressable.dart';

/// 打开一个对话框；返回值为 `Navigator.pop` 传回的东西。
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required String title,
  required WidgetBuilder builder,
  double width = 480,
  bool barrierDismissible = true,
}) => showGeneralDialog<T>(
  context: context,
  barrierDismissible: barrierDismissible,
  barrierLabel: title,
  barrierColor: const Color(0x73000000),
  transitionDuration: dur,
  pageBuilder: (ctx, _, _) =>
      _DialogPanel(title: title, width: width, child: builder(ctx)),
  transitionBuilder: (ctx, animation, _, child) {
    final curved = CurvedAnimation(parent: animation, curve: ease);
    return FadeTransition(
      opacity: curved,
      child: Transform.translate(
        offset: Offset(0, 10 * (1 - curved.value)),
        child: Transform.scale(
          scale: 1 - 0.02 * (1 - curved.value),
          child: child,
        ),
      ),
    );
  },
);

class _DialogPanel extends StatelessWidget {
  const _DialogPanel({
    required this.title,
    required this.width,
    required this.child,
  });

  final String title;
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final height = MediaQuery.sizeOf(context).height;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: width,
            maxHeight: math.min(height * 0.8, 640),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(rL),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: t.surfaceSolid,
                  borderRadius: BorderRadius.circular(rL),
                  border: Border.all(color: t.line),
                  boxShadow: t.shadow3,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: TextStyle(
                                fontSize: fsHeading * context.uiZoom,
                                fontWeight: FontWeight.w600,
                                color: t.text,
                                height: 1.3,
                              ),
                            ),
                          ),
                          Pressable(
                            onTap: () => Navigator.of(context).pop(),
                            semanticLabel: '关闭',
                            pressedScale: 1,
                            builder: (context, hovered, _) => AnimatedContainer(
                              duration: durHover,
                              curve: easeSoft,
                              width: 26,
                              height: 26,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: hovered ? t.hover : Colors.transparent,
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: AppIcon(
                                LucideIcons.x,
                                size: 16,
                                color: hovered ? t.text : t.text3,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
                        child: child,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
