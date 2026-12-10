// 毛玻璃材质：对应 V1 的 `.material`（surface 半透明底 + 背景模糊）。
//
// CSS 的 saturate(160%) 在 Flutter 里没有等价滤镜（ImageFilter.matrix 是几何
// 变换而非颜色矩阵），这里只做模糊——底色本身已是主题色，观感差别很小。

import 'dart:ui' show ImageFilter;

import 'package:flutter/widgets.dart';

import '../core/theme/tokens.dart';

class BlurMaterial extends StatelessWidget {
  const BlurMaterial({
    super.key,
    required this.child,
    this.borderRadius,
    this.color,
    this.border,
  });

  final Widget child;
  final BorderRadius? borderRadius;
  final Color? color;
  final BoxBorder? border;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final radius = borderRadius ?? BorderRadius.zero;
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: blurMaterialSigma,
          sigmaY: blurMaterialSigma,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color ?? t.surface,
            borderRadius: radius,
            border: border,
          ),
          child: child,
        ),
      ),
    );
  }
}
