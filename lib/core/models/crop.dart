// 裁剪与裁剪框几何。
//
// 裁剪区域是归一化矩形（0–1），相对「翻转 + 旋转后」的源图；渲染时先翻转、
// 再旋转，最后取样矩形。旋转后的图片是一块斜着的四边形，所以裁剪框的
// 「放得下」判定不是简单的边界比较，而是与四边形做凸域判定 + 二分收敛。

import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

/// 归一化裁剪区域。rot 为旋转角度（度，-359–360），flip 为轴镜像。
class Crop {
  const Crop({
    this.x = 0,
    this.y = 0,
    this.w = 1,
    this.h = 1,
    this.rot,
    this.flipH = false,
    this.flipV = false,
  });

  final double x;
  final double y;
  final double w;
  final double h;
  final double? rot;
  final bool flipH;
  final bool flipV;

  static const Crop full = Crop();

  factory Crop.fromJson(Map<String, Object?> json) => Crop(
    x: (json['x'] as num?)?.toDouble() ?? 0,
    y: (json['y'] as num?)?.toDouble() ?? 0,
    w: (json['w'] as num?)?.toDouble() ?? 1,
    h: (json['h'] as num?)?.toDouble() ?? 1,
    rot: (json['rot'] as num?)?.toDouble(),
    flipH: json['flipH'] == true,
    flipV: json['flipV'] == true,
  );

  Map<String, Object?> toJson() => {
    'x': x,
    'y': y,
    'w': w,
    'h': h,
    if (rot != null) 'rot': rot,
    if (flipH) 'flipH': true,
    if (flipV) 'flipV': true,
  };

  Crop copyWith({
    double? x,
    double? y,
    double? w,
    double? h,
    double? rot,
    bool? flipH,
    bool? flipV,
  }) => Crop(
    x: x ?? this.x,
    y: y ?? this.y,
    w: w ?? this.w,
    h: h ?? this.h,
    rot: rot ?? this.rot,
    flipH: flipH ?? this.flipH,
    flipV: flipV ?? this.flipV,
  );

  /// 换掉矩形部分，保留翻转 / 旋转
  Crop withRect(CropRect r) => copyWith(x: r.x, y: r.y, w: r.w, h: r.h);

  CropRect get rect => CropRect(x: x, y: y, w: w, h: h);

  @override
  bool operator ==(Object other) =>
      other is Crop &&
      x == other.x &&
      y == other.y &&
      w == other.w &&
      h == other.h &&
      rot == other.rot &&
      flipH == other.flipH &&
      flipV == other.flipV;

  @override
  int get hashCode => Object.hash(x, y, w, h, rot, flipH, flipV);
}

/// 裁剪框最小边（归一化），防止拖成不可用的细条
const double cropMin = 0.05;

/// 旋转角度范围（度）：整圈可调，下限取 -359 免得与「没转」在数值上混淆
const double cropRotMin = -359;
const double cropRotMax = 360;

double cropRotOf(Crop? c) {
  final r = c?.rot;
  if (r == null || r == 0) return 0;
  return r.clamp(cropRotMin, cropRotMax);
}

/// 是否真的转过了：±360 视为未旋转（三角函数在那里会留下极小的浮点残差）
bool isCropRotated(Crop? c) {
  final rad = cropRotOf(c) * math.pi / 180;
  return math.sin(rad).abs() > 1e-9 || (math.cos(rad) - 1).abs() > 1e-9;
}

/// 「翻转 + 旋转」后的源图尺寸（θ 的轴对齐包围盒）
Size cropSourceSize(double w0, double h0, Crop? c) {
  final rad = cropRotOf(c) * math.pi / 180;
  if (c == null || (!c.flipH && !c.flipV && rad == 0)) return Size(w0, h0);
  final cos = math.cos(rad).abs();
  final sin = math.sin(rad).abs();
  return Size(w0 * cos + h0 * sin, w0 * sin + h0 * cos);
}

/// 最终输出尺寸：变换后源图中裁剪矩形的像素尺寸
Size croppedSize(double w0, double h0, Crop? c) {
  if (c == null) return Size(w0, h0);
  final s = cropSourceSize(w0, h0, c);
  return Size(
    math.max(1.0, (c.w * s.width).roundToDouble()),
    math.max(1.0, (c.h * s.height).roundToDouble()),
  );
}

/// 旋转 θ 后完全落在原内容内的最大轴对齐矩形。
///
/// 经典几何：短边受两条对角线约束时按半约束求解，否则按投影公式（全约束）
/// 求解；返回的 (宽, 高) 始终对应原内容的方向——竖图的内接矩形保持竖向，
/// 旋转不会突然转为横向。
Size rotatedInnerRect(double w0, double h0, double deg) {
  if (w0 <= 0 || h0 <= 0) return Size.zero;
  final rad = deg * math.pi / 180;
  final widthIsLonger = w0 >= h0;
  final sideLong = widthIsLonger ? w0 : h0;
  final sideShort = widthIsLonger ? h0 : w0;
  final sinA = math.sin(rad).abs();
  final cosA = math.cos(rad).abs();
  late final double wr;
  late final double hr;
  if (sideShort <= 2 * sinA * cosA * sideLong || (sinA - cosA).abs() < 1e-10) {
    // 半约束：原内容的一条边被两个角点触到
    final x = 0.5 * sideShort;
    wr = widthIsLonger ? x / sinA : x / cosA;
    hr = widthIsLonger ? x / cosA : x / sinA;
  } else {
    // 全约束：内接矩形触到原内容的三条边
    final cos2a = cosA * cosA - sinA * sinA;
    wr = (w0 * cosA - h0 * sinA) / cos2a;
    hr = (h0 * cosA - w0 * sinA) / cos2a;
  }
  return Size(wr, hr);
}

/* ---------- 裁剪框几何 ---------- */

class CropRect {
  const CropRect({
    required this.x,
    required this.y,
    required this.w,
    required this.h,
  });

  final double x;
  final double y;
  final double w;
  final double h;

  double get right => x + w;
  double get bottom => y + h;

  CropRect copyWith({double? x, double? y, double? w, double? h}) =>
      CropRect(x: x ?? this.x, y: y ?? this.y, w: w ?? this.w, h: h ?? this.h);

  @override
  bool operator ==(Object other) =>
      other is CropRect &&
      x == other.x &&
      y == other.y &&
      w == other.w &&
      h == other.h;

  @override
  int get hashCode => Object.hash(x, y, w, h);

  @override
  String toString() => 'CropRect($x, $y, $w, $h)';
}

/// 旋转后图片内容的四角（归一化，顺时针）；未旋转时即单位方形
typedef CropQuad = List<Offset>;

/// 缩放后的安全边距。
///
/// 旋转画布的边界由抗锯齿像素画出，裁剪框贴着它取样会把半透明的边缘像素
/// （JPEG 上表现为一道暗边）带进成片，因此旋转状态下把「可裁区域」向内让
/// 约 1.5 源像素。未旋转时不缩，保留整图即整图的语义。
({double sx, double sy}) _quadSafetyScale(double w0, double h0, Crop? c) {
  if (!isCropRotated(c) || w0 <= 0 || h0 <= 0) return (sx: 1, sy: 1);
  final src = cropSourceSize(w0, h0, c);
  return (
    sx: math.max(0.9, 1 - 1.5 / math.max(1.0, src.width)),
    sy: math.max(0.9, 1 - 1.5 / math.max(1.0, src.height)),
  );
}

/// 旋转（+ 翻转）后图片内容在归一化包围盒中的四角
CropQuad cropQuad(double w0, double h0, Crop? c) {
  final src = cropSourceSize(w0, h0, c);
  final s = _quadSafetyScale(w0, h0, c);
  final rad = cropRotOf(c) * math.pi / 180;
  final cos = math.cos(rad);
  final sin = math.sin(rad);
  final hw = math.max(1e-6, w0) / 2;
  final hh = math.max(1e-6, h0) / 2;
  final fx = (c?.flipH ?? false) ? -1.0 : 1.0;
  final fy = (c?.flipV ?? false) ? -1.0 : 1.0;
  final sw = math.max(1e-6, src.width);
  final sh = math.max(1e-6, src.height);
  Offset corner(double lx, double ly) {
    final x = lx * fx;
    final y = ly * fy;
    return Offset(
      0.5 + ((cos * x - sin * y) / sw) * s.sx,
      0.5 + ((sin * x + cos * y) / sh) * s.sy,
    );
  }

  return [corner(-hw, -hh), corner(hw, -hh), corner(hw, hh), corner(-hw, hh)];
}

/// 点是否在凸四边形内（含边界；容差按归一化尺度取极小值）
bool _pointInQuad(Offset p, CropQuad quad, {double eps = 1e-9}) {
  var pos = false;
  var neg = false;
  for (var i = 0; i < 4; i++) {
    final a = quad[i];
    final b = quad[(i + 1) % 4];
    final cross = (b.dx - a.dx) * (p.dy - a.dy) - (b.dy - a.dy) * (p.dx - a.dx);
    if (cross > eps) {
      pos = true;
    } else if (cross < -eps) {
      neg = true;
    }
    if (pos && neg) return false;
  }
  return true;
}

/// 矩形是否完整落在图片内：矩形与图片都凸，判四角即可
bool rectInQuad(CropRect r, CropQuad quad) =>
    _pointInQuad(Offset(r.x, r.y), quad) &&
    _pointInQuad(Offset(r.right, r.y), quad) &&
    _pointInQuad(Offset(r.x, r.bottom), quad) &&
    _pointInQuad(Offset(r.right, r.bottom), quad);

CropRect _lerpRect(CropRect a, CropRect b, double t) => CropRect(
  x: a.x + (b.x - a.x) * t,
  y: a.y + (b.y - a.y) * t,
  w: a.w + (b.w - a.w) * t,
  h: a.h + (b.h - a.h) * t,
);

/// 把目标矩形沿「起点 → 目标」的线段收敛到图片内，返回最接近目标的可放位置。
///
/// 可行域是凸的：图片每条边对矩形的四角各给出一个线性不等式，所以从起点出发
/// 在线段上二分就能取到临界点——拖动时框会贴着图片边界停下，而不是被整体拖回
/// 某一个固定区域。
CropRect fitRectInQuad(
  CropRect start,
  CropRect target,
  CropQuad quad, {
  int steps = 20,
}) {
  if (rectInQuad(target, quad)) return target;
  var lo = 0.0;
  var hi = 1.0;
  for (var i = 0; i < steps; i++) {
    final mid = (lo + hi) / 2;
    if (rectInQuad(_lerpRect(start, target, mid), quad)) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return _lerpRect(start, target, lo);
}

/// 以给定中心等比缩放矩形，求仍能放下的最大比例（1 = 原样放得下）
double fitScaleInQuad(
  double cx,
  double cy,
  double w,
  double h,
  CropQuad quad, {
  int steps = 20,
}) {
  CropRect at(double s) =>
      CropRect(x: cx - (w * s) / 2, y: cy - (h * s) / 2, w: w * s, h: h * s);
  if (rectInQuad(at(1), quad)) return 1;
  var lo = 0.0;
  var hi = 1.0;
  for (var i = 0; i < steps; i++) {
    final mid = (lo + hi) / 2;
    if (rectInQuad(at(mid), quad)) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return lo;
}

/// 旋转后的最大内接矩形（归一化、居中）：角度变化后收框的参照物
CropRect inscribedCropRect(double w0, double h0, Crop? c) {
  if (!isCropRotated(c) || w0 <= 0 || h0 <= 0) {
    return const CropRect(x: 0, y: 0, w: 1, h: 1);
  }
  final src = cropSourceSize(w0, h0, c);
  final s = _quadSafetyScale(w0, h0, c);
  final inner = rotatedInnerRect(w0, h0, cropRotOf(c));
  final w = math.min(1.0, (inner.width / math.max(1e-6, src.width)) * s.sx);
  final h = math.min(1.0, (inner.height / math.max(1e-6, src.height)) * s.sy);
  return CropRect(x: (1 - w) / 2, y: (1 - h) / 2, w: w, h: h);
}

/// 把矩形收进图片：已经放得下就原样返回，否则从内接框朝它滑动取最接近的
/// 可行位置——旋转角变化后原来的框可能越界，收框时尽量保住用户框好的构图。
CropRect containCropRect(CropRect rect, double w0, double h0, Crop? c) {
  final quad = cropQuad(w0, h0, c);
  if (rectInQuad(rect, quad)) return rect;
  final ref = inscribedCropRect(w0, h0, c);
  final fit = fitRectInQuad(ref, rect, quad);
  final bumped = CropRect(
    x: fit.x,
    y: fit.y,
    w: math.max(cropMin, fit.w),
    h: math.max(cropMin, fit.h),
  );
  return rectInQuad(bumped, quad) ? bumped : ref;
}

/// 平移裁剪框：整块移动时用，贴边后允许沿边滑动。
///
/// 只在「起点 → 目标」连线上二分会让对角线拖动发粘：斜着往上走撞到斜边后，
/// 明明还能继续往右挪，框却整个停住。这里先沿连线收敛到可行点，再逐轴把
/// 剩下的位移补齐（两轴顺序各试一遍，取离目标更近的那个）——手感变成
/// 「这一边撞到边界，另一边继续走」。
CropRect moveRectInQuad(
  CropRect start,
  CropRect target,
  CropQuad quad, {
  int steps = 20,
}) {
  if (rectInQuad(target, quad)) return target;
  final base = fitRectInQuad(start, target, quad, steps: steps);
  final gapX = target.x - start.x;
  final gapY = target.y - start.y;

  CropRect slide(bool xFirst) {
    var cur = base;
    for (final axis in xFirst ? const ['x', 'y'] : const ['y', 'x']) {
      final startAxis = axis == 'x' ? start.x : start.y;
      final curAxis = axis == 'x' ? cur.x : cur.y;
      final gap = (axis == 'x' ? gapX : gapY) - (curAxis - startAxis);
      if (gap.abs() < 1e-9) continue;
      final from = cur;
      var lo = 0.0;
      var hi = 1.0;
      for (var i = 0; i < steps; i++) {
        final mid = (lo + hi) / 2;
        final moved = axis == 'x'
            ? from.copyWith(x: from.x + gap * mid)
            : from.copyWith(y: from.y + gap * mid);
        if (rectInQuad(moved, quad)) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
      cur = axis == 'x'
          ? from.copyWith(x: from.x + gap * lo)
          : from.copyWith(y: from.y + gap * lo);
    }
    return cur;
  }

  final a = slide(true);
  final b = slide(false);
  double miss(CropRect r) => (r.x - target.x).abs() + (r.y - target.y).abs();
  return miss(a) <= miss(b) ? a : b;
}

/// 比例预设：ratio 为像素宽高比（w/h），null = 自由
const List<({String value, String label, double? ratio})> cropRatios = [
  (value: 'free', label: '自由', ratio: null),
  (value: '1:1', label: '1:1', ratio: 1),
  (value: '4:3', label: '4:3', ratio: 4 / 3),
  (value: '3:4', label: '3:4', ratio: 3 / 4),
  (value: '16:9', label: '16:9', ratio: 16 / 9),
  (value: '9:16', label: '9:16', ratio: 9 / 16),
];

/// 取比例值；自定义比例写作 custom:W:H（W/H 均为正数才有效）
double? cropRatioOf(String value) {
  if (value.startsWith('custom:')) {
    final parts = value.split(':');
    if (parts.length != 3) return null;
    final w = double.tryParse(parts[1]);
    final h = double.tryParse(parts[2]);
    if (w == null || h == null || w <= 0 || h <= 0) return null;
    return w / h;
  }
  for (final r in cropRatios) {
    if (r.value == value) return r.ratio;
  }
  return null;
}

double clamp01(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);

bool isFullCrop(Crop c) =>
    c.x <= 0.001 && c.y <= 0.001 && c.w >= 0.999 && c.h >= 0.999;

/// 翻转 / 旋转之外的纯矩形部分是否为整图
bool isPlainFullCrop(Crop c) =>
    isFullCrop(c) && cropRotOf(c) == 0 && !c.flipH && !c.flipV;

/// 把任意矩形收敛为合法裁剪区域：clamp 到图内、不小于最小边
Crop clampCrop(double x0, double y0, double x1, double y1) {
  final left = math.min(math.max(0.0, x0), 1 - cropMin);
  final top = math.min(math.max(0.0, y0), 1 - cropMin);
  final right = math.min(math.max(left + cropMin, x1), 1.0);
  final bottom = math.min(math.max(top + cropMin, y1), 1.0);
  return Crop(x: left, y: top, w: right - left, h: bottom - top);
}
