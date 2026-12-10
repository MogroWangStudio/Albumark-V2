// 水印图层模型。
//
// 字段名与取值字面量与 V1 落盘格式完全一致（含 `self` / `rot` 这类关键字），
// 因此 V1 的项目与模板可以直接读入。Rust 侧的反序列化模型（core/types.rs）
// 是同一套 JSON 的镜像，两边改字段必须同步。

import 'dart:convert';

/* ------------------------------------------------------------------ 枚举 */

/// 混合模式
enum BlendMode {
  normal('normal'),
  multiply('multiply'),
  screen('screen'),
  overlay('overlay'),
  softLight('soft-light'),
  difference('difference'),
  luminosity('luminosity');

  const BlendMode(this.value);
  final String value;

  static BlendMode parse(String? raw) => BlendMode.values.firstWhere(
    (m) => m.value == raw,
    orElse: () => BlendMode.normal,
  );
}

/// 九宫格定位锚点
enum AnchorPreset {
  topLeft('top-left', 0, 0),
  topCenter('top-center', 1, 0),
  topRight('top-right', 2, 0),
  middleLeft('middle-left', 0, 1),
  middleCenter('middle-center', 1, 1),
  middleRight('middle-right', 2, 1),
  bottomLeft('bottom-left', 0, 2),
  bottomCenter('bottom-center', 1, 2),
  bottomRight('bottom-right', 2, 2);

  const AnchorPreset(this.value, this.col, this.row);
  final String value;

  /// 九宫格列（0 左 / 1 中 / 2 右）
  final int col;

  /// 九宫格行（0 上 / 1 中 / 2 下）
  final int row;

  static AnchorPreset parse(String? raw) => AnchorPreset.values.firstWhere(
    (a) => a.value == raw,
    orElse: () => AnchorPreset.middleCenter,
  );

  static AnchorPreset fromGrid(int col, int row) =>
      AnchorPreset.values.firstWhere(
        (a) => a.col == col && a.row == row,
        orElse: () => AnchorPreset.middleCenter,
      );
}

/// 自定义锚点的参照物
enum AnchorMode {
  /// 图片本身的九宫格（缺省，兼容旧数据）
  image('image'),

  /// 绑定另一个水印图层，定位点跟随父图层包围盒上的参考点
  layer('layer'),

  /// 图片内的任意坐标（anchorX / anchorY 百分比）
  custom('custom');

  const AnchorMode(this.value);
  final String value;

  static AnchorMode parse(String? raw) => AnchorMode.values.firstWhere(
    (m) => m.value == raw,
    orElse: () => AnchorMode.image,
  );
}

/// 多行文字在框内的水平对齐
enum TextAlign {
  left('left'),
  center('center'),
  right('right');

  const TextAlign(this.value);
  final String value;

  static TextAlign parse(String? raw) => TextAlign.values.firstWhere(
    (a) => a.value == raw,
    orElse: () => TextAlign.left,
  );
}

/// 背景图来源
enum BgSource {
  /// 当前照片自身（模糊填充效果）。JSON 字面量是 `self`
  self('self'),
  custom('custom');

  const BgSource(this.value);
  final String value;

  static BgSource parse(String? raw) => BgSource.values.firstWhere(
    (s) => s.value == raw,
    orElse: () => BgSource.self,
  );
}

/// 画布外扩模式
enum BgFit {
  /// 按背景图宽高比适配（缺省）
  background('background'),

  /// 手动控制横 / 纵外扩
  custom('custom');

  const BgFit(this.value);
  final String value;

  static BgFit parse(String? raw) => BgFit.values.firstWhere(
    (f) => f.value == raw,
    orElse: () => BgFit.background,
  );
}

/// 背景画幅比例预设（r 为宽/高；画布方向跟随照片方向）
const List<({String value, String label, double r})> bgRatioPresets = [
  (value: 'free', label: '自由', r: 0),
  (value: '1:1', label: '1 : 1', r: 1),
  (value: '4:5', label: '4 : 5', r: 4 / 5),
  (value: '3:2', label: '3 : 2', r: 3 / 2),
  (value: '16:9', label: '16 : 9', r: 16 / 9),
];

/// 解析预设为「画布宽/高」：横照片取横版形式（较大值），竖照片取竖版
double? bgRatioValue(String? value, double photoW, double photoH) {
  for (final p in bgRatioPresets) {
    if (p.value != value) continue;
    if (p.r <= 0) return null;
    final landscape = p.r > 1 / p.r ? p.r : 1 / p.r;
    return photoW >= photoH ? landscape : 1 / landscape;
  }
  return null;
}

/* ------------------------------------------------------------------ 子结构 */

/// 平铺：把图层按间距重复铺满画布
class TileOptions {
  const TileOptions({this.enabled = false, this.gapX = 0, this.gapY = 0});

  final bool enabled;

  /// 水平间距，占图层宽度的百分比
  final double gapX;

  /// 垂直间距，占图层高度的百分比
  final double gapY;

  factory TileOptions.fromJson(Map<String, Object?> json) => TileOptions(
    enabled: json['enabled'] == true,
    gapX: _num(json['gapX']),
    gapY: _num(json['gapY']),
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'gapX': gapX,
    'gapY': gapY,
  };

  TileOptions copyWith({bool? enabled, double? gapX, double? gapY}) =>
      TileOptions(
        enabled: enabled ?? this.enabled,
        gapX: gapX ?? this.gapX,
        gapY: gapY ?? this.gapY,
      );
}

class TextShadow {
  const TextShadow({
    this.enabled = false,
    this.blur = 0,
    this.opacity = 0,
    this.x = 0,
    this.y = 0,
  });

  final bool enabled;
  final double blur;
  final double opacity;
  final double x;
  final double y;

  factory TextShadow.fromJson(Map<String, Object?> json) => TextShadow(
    enabled: json['enabled'] == true,
    blur: _num(json['blur']),
    opacity: _num(json['opacity']),
    x: _num(json['x']),
    y: _num(json['y']),
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'blur': blur,
    'opacity': opacity,
    'x': x,
    'y': y,
  };

  TextShadow copyWith({
    bool? enabled,
    double? blur,
    double? opacity,
    double? x,
    double? y,
  }) => TextShadow(
    enabled: enabled ?? this.enabled,
    blur: blur ?? this.blur,
    opacity: opacity ?? this.opacity,
    x: x ?? this.x,
    y: y ?? this.y,
  );
}

class TextStroke {
  const TextStroke({
    this.enabled = false,
    this.width = 0,
    this.color = '#000000',
  });

  final bool enabled;
  final double width;
  final String color;

  factory TextStroke.fromJson(Map<String, Object?> json) => TextStroke(
    enabled: json['enabled'] == true,
    width: _num(json['width']),
    color: json['color'] as String? ?? '#000000',
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'width': width,
    'color': color,
  };

  TextStroke copyWith({bool? enabled, double? width, String? color}) =>
      TextStroke(
        enabled: enabled ?? this.enabled,
        width: width ?? this.width,
        color: color ?? this.color,
      );
}

class TextBackground {
  const TextBackground({
    this.enabled = false,
    this.color = '#000000',
    this.opacity = 0,
    this.padding = 0,
    this.radius = 0,
  });

  final bool enabled;
  final String color;
  final double opacity;
  final double padding;
  final double radius;

  factory TextBackground.fromJson(Map<String, Object?> json) => TextBackground(
    enabled: json['enabled'] == true,
    color: json['color'] as String? ?? '#000000',
    opacity: _num(json['opacity']),
    padding: _num(json['padding']),
    radius: _num(json['radius']),
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'color': color,
    'opacity': opacity,
    'padding': padding,
    'radius': radius,
  };

  TextBackground copyWith({
    bool? enabled,
    String? color,
    double? opacity,
    double? padding,
    double? radius,
  }) => TextBackground(
    enabled: enabled ?? this.enabled,
    color: color ?? this.color,
    opacity: opacity ?? this.opacity,
    padding: padding ?? this.padding,
    radius: radius ?? this.radius,
  );
}

/* ------------------------------------------------------------------ 图层 */

/// 水印图层：文本 / 图片 / 边框 / 背景
sealed class WatermarkLayer {
  const WatermarkLayer();

  String get id;
  String get name;
  bool get visible;
  String get type;

  Map<String, Object?> toJson();

  /// 边框 / 背景层没有独立位置，不参与框选与整组拖动
  bool get isPositional => this is PositionalLayer;

  static WatermarkLayer fromJson(Map<String, Object?> json) =>
      switch (json['type'] as String?) {
        'text' => TextLayer.fromJson(json),
        'image' => ImageLayer.fromJson(json),
        'border' => BorderLayer.fromJson(json),
        'background' => BackgroundLayer.fromJson(json),
        _ => throw FormatException('未知的水印图层类型：${json['type']}'),
      };

  static List<WatermarkLayer> listFromJson(String json) =>
      (jsonDecode(json) as List)
          .map(
            (e) => WatermarkLayer.fromJson((e as Map).cast<String, Object?>()),
          )
          .toList();

  static String listToJson(List<WatermarkLayer> layers) =>
      jsonEncode(layers.map((l) => l.toJson()).toList());
}

/// 文本 / 图片图层的公共几何
sealed class PositionalLayer extends WatermarkLayer {
  const PositionalLayer({
    required this.id,
    required this.name,
    this.visible = true,
    this.anchor = AnchorPreset.middleCenter,
    this.anchorMode,
    this.anchorParentId,
    this.anchorParent,
    this.anchorX,
    this.anchorY,
    this.offsetX = 0,
    this.offsetY = 0,
    this.scale = 0,
    this.rotation = 0,
    this.opacity = 100,
    this.blend = BlendMode.normal,
    this.tile = const TileOptions(),
  });

  @override
  final String id;
  @override
  final String name;
  @override
  final bool visible;

  /// 定位锚点（九宫格）。图层定位点 = 锚点 + 偏移
  final AnchorPreset anchor;

  /// 自定义锚点的参照物；缺省 = 图片本身的九宫格
  final AnchorMode? anchorMode;

  /// anchorMode = layer：父图层 id（只能是文本 / 图片图层）
  final String? anchorParentId;

  /// anchorMode = layer：父图层包围盒上的九宫格参考点
  final AnchorPreset? anchorParent;

  /// anchorMode = custom：定位点占图片宽 / 高的百分比（0–100）
  final double? anchorX;
  final double? anchorY;

  /// 相对锚点的偏移（可为负）。单位是「长边 1000px 参考画布上的像素」，
  /// 渲染时按照片长边等比换算——同一套水印在任意分辨率的照片上保持相同的
  /// 边距比例，界面上的数字不随照片变化。
  final double offsetX;
  final double offsetY;

  /// 基准尺寸占图片长边的百分比
  final double scale;

  /// 旋转角度（度）
  final double rotation;

  /// 不透明度 0-100
  final double opacity;

  final BlendMode blend;
  final TileOptions tile;

  Map<String, Object?> get baseJson => {
    'id': id,
    'name': name,
    'visible': visible,
    'anchor': anchor.value,
    if (anchorMode != null) 'anchorMode': anchorMode!.value,
    if (anchorParentId != null) 'anchorParentId': anchorParentId,
    if (anchorParent != null) 'anchorParent': anchorParent!.value,
    if (anchorX != null) 'anchorX': anchorX,
    if (anchorY != null) 'anchorY': anchorY,
    'offsetX': offsetX,
    'offsetY': offsetY,
    'scale': scale,
    'rotation': rotation,
    'opacity': opacity,
    'blend': blend.value,
    'tile': tile.toJson(),
  };
}

class TextLayer extends PositionalLayer {
  const TextLayer({
    required super.id,
    required super.name,
    super.visible,
    super.anchor,
    super.anchorMode,
    super.anchorParentId,
    super.anchorParent,
    super.anchorX,
    super.anchorY,
    super.offsetX,
    super.offsetY,
    super.scale,
    super.rotation,
    super.opacity,
    super.blend,
    super.tile,
    this.content = '',
    this.fontFamily = '',
    this.fontWeight = 400,
    this.italic = false,
    this.color = '#FFFFFF',
    this.letterSpacing = 0,
    this.lineHeight = 1.2,
    this.align = TextAlign.left,
    this.boxAnchor,
    this.shadow = const TextShadow(),
    this.stroke = const TextStroke(),
    this.background = const TextBackground(),
  });

  final String content;
  final String fontFamily;
  final double fontWeight;
  final bool italic;
  final String color;

  /// 字距（字号百分比）
  final double letterSpacing;
  final double lineHeight;
  final TextAlign align;

  /// 文字框锚点（九宫格）：文字框（含背景条）的哪个位置对准定位点。
  /// 缺省按「居中」处理（定位点落在框中心），兼容旧数据。
  final AnchorPreset? boxAnchor;

  final TextShadow shadow;
  final TextStroke stroke;
  final TextBackground background;

  @override
  String get type => 'text';

  factory TextLayer.fromJson(Map<String, Object?> json) => TextLayer(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    visible: json['visible'] != false,
    anchor: AnchorPreset.parse(json['anchor'] as String?),
    anchorMode: json['anchorMode'] == null
        ? null
        : AnchorMode.parse(json['anchorMode'] as String),
    anchorParentId: json['anchorParentId'] as String?,
    anchorParent: json['anchorParent'] == null
        ? null
        : AnchorPreset.parse(json['anchorParent'] as String),
    anchorX: _nullableNum(json['anchorX']),
    anchorY: _nullableNum(json['anchorY']),
    offsetX: _num(json['offsetX']),
    offsetY: _num(json['offsetY']),
    scale: _num(json['scale']),
    rotation: _num(json['rotation']),
    opacity: _num(json['opacity']),
    blend: BlendMode.parse(json['blend'] as String?),
    tile: json['tile'] is Map
        ? TileOptions.fromJson((json['tile'] as Map).cast<String, Object?>())
        : const TileOptions(),
    content: json['content'] as String? ?? '',
    fontFamily: json['fontFamily'] as String? ?? '',
    fontWeight: _num(json['fontWeight']),
    italic: json['italic'] == true,
    color: json['color'] as String? ?? '#FFFFFF',
    letterSpacing: _num(json['letterSpacing']),
    lineHeight: json['lineHeight'] is num
        ? (json['lineHeight'] as num).toDouble()
        : 1.2,
    align: TextAlign.parse(json['align'] as String?),
    boxAnchor: json['boxAnchor'] == null
        ? null
        : AnchorPreset.parse(json['boxAnchor'] as String),
    shadow: json['shadow'] is Map
        ? TextShadow.fromJson((json['shadow'] as Map).cast<String, Object?>())
        : const TextShadow(),
    stroke: json['stroke'] is Map
        ? TextStroke.fromJson((json['stroke'] as Map).cast<String, Object?>())
        : const TextStroke(),
    background: json['background'] is Map
        ? TextBackground.fromJson(
            (json['background'] as Map).cast<String, Object?>(),
          )
        : const TextBackground(),
  );

  @override
  Map<String, Object?> toJson() => {
    'type': 'text',
    ...baseJson,
    'content': content,
    'fontFamily': fontFamily,
    'fontWeight': fontWeight,
    'italic': italic,
    'color': color,
    'letterSpacing': letterSpacing,
    'lineHeight': lineHeight,
    'align': align.value,
    if (boxAnchor != null) 'boxAnchor': boxAnchor!.value,
    'shadow': shadow.toJson(),
    'stroke': stroke.toJson(),
    'background': background.toJson(),
  };

  TextLayer copyWith({
    String? id,
    String? name,
    bool? visible,
    AnchorPreset? anchor,
    AnchorMode? anchorMode,
    String? anchorParentId,
    AnchorPreset? anchorParent,
    double? anchorX,
    double? anchorY,
    double? offsetX,
    double? offsetY,
    double? scale,
    double? rotation,
    double? opacity,
    BlendMode? blend,
    TileOptions? tile,
    String? content,
    String? fontFamily,
    double? fontWeight,
    bool? italic,
    String? color,
    double? letterSpacing,
    double? lineHeight,
    TextAlign? align,
    AnchorPreset? boxAnchor,
    TextShadow? shadow,
    TextStroke? stroke,
    TextBackground? background,
    bool clearAnchorMode = false,
    bool clearAnchorParent = false,
    bool clearAnchorCustom = false,
    bool clearBoxAnchor = false,
  }) => TextLayer(
    id: id ?? this.id,
    name: name ?? this.name,
    visible: visible ?? this.visible,
    anchor: anchor ?? this.anchor,
    anchorMode: clearAnchorMode ? null : (anchorMode ?? this.anchorMode),
    anchorParentId: clearAnchorParent
        ? null
        : (anchorParentId ?? this.anchorParentId),
    anchorParent: clearAnchorParent
        ? null
        : (anchorParent ?? this.anchorParent),
    anchorX: clearAnchorCustom ? null : (anchorX ?? this.anchorX),
    anchorY: clearAnchorCustom ? null : (anchorY ?? this.anchorY),
    offsetX: offsetX ?? this.offsetX,
    offsetY: offsetY ?? this.offsetY,
    scale: scale ?? this.scale,
    rotation: rotation ?? this.rotation,
    opacity: opacity ?? this.opacity,
    blend: blend ?? this.blend,
    tile: tile ?? this.tile,
    content: content ?? this.content,
    fontFamily: fontFamily ?? this.fontFamily,
    fontWeight: fontWeight ?? this.fontWeight,
    italic: italic ?? this.italic,
    color: color ?? this.color,
    letterSpacing: letterSpacing ?? this.letterSpacing,
    lineHeight: lineHeight ?? this.lineHeight,
    align: align ?? this.align,
    boxAnchor: clearBoxAnchor ? null : (boxAnchor ?? this.boxAnchor),
    shadow: shadow ?? this.shadow,
    stroke: stroke ?? this.stroke,
    background: background ?? this.background,
  );
}

class ImageLayer extends PositionalLayer {
  const ImageLayer({
    required super.id,
    required super.name,
    super.visible,
    super.anchor,
    super.anchorMode,
    super.anchorParentId,
    super.anchorParent,
    super.anchorX,
    super.anchorY,
    super.offsetX,
    super.offsetY,
    super.scale,
    super.rotation,
    super.opacity,
    super.blend,
    super.tile,
    this.assetId = '',
    this.aspect = 1,
  });

  final String assetId;

  /// 宽高比（宽/高）
  final double aspect;

  @override
  String get type => 'image';

  factory ImageLayer.fromJson(Map<String, Object?> json) => ImageLayer(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    visible: json['visible'] != false,
    anchor: AnchorPreset.parse(json['anchor'] as String?),
    anchorMode: json['anchorMode'] == null
        ? null
        : AnchorMode.parse(json['anchorMode'] as String),
    anchorParentId: json['anchorParentId'] as String?,
    anchorParent: json['anchorParent'] == null
        ? null
        : AnchorPreset.parse(json['anchorParent'] as String),
    anchorX: _nullableNum(json['anchorX']),
    anchorY: _nullableNum(json['anchorY']),
    offsetX: _num(json['offsetX']),
    offsetY: _num(json['offsetY']),
    scale: _num(json['scale']),
    rotation: _num(json['rotation']),
    opacity: _num(json['opacity']),
    blend: BlendMode.parse(json['blend'] as String?),
    tile: json['tile'] is Map
        ? TileOptions.fromJson((json['tile'] as Map).cast<String, Object?>())
        : const TileOptions(),
    assetId: json['assetId'] as String? ?? '',
    aspect: json['aspect'] is num ? (json['aspect'] as num).toDouble() : 1,
  );

  @override
  Map<String, Object?> toJson() => {
    'type': 'image',
    ...baseJson,
    'assetId': assetId,
    'aspect': aspect,
  };

  ImageLayer copyWith({
    String? id,
    String? name,
    bool? visible,
    AnchorPreset? anchor,
    AnchorMode? anchorMode,
    String? anchorParentId,
    AnchorPreset? anchorParent,
    double? anchorX,
    double? anchorY,
    double? offsetX,
    double? offsetY,
    double? scale,
    double? rotation,
    double? opacity,
    BlendMode? blend,
    TileOptions? tile,
    String? assetId,
    double? aspect,
    bool clearAnchorMode = false,
    bool clearAnchorParent = false,
    bool clearAnchorCustom = false,
  }) => ImageLayer(
    id: id ?? this.id,
    name: name ?? this.name,
    visible: visible ?? this.visible,
    anchor: anchor ?? this.anchor,
    anchorMode: clearAnchorMode ? null : (anchorMode ?? this.anchorMode),
    anchorParentId: clearAnchorParent
        ? null
        : (anchorParentId ?? this.anchorParentId),
    anchorParent: clearAnchorParent
        ? null
        : (anchorParent ?? this.anchorParent),
    anchorX: clearAnchorCustom ? null : (anchorX ?? this.anchorX),
    anchorY: clearAnchorCustom ? null : (anchorY ?? this.anchorY),
    offsetX: offsetX ?? this.offsetX,
    offsetY: offsetY ?? this.offsetY,
    scale: scale ?? this.scale,
    rotation: rotation ?? this.rotation,
    opacity: opacity ?? this.opacity,
    blend: blend ?? this.blend,
    tile: tile ?? this.tile,
    assetId: assetId ?? this.assetId,
    aspect: aspect ?? this.aspect,
  );
}

/// 边框水印：在图片四周向外扩展画布，逐边独立控制宽度与颜色。
///
/// 宽度为设计像素（长边 1000px 基准），可叠加多层（图层列表靠前者更贴近照片）。
/// linked 为「四边同步」模式（缺省开启）：调整任一边同步四边；一旦各边数值
/// 不一致则自动断开，重新调至一致后可再次开启。
class BorderLayer extends WatermarkLayer {
  const BorderLayer({
    required this.id,
    required this.name,
    this.visible = true,
    this.linked,
    this.top = 0,
    this.right = 0,
    this.bottom = 0,
    this.left = 0,
    this.colorTop = '#FFFFFF',
    this.colorRight = '#FFFFFF',
    this.colorBottom = '#FFFFFF',
    this.colorLeft = '#FFFFFF',
  });

  @override
  final String id;
  @override
  final String name;
  @override
  final bool visible;
  final bool? linked;
  final double top;
  final double right;
  final double bottom;
  final double left;
  final String colorTop;
  final String colorRight;
  final String colorBottom;
  final String colorLeft;

  @override
  String get type => 'border';

  bool get isLinked => linked ?? true;

  /// 四边数值是否一致（决定「四边同步」开关能否重新打开）
  bool get isUniform => top == right && right == bottom && bottom == left;

  factory BorderLayer.fromJson(Map<String, Object?> json) => BorderLayer(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    visible: json['visible'] != false,
    linked: json['linked'] is bool ? json['linked'] as bool : null,
    top: _num(json['top']),
    right: _num(json['right']),
    bottom: _num(json['bottom']),
    left: _num(json['left']),
    colorTop: json['colorTop'] as String? ?? '#FFFFFF',
    colorRight: json['colorRight'] as String? ?? '#FFFFFF',
    colorBottom: json['colorBottom'] as String? ?? '#FFFFFF',
    colorLeft: json['colorLeft'] as String? ?? '#FFFFFF',
  );

  @override
  Map<String, Object?> toJson() => {
    'type': 'border',
    'id': id,
    'name': name,
    'visible': visible,
    if (linked != null) 'linked': linked,
    'top': top,
    'right': right,
    'bottom': bottom,
    'left': left,
    'colorTop': colorTop,
    'colorRight': colorRight,
    'colorBottom': colorBottom,
    'colorLeft': colorLeft,
  };

  BorderLayer copyWith({
    String? id,
    String? name,
    bool? visible,
    bool? linked,
    double? top,
    double? right,
    double? bottom,
    double? left,
    String? colorTop,
    String? colorRight,
    String? colorBottom,
    String? colorLeft,
  }) => BorderLayer(
    id: id ?? this.id,
    name: name ?? this.name,
    visible: visible ?? this.visible,
    linked: linked ?? this.linked,
    top: top ?? this.top,
    right: right ?? this.right,
    bottom: bottom ?? this.bottom,
    left: left ?? this.left,
    colorTop: colorTop ?? this.colorTop,
    colorRight: colorRight ?? this.colorRight,
    colorBottom: colorBottom ?? this.colorBottom,
    colorLeft: colorLeft ?? this.colorLeft,
  );

  /// 同步模式下改一条边，四边一起走
  BorderLayer withEdge({
    double? top,
    double? right,
    double? bottom,
    double? left,
  }) {
    if (!isLinked) {
      return copyWith(top: top, right: right, bottom: bottom, left: left);
    }
    final v = top ?? right ?? bottom ?? left ?? this.top;
    return copyWith(top: v, right: v, bottom: v, left: v);
  }
}

/// 背景水印：在图片外部扩展画布并铺一张背景图，照片浮于背景之上。
///
/// 渲染叠放自下而上：背景图 → 照片（可缩放 / 偏移 / 圆角 / 阴影）→ 边框环带
/// （有背景时边框只画在照片外围，不再扩展画布）→ 文字 / 图片水印。
/// 列表语义与其他图层一致：靠前者更贴近照片（画在更上层）。
class BackgroundLayer extends WatermarkLayer {
  const BackgroundLayer({
    required this.id,
    required this.name,
    this.visible = true,
    this.source = BgSource.self,
    this.assetId,
    this.aspect,
    this.fit = BgFit.background,
    this.ratio,
    this.expand = 0,
    this.expandX = 0,
    this.expandY = 0,
    this.blur = 0,
    this.overlayColor,
    this.overlayOpacity,
    this.photoScale = 100,
    this.offsetX = 0,
    this.offsetY = 0,
    this.radius = 0,
    this.shadow = 0,
  });

  @override
  final String id;
  @override
  final String name;
  @override
  final bool visible;

  /// 背景图来源：self = 当前照片自身；custom = 指定素材图
  final BgSource source;

  /// source 为 custom 时的素材 id 与宽高比（宽/高）
  final String? assetId;
  final double? aspect;

  final BgFit fit;

  /// 画幅比例预设（fit=background 时生效）；free = 按背景图比例
  final String? ratio;

  /// fit=background：外扩程度 0-100 —— 照片在画布中的面积占比余量
  final double expand;

  /// fit=custom：水平 / 垂直外扩，占照片对应边长的百分比（两侧对称）
  final double expandX;
  final double expandY;

  /// 高斯模糊强度 0-100，按画布长边百分比折算模糊半径
  final double blur;

  /// 颜色遮罩：铺在背景图之上、照片之下的纯色叠层。opacity 0 = 关闭
  final String? overlayColor;
  final double? overlayOpacity;

  /// 照片缩放百分比 30-150（100 = 原尺寸），超出画布部分被裁掉
  final double photoScale;

  /// 照片相对画布中心的偏移（设计像素，长边 1000px 基准）
  final double offsetX;
  final double offsetY;

  /// 照片圆角（设计像素，长边 1000px 基准），作用于照片 + 边框环带的组合外轮廓
  final double radius;

  /// 照片在背景上的投影强度 0-100
  final double shadow;

  @override
  String get type => 'background';

  factory BackgroundLayer.fromJson(Map<String, Object?> json) =>
      BackgroundLayer(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        visible: json['visible'] != false,
        source: BgSource.parse(json['source'] as String?),
        assetId: json['assetId'] as String?,
        aspect: _nullableNum(json['aspect']),
        fit: BgFit.parse(json['fit'] as String?),
        ratio: json['ratio'] as String?,
        expand: _num(json['expand']),
        expandX: _num(json['expandX']),
        expandY: _num(json['expandY']),
        blur: _num(json['blur']),
        overlayColor: json['overlayColor'] as String?,
        overlayOpacity: _nullableNum(json['overlayOpacity']),
        photoScale: json['photoScale'] is num
            ? (json['photoScale'] as num).toDouble()
            : 100,
        offsetX: _num(json['offsetX']),
        offsetY: _num(json['offsetY']),
        radius: _num(json['radius']),
        shadow: _num(json['shadow']),
      );

  @override
  Map<String, Object?> toJson() => {
    'type': 'background',
    'id': id,
    'name': name,
    'visible': visible,
    'source': source.value,
    if (assetId != null) 'assetId': assetId,
    if (aspect != null) 'aspect': aspect,
    'fit': fit.value,
    if (ratio != null) 'ratio': ratio,
    'expand': expand,
    'expandX': expandX,
    'expandY': expandY,
    'blur': blur,
    if (overlayColor != null) 'overlayColor': overlayColor,
    if (overlayOpacity != null) 'overlayOpacity': overlayOpacity,
    'photoScale': photoScale,
    'offsetX': offsetX,
    'offsetY': offsetY,
    'radius': radius,
    'shadow': shadow,
  };

  BackgroundLayer copyWith({
    String? id,
    String? name,
    bool? visible,
    BgSource? source,
    String? assetId,
    double? aspect,
    BgFit? fit,
    String? ratio,
    double? expand,
    double? expandX,
    double? expandY,
    double? blur,
    String? overlayColor,
    double? overlayOpacity,
    double? photoScale,
    double? offsetX,
    double? offsetY,
    double? radius,
    double? shadow,
    bool clearAsset = false,
    bool clearRatio = false,
    bool clearOverlay = false,
  }) => BackgroundLayer(
    id: id ?? this.id,
    name: name ?? this.name,
    visible: visible ?? this.visible,
    source: source ?? this.source,
    assetId: clearAsset ? null : (assetId ?? this.assetId),
    aspect: clearAsset ? null : (aspect ?? this.aspect),
    fit: fit ?? this.fit,
    ratio: clearRatio ? null : (ratio ?? this.ratio),
    expand: expand ?? this.expand,
    expandX: expandX ?? this.expandX,
    expandY: expandY ?? this.expandY,
    blur: blur ?? this.blur,
    overlayColor: clearOverlay ? null : (overlayColor ?? this.overlayColor),
    overlayOpacity: clearOverlay
        ? null
        : (overlayOpacity ?? this.overlayOpacity),
    photoScale: photoScale ?? this.photoScale,
    offsetX: offsetX ?? this.offsetX,
    offsetY: offsetY ?? this.offsetY,
    radius: radius ?? this.radius,
    shadow: shadow ?? this.shadow,
  );
}

/* ------------------------------------------------------------------ 素材 / 模板 */

/// 随模板 / 项目一起保存的水印素材（图片以 data URL 形式内嵌）
class SerializedAsset {
  const SerializedAsset({
    required this.id,
    required this.name,
    required this.dataUrl,
    required this.aspect,
  });

  final String id;
  final String name;
  final String dataUrl;
  final double aspect;

  factory SerializedAsset.fromJson(Map<String, Object?> json) =>
      SerializedAsset(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        dataUrl: json['dataUrl'] as String? ?? '',
        aspect: json['aspect'] is num ? (json['aspect'] as num).toDouble() : 1,
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'dataUrl': dataUrl,
    'aspect': aspect,
  };
}

class WatermarkTemplate {
  const WatermarkTemplate({
    required this.id,
    required this.name,
    this.builtin = false,
    this.createdAt,
    this.updatedAt,
    this.author,
    this.description,
    this.thumbnail,
    this.layers = const [],
    this.assets = const [],
  });

  final String id;
  final String name;
  final bool builtin;
  final int? createdAt;
  final int? updatedAt;

  /// 署名（作者 / 工作室），随模板保存与导出
  final String? author;

  /// 说明：这个模板的用途与用法
  final String? description;

  /// 自选的卡片封面（JPEG data URL）；缺省 = 按图层自动渲染缩略图
  final String? thumbnail;

  final List<WatermarkLayer> layers;
  final List<SerializedAsset> assets;

  factory WatermarkTemplate.fromJson(Map<String, Object?> json) =>
      WatermarkTemplate(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        builtin: json['builtin'] == true,
        createdAt: (json['createdAt'] as num?)?.toInt(),
        updatedAt: (json['updatedAt'] as num?)?.toInt(),
        author: json['author'] as String?,
        description: json['description'] as String?,
        thumbnail: json['thumbnail'] as String?,
        layers: (json['layers'] as List? ?? const [])
            .map(
              (e) =>
                  WatermarkLayer.fromJson((e as Map).cast<String, Object?>()),
            )
            .toList(),
        assets: (json['assets'] as List? ?? const [])
            .map(
              (e) =>
                  SerializedAsset.fromJson((e as Map).cast<String, Object?>()),
            )
            .toList(),
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    if (builtin) 'builtin': true,
    if (createdAt != null) 'createdAt': createdAt,
    if (updatedAt != null) 'updatedAt': updatedAt,
    if (author != null) 'author': author,
    if (description != null) 'description': description,
    if (thumbnail != null) 'thumbnail': thumbnail,
    'layers': layers.map((l) => l.toJson()).toList(),
    'assets': assets.map((a) => a.toJson()).toList(),
  };

  WatermarkTemplate copyWith({
    String? id,
    String? name,
    bool? builtin,
    int? createdAt,
    int? updatedAt,
    String? author,
    String? description,
    String? thumbnail,
    List<WatermarkLayer>? layers,
    List<SerializedAsset>? assets,
  }) => WatermarkTemplate(
    id: id ?? this.id,
    name: name ?? this.name,
    builtin: builtin ?? this.builtin,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    author: author ?? this.author,
    description: description ?? this.description,
    thumbnail: thumbnail ?? this.thumbnail,
    layers: layers ?? this.layers,
    assets: assets ?? this.assets,
  );
}

/* ------------------------------------------------------------------ V1 数据迁移 */

/// 旧版内置模板误用中文令牌（{机型} 等）；令牌键实为英文，读入时一次性改写
const Map<String, String> _cnTokenKeys = {
  '机型': 'Model',
  '镜头': 'Lens',
  '光圈': 'Aperture',
  '快门': 'Shutter',
  '感光度': 'ISO',
  '焦距': 'FocalLength',
  '拍摄日期': 'DateTime',
  '作者': 'Artist',
  '文件名': 'FileName',
};

final RegExp _cnTokenPattern = RegExp('\\{(${_cnTokenKeys.keys.join('|')})\\}');

String migrateTokens(String text) => text.replaceAllMapped(
  _cnTokenPattern,
  (m) => '{${_cnTokenKeys[m.group(1)]}}',
);

/// 旧版百分比坐标 → 锚点 + 偏移 的迁移；文字框锚点缺省跟随定位锚点。
WatermarkLayer migrateLayer(WatermarkLayer layer) {
  // 边框 / 背景层没有锚点 / 偏移几何，原样保留
  if (layer is! PositionalLayer) return layer;
  final json = Map<String, Object?>.from(layer.toJson());
  if (json['anchor'] is! String) {
    final legacyX = (json['x'] as num?)?.toDouble() ?? 50;
    final legacyY = (json['y'] as num?)?.toDouble() ?? 50;
    final col = legacyX < 25 ? 0 : (legacyX < 75 ? 1 : 2);
    final row = legacyY < 25 ? 0 : (legacyY < 75 ? 1 : 2);
    json
      ..remove('x')
      ..remove('y')
      ..['anchor'] = AnchorPreset.fromGrid(col, row).value
      ..['offsetX'] = legacyX - col * 50
      ..['offsetY'] = legacyY - row * 50;
  }
  if (json['type'] == 'text') {
    // 文字框缺省对齐定位锚点：贴边文字向图内展开，默认框中心会压在角落
    // 定位点上越界
    json['boxAnchor'] ??= json['anchor'];
    final content = json['content'] as String? ?? '';
    final migrated = migrateTokens(content);
    if (migrated != content) json['content'] = migrated;
  }
  return WatermarkLayer.fromJson(json);
}

/// 偏移单位迁移：更早的数据按「图片长边百分比」存储，后来改成 px。
///
/// 那个 px 是原图尺度；现在统一为「长边 1000px 参考画布」的设计像素，
/// 数值本身不变，这里只是把百分比按 1000px 基准折算（百分比数值 ×10）。
WatermarkLayer migrateOffsetsToPx(WatermarkLayer layer) {
  if (layer is! PositionalLayer) return layer;
  return switch (layer) {
    TextLayer l => l.copyWith(
      offsetX: (l.offsetX * 10).roundToDouble(),
      offsetY: (l.offsetY * 10).roundToDouble(),
    ),
    ImageLayer l => l.copyWith(
      offsetX: (l.offsetX * 10).roundToDouble(),
      offsetY: (l.offsetY * 10).roundToDouble(),
    ),
  };
}

double _num(Object? raw) => raw is num ? raw.toDouble() : 0;

double? _nullableNum(Object? raw) => raw is num ? raw.toDouble() : null;
