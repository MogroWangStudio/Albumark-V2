// 由设计令牌生成 Flutter 的 ThemeData。
//
// V1 是纯 CSS 体系，没有 Material 组件；这里只借 ThemeData 承载配色、字号与
// 滚动条 / 文本选择等全局默认，界面本身仍用自绘的原子组件。

import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// 生成一套主题数据。
///
/// [uiZoom] 是 V1 的 --ui-zoom：只放大界面字号与控件高度，不动布局尺寸。
/// [fontFamily] 为空时用平台默认字体 + 回退栈。
ThemeData buildAppTheme({
  required AppThemeId id,
  double uiZoom = 1,
  String? fontFamily,
}) {
  final t = tokensOf(id);
  final scheme = ColorScheme(
    brightness: t.isDark ? Brightness.dark : Brightness.light,
    primary: t.accent,
    onPrimary: t.accentContrast,
    secondary: t.accentStrong,
    onSecondary: t.accentContrast,
    error: t.danger,
    onError: Colors.white,
    surface: t.surfaceSolid,
    onSurface: t.text,
  );

  TextStyle s(
    double size, {
    FontWeight weight = FontWeight.w400,
    Color? color,
  }) => TextStyle(
    fontSize: size * uiZoom,
    fontWeight: weight,
    color: color ?? t.text,
    height: 1.5,
    leadingDistribution: TextLeadingDistribution.even,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: t.isDark ? Brightness.dark : Brightness.light,
    colorScheme: scheme,
    scaffoldBackgroundColor: t.bg,
    canvasColor: t.canvas,
    dividerColor: t.line,
    fontFamily: (fontFamily?.isNotEmpty ?? false) ? fontFamily : null,
    fontFamilyFallback: fontFallback,
    splashFactory: NoSplash.splashFactory,
    highlightColor: t.hover,
    hoverColor: t.hover,
    focusColor: t.accentSoft,
    textTheme: TextTheme(
      displaySmall: s(fsHero, weight: FontWeight.w600),
      headlineSmall: s(fsHeading, weight: FontWeight.w600),
      titleMedium: s(fsStudioTitle, weight: FontWeight.w600),
      titleSmall: s(fsBody, weight: FontWeight.w500),
      bodyLarge: s(fsBody),
      bodyMedium: s(fsBody),
      bodySmall: s(fsLabel, color: t.text2),
      labelLarge: s(fsControl, weight: FontWeight.w500),
      labelMedium: s(fsControl),
      labelSmall: s(fsCaption, color: t.text3),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: t.surfaceSolid,
        borderRadius: BorderRadius.circular(rS),
        border: Border.all(color: t.line),
        boxShadow: t.shadow2,
      ),
      textStyle: s(fsNote, color: t.text2),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      waitDuration: const Duration(milliseconds: 400),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.hovered) ? t.text3 : t.lineStrong,
      ),
      trackColor: WidgetStateProperty.all(Colors.transparent),
      thickness: WidgetStateProperty.all(10),
      radius: const Radius.circular(5),
      thumbVisibility: WidgetStateProperty.all(false),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: t.accent,
      selectionColor: t.accentSoft,
      selectionHandleColor: t.accent,
    ),
    extensions: [t],
  );
}

/// 等宽文本样式（文件名模板 / 路径 / URL / 文件列表）
TextStyle monoStyle(BuildContext context, {double size = fsLabel}) {
  final t = ThemeTokens.of(context);
  return TextStyle(
    fontFamilyFallback: monoFallback,
    fontSize: size,
    color: t.text2,
    height: 1.5,
  );
}
