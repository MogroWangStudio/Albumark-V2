// 品牌图形：V1 的 LogoMark / LogoText，路径数据由 scripts/brand-import.mjs 烘焙。
//
// 品牌色是固定的（#ffa72f / #ffc473），不随主题变化——V1 也是这样。

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'logo_data.dart';

/// 品牌图形（不含文字）
class LogoMark extends StatelessWidget {
  const LogoMark({super.key, this.height = 18, this.width});

  final double height;

  /// 给定宽度时按 viewBox 比例推算高度（V1 里常用 `width: Npx; height: auto`）
  final double? width;

  @override
  Widget build(BuildContext context) {
    final ratio = logoMarkViewBox.width / logoMarkViewBox.height;
    return SizedBox(
      width: width ?? height * ratio,
      height: width != null ? width! / ratio : height,
      child: CustomPaint(
        painter: _BrandPainter(logoMarkShapes, logoMarkViewBox),
      ),
    );
  }
}

/// 完整标识：图形 + 「Albumark」字标
class LogoText extends StatelessWidget {
  const LogoText({super.key, this.height = 18, this.width});

  final double height;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final ratio = logoTextViewBox.width / logoTextViewBox.height;
    return SizedBox(
      width: width ?? height * ratio,
      height: width != null ? width! / ratio : height,
      child: CustomPaint(
        painter: _BrandPainter(logoTextShapes, logoTextViewBox),
      ),
    );
  }
}

class _BrandPainter extends CustomPainter {
  const _BrandPainter(this.shapes, this.viewBox);

  final List<BrandShape> shapes;
  final Size viewBox;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(
      size.width / viewBox.width,
      size.height / viewBox.height,
    );
    canvas
      ..translate(
        (size.width - viewBox.width * scale) / 2,
        (size.height - viewBox.height * scale) / 2,
      )
      ..scale(scale, scale);
    for (final shape in shapes) {
      canvas.drawPath(shape.path, Paint()..color = shape.color);
    }
  }

  @override
  bool shouldRepaint(_BrandPainter oldDelegate) =>
      oldDelegate.shapes != shapes || oldDelegate.viewBox != viewBox;
}
