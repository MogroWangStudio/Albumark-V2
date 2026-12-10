// 顶部居中的短提示：对应 V1 的 src/components/ui/ToastHost.vue。
//
// 挂在 MaterialApp.builder 里（Navigator 之上），所以提示能压在对话框之上，
// 与 V1 把 toasts Teleport 到 body、z-index 100 的效果一致。

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/scale.dart';
import '../../core/theme/tokens.dart';
import '../../state/toast_store.dart';
import '../blur_material.dart';
import '../icons.dart';

class ToastHost extends ConsumerStatefulWidget {
  const ToastHost({super.key});

  @override
  ConsumerState<ToastHost> createState() => _ToastHostState();
}

class _ToastHostState extends ConsumerState<ToastHost> {
  final GlobalKey<AnimatedListState> _listKey = GlobalKey<AnimatedListState>();
  List<ToastItem> _shown = const [];

  @override
  Widget build(BuildContext context) {
    ref.listen<List<ToastItem>>(toastProvider, (_, next) => _sync(next));

    final media = MediaQuery.of(context);
    return Positioned(
      top: 46 + media.padding.top + 10,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: AnimatedList(
          key: _listKey,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemBuilder: (context, index, animation) =>
              _ToastCard(item: _shown[index], animation: animation),
        ),
      ),
    );
  }

  /// 把 store 的最新列表同步成 AnimatedList 的增删动画
  void _sync(List<ToastItem> next) {
    final state = _listKey.currentState;
    for (var i = _shown.length - 1; i >= 0; i--) {
      final gone = !next.any((t) => t.id == _shown[i].id);
      if (!gone) continue;
      final removed = _shown[i];
      _shown = [..._shown]..removeAt(i);
      state?.removeItem(
        i,
        (context, animation) => _ToastCard(item: removed, animation: animation),
        duration: dur,
      );
    }
    for (var i = 0; i < next.length; i++) {
      if (i < _shown.length && _shown[i].id == next[i].id) continue;
      _shown = [..._shown]..insert(i, next[i]);
      state?.insertItem(i, duration: dur);
    }
  }
}

class _ToastCard extends StatelessWidget {
  const _ToastCard({required this.item, required this.animation});

  final ToastItem item;
  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final (IconData icon, Color iconColor) = switch (item.tone) {
      ToastTone.info => (LucideIcons.info, t.text2),
      ToastTone.success => (LucideIcons.circleCheck, t.ok),
      ToastTone.error => (LucideIcons.circleAlert, t.danger),
    };
    final v = CurvedAnimation(parent: animation, curve: ease).value;
    final maxWidth = math.min(420.0, MediaQuery.sizeOf(context).width - 32);

    return Opacity(
      opacity: v,
      child: Transform.translate(
        offset: Offset(0, -8 * (1 - v)),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                boxShadow: t.shadow2,
              ),
              child: BlurMaterial(
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: t.line),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppIcon(icon, size: 15, color: iconColor),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            item.message,
                            style: TextStyle(
                              fontSize: context.fs(fsBody),
                              color: t.text,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
