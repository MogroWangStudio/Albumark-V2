// 调节参数。
//
// 字段名与 V1 落盘格式完全一致：V1 的数据可以直接读入，迁移不需要逐字段翻译。
// 可选字段「缺省 = 中性」：V1 的重置会把键删掉而不是写 0 / 50，这里用可空类型
// 保持同一语义，避免迁移后参数被悄悄改写。

import 'dart:convert';

/// 降噪算法：平滑（快速模糊）/ 边缘保持（联合双边）/ 中值（去孤点噪斑）
enum DenoiseMethod {
  smooth('smooth'),
  edge('edge'),
  median('median');

  const DenoiseMethod(this.value);
  final String value;

  static DenoiseMethod parse(String? raw) => DenoiseMethod.values.firstWhere(
    (m) => m.value == raw,
    orElse: () => DenoiseMethod.edge,
  );
}

const DenoiseMethod denoiseDefault = DenoiseMethod.edge;

/// 降噪算法选项（label 为 i18n 键）
const List<({DenoiseMethod value, String label})> denoiseMethods = [
  (value: DenoiseMethod.smooth, label: '平滑'),
  (value: DenoiseMethod.edge, label: '边缘保持'),
  (value: DenoiseMethod.median, label: '中值'),
];

/// 晕影形状：椭圆随画幅 / 正圆
enum VignetteShape {
  ellipse('ellipse'),
  circle('circle');

  const VignetteShape(this.value);
  final String value;

  static VignetteShape parse(String? raw) => VignetteShape.values.firstWhere(
    (s) => s.value == raw,
    orElse: () => VignetteShape.ellipse,
  );
}

/// 晕影参数缺省值：与旧版固定曲线的观感一致
const int vignetteDefaultRadius = 50;
const int vignetteDefaultFeather = 50;
const VignetteShape vignetteDefaultShape = VignetteShape.ellipse;

/// 8 色带 [红, 橙, 黄, 绿, 青, 蓝, 紫, 洋红] 的分色偏移
class HslShift {
  const HslShift({required this.h, required this.s, required this.l});

  final List<double> h;
  final List<double> s;
  final List<double> l;

  static const int bandCount = 8;

  factory HslShift.neutral() => HslShift(
    h: List<double>.filled(bandCount, 0),
    s: List<double>.filled(bandCount, 0),
    l: List<double>.filled(bandCount, 0),
  );

  factory HslShift.fromJson(Map<String, Object?> json) => HslShift(
    h: _doubles(json['h']),
    s: _doubles(json['s']),
    l: _doubles(json['l']),
  );

  Map<String, Object?> toJson() => {'h': h, 's': s, 'l': l};

  bool get isNeutral =>
      !h.any((v) => v != 0) && !s.any((v) => v != 0) && !l.any((v) => v != 0);

  HslShift copyWith({List<double>? h, List<double>? s, List<double>? l}) =>
      HslShift(h: h ?? this.h, s: s ?? this.s, l: l ?? this.l);

  /// 改某一色带的某一项（0 = 色相，1 = 饱和度，2 = 亮度）
  HslShift withBand(int band, int channel, double value) {
    final next = [h, s, l][channel].toList();
    next[band] = value;
    return switch (channel) {
      0 => copyWith(h: next),
      1 => copyWith(s: next),
      _ => copyWith(l: next),
    };
  }

  @override
  bool operator ==(Object other) =>
      other is HslShift &&
      listEqualsDouble(h, other.h) &&
      listEqualsDouble(s, other.s) &&
      listEqualsDouble(l, other.l);

  @override
  int get hashCode => Object.hashAll([...h, ...s, ...l]);
}

/// 四条曲线各自的控制点（0–1 扁平数组），缺省即恒等
class Curves {
  const Curves({this.rgb, this.r, this.g, this.b});

  final List<double>? rgb;
  final List<double>? r;
  final List<double>? g;
  final List<double>? b;

  factory Curves.fromJson(Map<String, Object?> json) => Curves(
    rgb: _nullableDoubles(json['rgb']),
    r: _nullableDoubles(json['r']),
    g: _nullableDoubles(json['g']),
    b: _nullableDoubles(json['b']),
  );

  Map<String, Object?> toJson() => {
    if (rgb != null) 'rgb': rgb,
    if (r != null) 'r': r,
    if (g != null) 'g': g,
    if (b != null) 'b': b,
  };

  bool get isNeutral =>
      isCurveNeutral(rgb) &&
      isCurveNeutral(r) &&
      isCurveNeutral(g) &&
      isCurveNeutral(b);

  Curves withChannel(CurveChannel channel, List<double>? points) =>
      switch (channel) {
        CurveChannel.rgb => Curves(rgb: points, r: r, g: g, b: b),
        CurveChannel.r => Curves(rgb: rgb, r: points, g: g, b: b),
        CurveChannel.g => Curves(rgb: rgb, r: r, g: points, b: b),
        CurveChannel.b => Curves(rgb: rgb, r: r, g: g, b: points),
      };

  List<double>? channel(CurveChannel c) => switch (c) {
    CurveChannel.rgb => rgb,
    CurveChannel.r => r,
    CurveChannel.g => g,
    CurveChannel.b => b,
  };

  @override
  bool operator ==(Object other) =>
      other is Curves &&
      _sameNullableList(rgb, other.rgb) &&
      _sameNullableList(r, other.r) &&
      _sameNullableList(g, other.g) &&
      _sameNullableList(b, other.b);

  @override
  int get hashCode => Object.hash(
    rgb == null ? null : Object.hashAll(rgb!),
    r == null ? null : Object.hashAll(r!),
    g == null ? null : Object.hashAll(g!),
    b == null ? null : Object.hashAll(b!),
  );
}

/// 曲线通道：rgb 为合成通道（最后应用），r/g/b 为单通道
enum CurveChannel {
  rgb('rgb', 'RGB', '合成通道'),
  r('r', 'R', '红色通道'),
  g('g', 'G', '绿色通道'),
  b('b', 'B', '蓝色通道');

  const CurveChannel(this.value, this.label, this.hint);
  final String value;
  final String label;
  final String hint;
}

/// 统一滑杆列表的数值键（label 为 i18n 键）
enum AdjustKey {
  exposure('exposure', '曝光'),
  brightness('brightness', '亮度'),
  contrast('contrast', '对比度'),
  highlights('highlights', '高光'),
  shadows('shadows', '阴影'),
  temperature('temperature', '色温'),
  tint('tint', '色调'),
  vibrance('vibrance', '自然饱和度'),
  saturation('saturation', '饱和度'),
  dehaze('dehaze', '去雾'),
  clarity('clarity', '清晰度'),
  sharpen('sharpen', '锐化'),
  grain('grain', '颗粒');

  const AdjustKey(this.key, this.label);
  final String key;
  final String label;
}

/// HSL 色带：hue 为色相中心（度），swatch 用于 UI 色点
const List<({String label, double hue, String swatch})> hslBands = [
  (label: '红', hue: 0, swatch: '#e5484d'),
  (label: '橙', hue: 30, swatch: '#f76b15'),
  (label: '黄', hue: 60, swatch: '#f5d90a'),
  (label: '绿', hue: 120, swatch: '#46a758'),
  (label: '青', hue: 180, swatch: '#00a2c7'),
  (label: '蓝', hue: 240, swatch: '#3e63dd'),
  (label: '紫', hue: 270, swatch: '#8e4ec6'),
  (label: '洋红', hue: 300, swatch: '#d6409f'),
];

bool isCurveNeutral(List<double>? curve) => curve == null || curve.length < 4;

bool _sameNullableList(List<double>? a, List<double>? b) {
  if (a == null || b == null) return a == null && b == null;
  return listEqualsDouble(a, b);
}

bool listEqualsDouble(List<double> a, List<double> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

List<double> _doubles(Object? raw) =>
    (raw as List?)?.map((v) => (v as num).toDouble()).toList() ?? const [];

List<double>? _nullableDoubles(Object? raw) {
  if (raw is! List) return null;
  return raw.map((v) => (v as num).toDouble()).toList();
}

double _num(Object? raw) => raw is num ? raw.toDouble() : 0;

/// 调节参数。滑杆一律 -100~100；曲线为 0–1 的扁平控制点。
class Adjustments {
  const Adjustments({
    this.brightness = 0,
    this.exposure = 0,
    this.contrast = 0,
    this.shadows = 0,
    this.highlights = 0,
    this.temperature = 0,
    this.tint = 0,
    this.vibrance = 0,
    this.saturation = 0,
    this.vignette = 0,
    this.dehaze = 0,
    this.clarity = 0,
    this.sharpen = 0,
    this.grain = 0,
    this.curve,
    this.curves,
    this.hsl,
    this.denoise,
    this.denoiseMethod,
    this.vignetteRadius,
    this.vignetteFeather,
    this.vignetteShape,
  });

  final double brightness;
  final double exposure;
  final double contrast;
  final double shadows;
  final double highlights;
  final double temperature;
  final double tint;
  final double vibrance;
  final double saturation;
  final double vignette;
  final double dehaze;
  final double clarity;
  final double sharpen;
  final double grain;

  /// 合成（RGB）色调曲线：扁平化的 [x0,y0,x1,y1,…] 控制点，数值归一化到 0–1。
  /// 空数组 / null = 恒等曲线。旧数据只有这一条曲线，保留兼容。
  final List<double>? curve;

  /// 分通道曲线：r/g/b 为单通道，rgb 为合成曲线（在单通道之后应用）
  final Curves? curves;

  /// HSL 分色调整；null = 全部中性
  final HslShift? hsl;

  /// 降噪强度（0-100）；null / 0 = 关闭
  final double? denoise;
  final DenoiseMethod? denoiseMethod;

  /// 晕影起始半径（0-100，相对角落距离的百分比）；缺省 50
  final double? vignetteRadius;

  /// 晕影羽化过渡宽度（0-100）；缺省 50
  final double? vignetteFeather;

  /// 晕影形状：椭圆随画幅 / 正圆；缺省椭圆
  final VignetteShape? vignetteShape;

  static const Adjustments neutral = Adjustments();

  factory Adjustments.fromJson(Map<String, Object?> json) => Adjustments(
    brightness: _num(json['brightness']),
    exposure: _num(json['exposure']),
    contrast: _num(json['contrast']),
    shadows: _num(json['shadows']),
    highlights: _num(json['highlights']),
    temperature: _num(json['temperature']),
    tint: _num(json['tint']),
    vibrance: _num(json['vibrance']),
    saturation: _num(json['saturation']),
    vignette: _num(json['vignette']),
    dehaze: _num(json['dehaze']),
    clarity: _num(json['clarity']),
    sharpen: _num(json['sharpen']),
    grain: _num(json['grain']),
    curve: _nullableDoubles(json['curve']),
    curves: json['curves'] is Map
        ? Curves.fromJson((json['curves'] as Map).cast<String, Object?>())
        : null,
    hsl: json['hsl'] is Map
        ? HslShift.fromJson((json['hsl'] as Map).cast<String, Object?>())
        : null,
    denoise: json['denoise'] is num
        ? (json['denoise'] as num).toDouble()
        : null,
    denoiseMethod: json['denoiseMethod'] == null
        ? null
        : DenoiseMethod.parse(json['denoiseMethod'] as String),
    vignetteRadius: json['vignetteRadius'] is num
        ? (json['vignetteRadius'] as num).toDouble()
        : null,
    vignetteFeather: json['vignetteFeather'] is num
        ? (json['vignetteFeather'] as num).toDouble()
        : null,
    vignetteShape: json['vignetteShape'] == null
        ? null
        : VignetteShape.parse(json['vignetteShape'] as String),
  );

  Map<String, Object?> toJson() => {
    'brightness': brightness,
    'exposure': exposure,
    'contrast': contrast,
    'shadows': shadows,
    'highlights': highlights,
    'temperature': temperature,
    'tint': tint,
    'vibrance': vibrance,
    'saturation': saturation,
    'vignette': vignette,
    'dehaze': dehaze,
    'clarity': clarity,
    'sharpen': sharpen,
    'grain': grain,
    if (curve != null) 'curve': curve,
    if (curves != null) 'curves': curves!.toJson(),
    if (hsl != null) 'hsl': hsl!.toJson(),
    if (denoise != null) 'denoise': denoise,
    if (denoiseMethod != null) 'denoiseMethod': denoiseMethod!.value,
    if (vignetteRadius != null) 'vignetteRadius': vignetteRadius,
    if (vignetteFeather != null) 'vignetteFeather': vignetteFeather,
    if (vignetteShape != null) 'vignetteShape': vignetteShape,
  };

  double valueOf(AdjustKey key) => switch (key) {
    AdjustKey.exposure => exposure,
    AdjustKey.brightness => brightness,
    AdjustKey.contrast => contrast,
    AdjustKey.highlights => highlights,
    AdjustKey.shadows => shadows,
    AdjustKey.temperature => temperature,
    AdjustKey.tint => tint,
    AdjustKey.vibrance => vibrance,
    AdjustKey.saturation => saturation,
    AdjustKey.dehaze => dehaze,
    AdjustKey.clarity => clarity,
    AdjustKey.sharpen => sharpen,
    AdjustKey.grain => grain,
  };

  Adjustments withSlider(AdjustKey key, double value) => switch (key) {
    AdjustKey.exposure => copyWith(exposure: value),
    AdjustKey.brightness => copyWith(brightness: value),
    AdjustKey.contrast => copyWith(contrast: value),
    AdjustKey.highlights => copyWith(highlights: value),
    AdjustKey.shadows => copyWith(shadows: value),
    AdjustKey.temperature => copyWith(temperature: value),
    AdjustKey.tint => copyWith(tint: value),
    AdjustKey.vibrance => copyWith(vibrance: value),
    AdjustKey.saturation => copyWith(saturation: value),
    AdjustKey.dehaze => copyWith(dehaze: value),
    AdjustKey.clarity => copyWith(clarity: value),
    AdjustKey.sharpen => copyWith(sharpen: value),
    AdjustKey.grain => copyWith(grain: value),
  };

  Adjustments copyWith({
    double? brightness,
    double? exposure,
    double? contrast,
    double? shadows,
    double? highlights,
    double? temperature,
    double? tint,
    double? vibrance,
    double? saturation,
    double? vignette,
    double? dehaze,
    double? clarity,
    double? sharpen,
    double? grain,
    List<double>? curve,
    Curves? curves,
    HslShift? hsl,
    double? denoise,
    DenoiseMethod? denoiseMethod,
    double? vignetteRadius,
    double? vignetteFeather,
    VignetteShape? vignetteShape,
    bool clearCurve = false,
    bool clearCurves = false,
    bool clearHsl = false,
    bool clearDenoise = false,
    bool clearVignetteShape = false,
  }) => Adjustments(
    brightness: brightness ?? this.brightness,
    exposure: exposure ?? this.exposure,
    contrast: contrast ?? this.contrast,
    shadows: shadows ?? this.shadows,
    highlights: highlights ?? this.highlights,
    temperature: temperature ?? this.temperature,
    tint: tint ?? this.tint,
    vibrance: vibrance ?? this.vibrance,
    saturation: saturation ?? this.saturation,
    vignette: vignette ?? this.vignette,
    dehaze: dehaze ?? this.dehaze,
    clarity: clarity ?? this.clarity,
    sharpen: sharpen ?? this.sharpen,
    grain: grain ?? this.grain,
    curve: clearCurve ? null : (curve ?? this.curve),
    curves: clearCurves ? null : (curves ?? this.curves),
    hsl: clearHsl ? null : (hsl ?? this.hsl),
    denoise: clearDenoise ? null : (denoise ?? this.denoise),
    denoiseMethod: clearDenoise ? null : (denoiseMethod ?? this.denoiseMethod),
    vignetteRadius: vignetteRadius ?? this.vignetteRadius,
    vignetteFeather: vignetteFeather ?? this.vignetteFeather,
    vignetteShape: clearVignetteShape
        ? null
        : (vignetteShape ?? this.vignetteShape),
  );

  /// 两份调节参数是否完全一致（可选字段按各自缺省值参与比较）
  bool sameAs(Adjustments other) {
    for (final key in AdjustKey.values) {
      if (valueOf(key) != other.valueOf(key)) return false;
    }
    if (vignette != other.vignette) return false;
    if ((vignetteRadius ?? vignetteDefaultRadius) !=
        (other.vignetteRadius ?? vignetteDefaultRadius)) {
      return false;
    }
    if ((vignetteFeather ?? vignetteDefaultFeather) !=
        (other.vignetteFeather ?? vignetteDefaultFeather)) {
      return false;
    }
    if ((vignetteShape ?? vignetteDefaultShape) !=
        (other.vignetteShape ?? vignetteDefaultShape)) {
      return false;
    }
    if ((denoise ?? 0) != (other.denoise ?? 0)) return false;
    if ((denoise ?? 0) > 0 &&
        (denoiseMethod ?? denoiseDefault) !=
            (other.denoiseMethod ?? denoiseDefault)) {
      return false;
    }
    return jsonEncode(curve ?? const []) ==
            jsonEncode(other.curve ?? const []) &&
        jsonEncode(curves?.toJson()) == jsonEncode(other.curves?.toJson()) &&
        jsonEncode(hsl?.toJson()) == jsonEncode(other.hsl?.toJson());
  }

  bool get isNeutral => sameAs(neutral);

  @override
  bool operator ==(Object other) => other is Adjustments && sameAs(other);

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}
