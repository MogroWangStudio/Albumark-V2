// 设计令牌：11 套主题的颜色、阴影、圆角、动效曲线。
//
// 数值与 V1 的 src/styles/tokens.css 逐项对应（不是「差不多」，是同一组数），
// 因此两代的界面观感一致。主题 id 与 V1 的 data-theme 取值相同。

import 'package:material_ui/material_ui.dart';

/// 主题 id。`auto` 不是一套配色，而是按系统深浅色在 dark / light 之间选择。
enum AppThemeId {
  auto('auto', '跟随系统', '浅色 / 深色随系统切换'),
  dark('dark', '深色', '纯黑底，照片更突出'),
  light('light', '浅色', '纯白底，照片是唯一焦点'),
  darkroom('darkroom', '暗房', '放大机旁的相纸台：暖黑墙面、安全灯余烬'),
  cyanotype('cyanotype', '蓝晒', '普鲁士蓝上晒出的白影'),
  infrared('infrared', '红外', '红外胶片的品红幻影'),
  silver('silver', '银盐', '硒调银盐相纸的冷黑与灰紫'),
  paper('paper', '纸墨', '宣纸、墨字、一枚朱砂印'),
  gallery('gallery', '画廊', '展墙、卡纸与黄铜牌'),
  daguerre('daguerre', '银版', '达盖尔银版：冷银灰上一点钴蓝'),
  chlorophyll('chlorophyll', '叶绿素', '叶片上晒出的绿影');

  const AppThemeId(this.id, this.label, this.hint);
  final String id;

  /// 显示名，同时是 i18n 键（V1 的 i18n 以中文原文为键）
  final String label;

  /// 悬停说明，同样是 i18n 键
  final String hint;

  static AppThemeId parse(String? raw) => AppThemeId.values.firstWhere(
    (t) => t.id == raw,
    orElse: () => AppThemeId.dark,
  );
}

/// 一套主题的配色与阴影
@immutable
class ThemeTokens extends ThemeExtension<ThemeTokens> {
  const ThemeTokens({
    required this.isDark,
    required this.bg,
    required this.canvas,
    required this.surface,
    required this.surfaceSolid,
    required this.panel,
    required this.raised,
    required this.hover,
    required this.active,
    required this.text,
    required this.text2,
    required this.text3,
    required this.line,
    required this.lineStrong,
    required this.accent,
    required this.accentStrong,
    required this.accentContrast,
    required this.accentSoft,
    required this.danger,
    required this.ok,
    required this.shadow2,
    required this.shadow3,
    required this.shadowPanel,
  });

  final bool isDark;

  /// 页面底色
  final Color bg;

  /// 舞台 / 照片区底色
  final Color canvas;

  /// 半透明材质（配合毛玻璃）
  final Color surface;

  /// surface 的不透明兜底
  final Color surfaceSolid;

  /// 浮动面板底色（不透明）
  final Color panel;

  /// 抬起的控件底色
  final Color raised;

  final Color hover;
  final Color active;

  final Color text;
  final Color text2;
  final Color text3;

  /// 发丝线
  final Color line;

  /// 输入框边框、滚动条滑块
  final Color lineStrong;

  final Color accent;
  final Color accentStrong;

  /// 压在 accent 上的文字色
  final Color accentContrast;

  /// 选中 / 激活的浅色填充
  final Color accentSoft;

  final Color danger;
  final Color ok;

  /// 浮层、下拉、右键菜单、Toast、项目卡片
  final List<BoxShadow> shadow2;

  /// 对话框
  final List<BoxShadow> shadow3;

  /// 浮动面板（刻意更轻）
  final List<BoxShadow> shadowPanel;

  static ThemeTokens of(BuildContext context) =>
      Theme.of(context).extension<ThemeTokens>()!;

  @override
  ThemeTokens copyWith({
    bool? isDark,
    Color? bg,
    Color? canvas,
    Color? surface,
    Color? surfaceSolid,
    Color? panel,
    Color? raised,
    Color? hover,
    Color? active,
    Color? text,
    Color? text2,
    Color? text3,
    Color? line,
    Color? lineStrong,
    Color? accent,
    Color? accentStrong,
    Color? accentContrast,
    Color? accentSoft,
    Color? danger,
    Color? ok,
    List<BoxShadow>? shadow2,
    List<BoxShadow>? shadow3,
    List<BoxShadow>? shadowPanel,
  }) => ThemeTokens(
    isDark: isDark ?? this.isDark,
    bg: bg ?? this.bg,
    canvas: canvas ?? this.canvas,
    surface: surface ?? this.surface,
    surfaceSolid: surfaceSolid ?? this.surfaceSolid,
    panel: panel ?? this.panel,
    raised: raised ?? this.raised,
    hover: hover ?? this.hover,
    active: active ?? this.active,
    text: text ?? this.text,
    text2: text2 ?? this.text2,
    text3: text3 ?? this.text3,
    line: line ?? this.line,
    lineStrong: lineStrong ?? this.lineStrong,
    accent: accent ?? this.accent,
    accentStrong: accentStrong ?? this.accentStrong,
    accentContrast: accentContrast ?? this.accentContrast,
    accentSoft: accentSoft ?? this.accentSoft,
    danger: danger ?? this.danger,
    ok: ok ?? this.ok,
    shadow2: shadow2 ?? this.shadow2,
    shadow3: shadow3 ?? this.shadow3,
    shadowPanel: shadowPanel ?? this.shadowPanel,
  );

  @override
  ThemeTokens lerp(ThemeExtension<ThemeTokens>? other, double t) {
    if (other is! ThemeTokens) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    List<BoxShadow> s(List<BoxShadow> a, List<BoxShadow> b) => t < 0.5 ? a : b;
    return ThemeTokens(
      isDark: t < 0.5 ? isDark : other.isDark,
      bg: c(bg, other.bg),
      canvas: c(canvas, other.canvas),
      surface: c(surface, other.surface),
      surfaceSolid: c(surfaceSolid, other.surfaceSolid),
      panel: c(panel, other.panel),
      raised: c(raised, other.raised),
      hover: c(hover, other.hover),
      active: c(active, other.active),
      text: c(text, other.text),
      text2: c(text2, other.text2),
      text3: c(text3, other.text3),
      line: c(line, other.line),
      lineStrong: c(lineStrong, other.lineStrong),
      accent: c(accent, other.accent),
      accentStrong: c(accentStrong, other.accentStrong),
      accentContrast: c(accentContrast, other.accentContrast),
      accentSoft: c(accentSoft, other.accentSoft),
      danger: c(danger, other.danger),
      ok: c(ok, other.ok),
      shadow2: s(shadow2, other.shadow2),
      shadow3: s(shadow3, other.shadow3),
      shadowPanel: s(shadowPanel, other.shadowPanel),
    );
  }
}

/* ------------------------------------------------------------------ 解析 */

Color _hex(String hex) {
  final h = hex.replaceAll('#', '');
  return Color(int.parse('ff$h', radix: 16));
}

Color _rgba(int r, int g, int b, double a) => Color.fromRGBO(r, g, b, a);

List<BoxShadow> _shadow(
  double dy,
  double blur,
  int r,
  int g,
  int b,
  double a,
) => [
  BoxShadow(offset: Offset(0, dy), blurRadius: blur, color: _rgba(r, g, b, a)),
];

/// 主题配色的文字表：与 tokens.css 的 CSS 变量一一对应。
/// 未列出的项继承 [darkBase]（V1 的 light 主题就是靠继承拿到橙色强调色）。
const Map<String, String> darkBase = {
  'bg': '#000000',
  'canvas': '#000000',
  'surface': 'rgba(32,29,25,0.78)',
  'surfaceSolid': '#201d1a',
  'panel': '#161310',
  'raised': '#2a2622',
  'hover': 'rgba(255,255,255,0.06)',
  'active': 'rgba(255,255,255,0.1)',
  'text': '#f0ede8',
  'text2': '#aca69d',
  'text3': '#7a746c',
  'line': 'rgba(255,255,255,0.08)',
  'lineStrong': 'rgba(255,255,255,0.16)',
  'accent': '#ffa72f',
  'accentStrong': '#e88f0e',
  'accentContrast': '#3a2400',
  'accentSoft': 'rgba(255,167,47,0.15)',
  'danger': '#e5604a',
  'ok': '#8fbf6f',
};

const Map<AppThemeId, Map<String, String>> _overrides = {
  AppThemeId.dark: {},
  AppThemeId.light: {
    'bg': '#ffffff',
    'canvas': '#ffffff',
    'surface': 'rgba(255,255,255,0.75)',
    'surfaceSolid': '#ffffff',
    'panel': '#ffffff',
    'raised': '#ffffff',
    'hover': 'rgba(0,0,0,0.05)',
    'active': 'rgba(0,0,0,0.09)',
    'text': '#26221e',
    'text2': '#6e675e',
    'text3': '#9c948a',
    'line': 'rgba(0,0,0,0.08)',
    'lineStrong': 'rgba(0,0,0,0.16)',
    'accentContrast': '#2e1d00',
  },
  AppThemeId.darkroom: {
    'bg': '#17120e',
    'canvas': '#0d0a07',
    'surface': 'rgba(45,34,25,0.82)',
    'surfaceSolid': '#251c15',
    'panel': '#1a1410',
    'raised': '#332720',
    'hover': 'rgba(255,214,170,0.06)',
    'active': 'rgba(255,214,170,0.1)',
    'text': '#f1e7da',
    'text2': '#b3a491',
    'text3': '#837463',
    'line': 'rgba(241,222,198,0.09)',
    'lineStrong': 'rgba(241,222,198,0.18)',
    'accent': '#e06b3a',
    'accentStrong': '#c65a2c',
    'accentContrast': '#2b1204',
    'accentSoft': 'rgba(224,107,58,0.16)',
    'danger': '#e05870',
    'ok': '#9dbb72',
  },
  AppThemeId.cyanotype: {
    'bg': '#0d1b28',
    'canvas': '#081420',
    'surface': 'rgba(23,42,60,0.82)',
    'surfaceSolid': '#152637',
    'panel': '#0f1e2c',
    'raised': '#1d3044',
    'hover': 'rgba(148,198,232,0.07)',
    'active': 'rgba(148,198,232,0.11)',
    'text': '#dde9f3',
    'text2': '#94aec2',
    'text3': '#5e7c93',
    'line': 'rgba(160,205,235,0.1)',
    'lineStrong': 'rgba(160,205,235,0.2)',
    'accent': '#5fa8cc',
    'accentStrong': '#4890b4',
    'accentContrast': '#06202e',
    'accentSoft': 'rgba(95,168,204,0.16)',
    'danger': '#e06e78',
    'ok': '#7fc9a2',
  },
  AppThemeId.infrared: {
    'bg': '#180d12',
    'canvas': '#120a0e',
    'surface': 'rgba(56,30,42,0.82)',
    'surfaceSolid': '#2c1a23',
    'panel': '#1f1319',
    'raised': '#38222d',
    'hover': 'rgba(244,200,216,0.06)',
    'active': 'rgba(244,200,216,0.1)',
    'text': '#f2e6ec',
    'text2': '#b299a6',
    'text3': '#826876',
    'line': 'rgba(240,210,224,0.09)',
    'lineStrong': 'rgba(240,210,224,0.18)',
    'accent': '#d0608a',
    'accentStrong': '#b64e78',
    'accentContrast': '#2a0714',
    'accentSoft': 'rgba(208,96,138,0.16)',
    'danger': '#e0503f',
    'ok': '#7fc9a2',
  },
  AppThemeId.silver: {
    'bg': '#0f1012',
    'canvas': '#0a0b0d',
    'surface': 'rgba(40,42,48,0.8)',
    'surfaceSolid': '#26282e',
    'panel': '#1a1c20',
    'raised': '#2e3138',
    'hover': 'rgba(220,214,230,0.06)',
    'active': 'rgba(220,214,230,0.1)',
    'text': '#eceaf0',
    'text2': '#a8a6b2',
    'text3': '#767482',
    'line': 'rgba(226,222,236,0.09)',
    'lineStrong': 'rgba(226,222,236,0.18)',
    'accent': '#a583a0',
    'accentStrong': '#8e6d89',
    'accentContrast': '#1f1420',
    'accentSoft': 'rgba(165,131,160,0.16)',
    'danger': '#d96078',
    'ok': '#82c29a',
  },
  AppThemeId.paper: {
    'bg': '#f5f0e6',
    'canvas': '#ebe5d7',
    'surface': 'rgba(252,249,241,0.85)',
    'surfaceSolid': '#fbf8f0',
    'panel': '#f9f5eb',
    'raised': '#fffdf6',
    'hover': 'rgba(72,58,36,0.05)',
    'active': 'rgba(72,58,36,0.09)',
    'text': '#2e281f',
    'text2': '#766b5a',
    'text3': '#a3977f',
    'line': 'rgba(72,58,36,0.13)',
    'lineStrong': 'rgba(72,58,36,0.24)',
    'accent': '#c2412a',
    'accentStrong': '#a53520',
    'accentContrast': '#fff6ec',
    'accentSoft': 'rgba(194,65,42,0.12)',
    'danger': '#ac3a4e',
    'ok': '#5f7d3a',
  },
  AppThemeId.gallery: {
    'bg': '#efebe3',
    'canvas': '#e5e0d5',
    'surface': 'rgba(250,248,244,0.85)',
    'surfaceSolid': '#faf8f3',
    'panel': '#f6f3ec',
    'raised': '#fffefb',
    'hover': 'rgba(56,46,30,0.05)',
    'active': 'rgba(56,46,30,0.09)',
    'text': '#221d15',
    'text2': '#6e6555',
    'text3': '#9a9080',
    'line': 'rgba(60,50,32,0.12)',
    'lineStrong': 'rgba(60,50,32,0.22)',
    'accent': '#86641f',
    'accentStrong': '#6d5118',
    'accentContrast': '#fffdf2',
    'accentSoft': 'rgba(134,100,31,0.14)',
    'danger': '#b3402e',
    'ok': '#567d46',
  },
  AppThemeId.daguerre: {
    'bg': '#f1f2f4',
    'canvas': '#e7e9ec',
    'surface': 'rgba(250,251,253,0.85)',
    'surfaceSolid': '#fafbfd',
    'panel': '#f5f7f9',
    'raised': '#ffffff',
    'hover': 'rgba(38,50,66,0.05)',
    'active': 'rgba(38,50,66,0.09)',
    'text': '#1f2530',
    'text2': '#5d6878',
    'text3': '#8f9aab',
    'line': 'rgba(40,52,70,0.12)',
    'lineStrong': 'rgba(40,52,70,0.22)',
    'accent': '#4a6fa5',
    'accentStrong': '#3a5a8c',
    'accentContrast': '#f5f9ff',
    'accentSoft': 'rgba(74,111,165,0.13)',
    'danger': '#b23a48',
    'ok': '#4d7d5c',
  },
  AppThemeId.chlorophyll: {
    'bg': '#f0f1e6',
    'canvas': '#e5e8d6',
    'surface': 'rgba(250,251,242,0.85)',
    'surfaceSolid': '#fafbf2',
    'panel': '#f5f7ea',
    'raised': '#fffef8',
    'hover': 'rgba(56,70,32,0.05)',
    'active': 'rgba(56,70,32,0.09)',
    'text': '#27301c',
    'text2': '#66704f',
    'text3': '#96a07e',
    'line': 'rgba(60,74,36,0.12)',
    'lineStrong': 'rgba(60,74,36,0.22)',
    'accent': '#5d7a3a',
    'accentStrong': '#4c6530',
    'accentContrast': '#f7fbef',
    'accentSoft': 'rgba(93,122,58,0.14)',
    'danger': '#ad3f50',
    'ok': '#3f8a68',
  },
};

/// 各主题的阴影（`0 dy blur rgba(...)`）
const Map<AppThemeId, (double dy, double blur, int r, int g, int b, double a)>
_shadow2 = {
  AppThemeId.dark: (8, 28, 0, 0, 0, 0.5),
  AppThemeId.light: (8, 28, 0, 0, 0, 0.12),
  AppThemeId.darkroom: (8, 28, 10, 5, 2, 0.55),
  AppThemeId.cyanotype: (8, 28, 2, 8, 14, 0.55),
  AppThemeId.infrared: (8, 28, 10, 2, 6, 0.55),
  AppThemeId.silver: (8, 28, 4, 4, 8, 0.55),
  AppThemeId.paper: (8, 28, 72, 52, 24, 0.16),
  AppThemeId.gallery: (8, 28, 58, 46, 26, 0.14),
  AppThemeId.daguerre: (8, 28, 40, 48, 62, 0.14),
  AppThemeId.chlorophyll: (8, 28, 52, 62, 28, 0.15),
};

const Map<AppThemeId, (double dy, double blur, int r, int g, int b, double a)>
_shadow3 = {
  AppThemeId.dark: (18, 56, 0, 0, 0, 0.6),
  AppThemeId.light: (18, 56, 0, 0, 0, 0.16),
  AppThemeId.darkroom: (18, 56, 10, 5, 2, 0.65),
  AppThemeId.cyanotype: (18, 56, 2, 8, 14, 0.65),
  AppThemeId.infrared: (18, 56, 10, 2, 6, 0.65),
  AppThemeId.silver: (18, 56, 4, 4, 8, 0.65),
  AppThemeId.paper: (18, 56, 72, 52, 24, 0.2),
  AppThemeId.gallery: (18, 56, 58, 46, 26, 0.18),
  AppThemeId.daguerre: (18, 56, 40, 48, 62, 0.18),
  AppThemeId.chlorophyll: (18, 56, 52, 62, 28, 0.19),
};

const Map<AppThemeId, (double dy, double blur, int r, int g, int b, double a)>
_shadowPanel = {
  AppThemeId.dark: (6, 22, 0, 0, 0, 0.42),
  AppThemeId.light: (6, 22, 0, 0, 0, 0.1),
  AppThemeId.darkroom: (6, 22, 10, 5, 2, 0.45),
  AppThemeId.cyanotype: (6, 22, 2, 8, 14, 0.45),
  AppThemeId.infrared: (6, 22, 10, 2, 6, 0.45),
  AppThemeId.silver: (6, 22, 4, 4, 8, 0.45),
  AppThemeId.paper: (6, 22, 72, 52, 24, 0.12),
  AppThemeId.gallery: (6, 22, 58, 46, 26, 0.11),
  AppThemeId.daguerre: (6, 22, 40, 48, 62, 0.11),
  AppThemeId.chlorophyll: (6, 22, 52, 62, 28, 0.12),
};

const Set<AppThemeId> _lightThemes = {
  AppThemeId.light,
  AppThemeId.paper,
  AppThemeId.gallery,
  AppThemeId.daguerre,
  AppThemeId.chlorophyll,
};

Color _parseColor(String raw) {
  final s = raw.trim();
  if (s.startsWith('#')) return _hex(s);
  // rgba(r,g,b,a)
  final m = RegExp(
    r'rgba\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*([\d.]+)\s*\)',
  ).firstMatch(s);
  if (m == null) throw FormatException('无法解析颜色：$raw');
  return _rgba(
    int.parse(m.group(1)!),
    int.parse(m.group(2)!),
    int.parse(m.group(3)!),
    double.parse(m.group(4)!),
  );
}

final Map<AppThemeId, ThemeTokens> _tokenCache = {};

/// 取一套主题的令牌。`auto` 需先由调用方解析成 dark / light。
ThemeTokens tokensOf(AppThemeId id) => _tokenCache.putIfAbsent(id, () {
  final spec = {...darkBase, ...?_overrides[id]};
  Color c(String key) => _parseColor(spec[key]!);
  final s2 = _shadow2[id]!;
  final s3 = _shadow3[id]!;
  final sp = _shadowPanel[id]!;
  return ThemeTokens(
    isDark: !_lightThemes.contains(id),
    bg: c('bg'),
    canvas: c('canvas'),
    surface: c('surface'),
    surfaceSolid: c('surfaceSolid'),
    panel: c('panel'),
    raised: c('raised'),
    hover: c('hover'),
    active: c('active'),
    text: c('text'),
    text2: c('text2'),
    text3: c('text3'),
    line: c('line'),
    lineStrong: c('lineStrong'),
    accent: c('accent'),
    accentStrong: c('accentStrong'),
    accentContrast: c('accentContrast'),
    accentSoft: c('accentSoft'),
    danger: c('danger'),
    ok: c('ok'),
    shadow2: _shadow(s2.$1, s2.$2, s2.$3, s2.$4, s2.$5, s2.$6),
    shadow3: _shadow(s3.$1, s3.$2, s3.$3, s3.$4, s3.$5, s3.$6),
    shadowPanel: _shadow(sp.$1, sp.$2, sp.$3, sp.$4, sp.$5, sp.$6),
  );
});

/* ------------------------------------------------------------------ 主题选择卡片 */

/// 主题选择卡片的预览色。V1 的 swatch 与 tokens.css 有几处刻意不同
/// （例如 light 的 canvas 是 #efedea 而不是 #ffffff），照抄即可。
class ThemeSwatch {
  const ThemeSwatch({
    required this.bg,
    required this.canvas,
    required this.accent,
    required this.text,
    required this.text2,
  });

  final Color bg;
  final Color canvas;
  final Color accent;
  final Color text;
  final Color text2;
}

final Map<AppThemeId, ThemeSwatch> themeSwatches = {
  AppThemeId.auto: ThemeSwatch(
    bg: _hex('#ffffff'),
    canvas: _hex('#141210'),
    accent: _hex('#ffa72f'),
    text: _hex('#26221e'),
    text2: _hex('#9c948a'),
  ),
  AppThemeId.light: ThemeSwatch(
    bg: _hex('#ffffff'),
    canvas: _hex('#efedea'),
    accent: _hex('#ffa72f'),
    text: _hex('#26221e'),
    text2: _hex('#9c948a'),
  ),
  AppThemeId.dark: ThemeSwatch(
    bg: _hex('#000000'),
    canvas: _hex('#161310'),
    accent: _hex('#ffa72f'),
    text: _hex('#f0ede8'),
    text2: _hex('#7a746c'),
  ),
  AppThemeId.darkroom: ThemeSwatch(
    bg: _hex('#17120e'),
    canvas: _hex('#0d0a07'),
    accent: _hex('#e06b3a'),
    text: _hex('#f1e7da'),
    text2: _hex('#837463'),
  ),
  AppThemeId.cyanotype: ThemeSwatch(
    bg: _hex('#0d1b28'),
    canvas: _hex('#081420'),
    accent: _hex('#5fa8cc'),
    text: _hex('#dde9f3'),
    text2: _hex('#5e7c93'),
  ),
  AppThemeId.infrared: ThemeSwatch(
    bg: _hex('#180d12'),
    canvas: _hex('#120a0e'),
    accent: _hex('#d0608a'),
    text: _hex('#f2e6ec'),
    text2: _hex('#826876'),
  ),
  AppThemeId.silver: ThemeSwatch(
    bg: _hex('#0f1012'),
    canvas: _hex('#0a0b0d'),
    accent: _hex('#a583a0'),
    text: _hex('#eceaf0'),
    text2: _hex('#767482'),
  ),
  AppThemeId.paper: ThemeSwatch(
    bg: _hex('#f5f0e6'),
    canvas: _hex('#ebe5d7'),
    accent: _hex('#c2412a'),
    text: _hex('#2e281f'),
    text2: _hex('#a3977f'),
  ),
  AppThemeId.gallery: ThemeSwatch(
    bg: _hex('#efebe3'),
    canvas: _hex('#e5e0d5'),
    accent: _hex('#86641f'),
    text: _hex('#221d15'),
    text2: _hex('#9a9080'),
  ),
  AppThemeId.daguerre: ThemeSwatch(
    bg: _hex('#f1f2f4'),
    canvas: _hex('#e7e9ec'),
    accent: _hex('#4a6fa5'),
    text: _hex('#1f2530'),
    text2: _hex('#8f9aab'),
  ),
  AppThemeId.chlorophyll: ThemeSwatch(
    bg: _hex('#f0f1e6'),
    canvas: _hex('#e5e8d6'),
    accent: _hex('#5d7a3a'),
    text: _hex('#27301c'),
    text2: _hex('#96a07e'),
  ),
};

/* ------------------------------------------------------------------ 全局尺度 */

/// 圆角
const double rS = 6;
const double rM = 10;
const double rL = 14;

/// 动效曲线
const Curve ease = Cubic(0.2, 0, 0, 1);
const Curve easeSoft = Cubic(0.22, 1, 0.36, 1);

/// 动效时长
const Duration durFast = Duration(milliseconds: 120);
const Duration durHover = Duration(milliseconds: 110);
const Duration dur = Duration(milliseconds: 220);
const Duration durSlow = Duration(milliseconds: 380);

/// 毛玻璃模糊（CSS `blur(20px) saturate(160%)`）
const double blurMaterialSigma = 20;
const double blurMaterialSaturate = 1.6;

/// 默认控件高度（乘以 UI 缩放）
const double controlHeight = 30;

/// UI 缩放档位
const List<double> uiZoomLevels = [0.9, 1, 1.1, 1.25];

/// 界面字体回退栈（与 --font-fallback 同序）
const List<String> fontFallback = [
  'PingFang SC',
  'Hiragino Sans GB',
  'Microsoft YaHei',
  'Helvetica Neue',
];

/// 等宽字体（文件名模板 / 路径 / URL / 文件列表）
const List<String> monoFallback = ['SF Mono', 'Menlo', 'Consolas', 'monospace'];

/// 字号档位（V1 用到的全部尺寸；实际使用时乘以 UI 缩放）
const double fsMicro = 10;
const double fsMicroHint = 10.5;
const double fsCaption = 11;
const double fsNote = 11.5;
const double fsLabel = 12;
const double fsControl = 12.5;
const double fsBody = 13;
const double fsSub = 13.5;
const double fsStudioTitle = 14;
const double fsHeading = 15;
const double fsEmoji = 18;
const double fsHero = 21;
const double fsOverlayHero = 22;
