// 界面缩放：V1 的 --ui-zoom。
//
// 只放大字号与控件高度（--control-h），布局尺寸（面板宽、标题栏高、间距）不动——
// 这条边界是 V1 刻意划的：放大字号不能让面板变宽，否则窗口小的机器上会挤掉画布。

import 'package:flutter/widgets.dart';

import 'tokens.dart';

class UiScale extends InheritedWidget {
  const UiScale({super.key, required this.zoom, required super.child});

  final double zoom;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<UiScale>()?.zoom ?? 1;

  @override
  bool updateShouldNotify(UiScale oldWidget) => oldWidget.zoom != zoom;
}

extension UiScaleX on BuildContext {
  double get uiZoom => UiScale.of(this);

  /// 字号：对应 V1 的 `calc(Npx * var(--ui-zoom, 1))`
  double fs(double size) => size * uiZoom;

  /// 控件高度：对应 V1 的 `--control-h`
  double get controlH => controlHeight * uiZoom;
}
