// 应用设置。
//
// 字段名、默认值与取值范围与 V1 的 src/stores/settings.ts 完全一致，V1 的
// 存档（albumark.settings.v1）可以直接读入；读入时按 V1 的同一套规则夹回范围，
// 旧版本 / 手改存档里的非法值不会把界面带崩。

import '../i18n/i18n.dart' show AppLocale;
import '../theme/tokens.dart' show AppThemeId;

/* ------------------------------------------------------------------ 枚举 */

/// 预览渲染质量：自适应 / 五档预设 / custom（自定义档位）
enum PreviewQuality {
  adaptive('adaptive', '自适应'),
  ultra('ultra', '极致'),
  high('high', '高质量'),
  balanced('balanced', '均衡'),
  eco('eco', '省电'),
  minimal('minimal', '极省'),
  custom('custom', '自定义');

  const PreviewQuality(this.value, this.label);
  final String value;
  final String label;

  static PreviewQuality parse(String? raw) => PreviewQuality.values.firstWhere(
    (q) => q.value == raw,
    orElse: () => PreviewQuality.high,
  );
}

/// 自定义预览精度的取值范围（精修长边像素）
const int previewCustomMin = 600;
const int previewCustomMax = 2400;

/// 工作项目卡片样式
enum ProjectCardStyle {
  thumbnail('thumbnail', '缩略图卡片'),
  plain('plain', '纯净卡片');

  const ProjectCardStyle(this.value, this.label);
  final String value;
  final String label;

  static ProjectCardStyle parse(String? raw) =>
      ProjectCardStyle.values.firstWhere(
        (s) => s.value == raw,
        orElse: () => ProjectCardStyle.thumbnail,
      );
}

/// 卡片布局可调范围（设置页滑杆与存档校验共用）
const int projectCardColumnsMin = 2;
const int projectCardColumnsMax = 8;
const int projectCardHeightMin = 90;
const int projectCardHeightMax = 220;
const int projectCardRadiusMin = 0;
const int projectCardRadiusMax = 28;
const int projectCardMinWidthMin = 140;
const int projectCardMinWidthMax = 320;
const int projectCardMinWidthDefault = 180;

/// 卡片布局方式
enum ProjectCardFlow {
  fixed('fixed', '固定列数'),
  auto('auto', '自适应');

  const ProjectCardFlow(this.value, this.label);
  final String value;
  final String label;

  static ProjectCardFlow parse(String? raw) => ProjectCardFlow.values
      .firstWhere((f) => f.value == raw, orElse: () => ProjectCardFlow.fixed);
}

/// 工作区背景预设
enum WorkspaceBgPreset {
  theme('theme', '跟随主题', '使用主题自己的页面底色'),
  solid('solid', '纯色', '一种颜色铺满页面'),
  gradient('gradient', '渐变', '两种颜色按角度过渡'),
  canvas('canvas', '动效', 'canvas 绘制的动态背景');

  const WorkspaceBgPreset(this.value, this.label, this.hint);
  final String value;
  final String label;
  final String hint;

  static WorkspaceBgPreset parse(String? raw) => WorkspaceBgPreset.values
      .firstWhere((p) => p.value == raw, orElse: () => WorkspaceBgPreset.theme);
}

/// canvas 动效款式
enum WorkspaceBgEffect {
  ripple('ripple', '波纹', '指针划过泛起涟漪，静置时自己泛起'),
  photos('photos', '照片墙', '工作项目里的照片排成斜行缓慢流动'),
  mark('mark', '标志', '品牌图形在随机位置勾勒浮现再淡出');

  const WorkspaceBgEffect(this.value, this.label, this.hint);
  final String value;
  final String label;
  final String hint;

  static WorkspaceBgEffect parse(String? raw) =>
      WorkspaceBgEffect.values.firstWhere(
        (e) => e.value == raw,
        orElse: () => WorkspaceBgEffect.ripple,
      );
}

/// canvas 动效帧率上限（fps）
const int bgFpsMin = 10;
const int bgFpsMax = 60;
const int bgFpsDefault = 30;

/// 照片列表栏形态：二者只能选其一
enum LibraryBarLayout {
  bottom('bottom', '底部', '横排在预览下方，单行横向滚动'),
  side('side', '侧边', '悬浮卡片贴在工作区一侧，网格纵向滚动');

  const LibraryBarLayout(this.value, this.label, this.hint);
  final String value;
  final String label;
  final String hint;

  static LibraryBarLayout parse(String? raw) => LibraryBarLayout.values
      .firstWhere((l) => l.value == raw, orElse: () => LibraryBarLayout.bottom);
}

const int libraryThumbMin = 44;
const int libraryThumbMax = 140;
const int libraryThumbDefault = 60;
const int libraryColumnsMin = 1;
const int libraryColumnsMax = 6;
const int libraryColumnsDefault = 2;
const int libraryBadgeMin = 12;
const int libraryBadgeMax = 22;
const int libraryBadgeDefault = 15;

/// 背景色板：取自各主题的页面底色与中性色，与主题切换不冲突
const List<String> bgColorPresets = [
  '#000000',
  '#17120e',
  '#0d1b28',
  '#0f1012',
  '#1f2530',
  '#ebe5d7',
  '#efedea',
  '#ffffff',
];

/// 更新渠道
enum UpdateChannel {
  stable('stable', '稳定通道'),
  beta('beta', '测试通道');

  const UpdateChannel(this.value, this.label);
  final String value;
  final String label;

  static UpdateChannel parse(String? raw) => UpdateChannel.values.firstWhere(
    (c) => c.value == raw,
    orElse: () => UpdateChannel.stable,
  );
}

/// 更新下载线路
enum UpdateSource {
  github('github', 'GitHub 直连', '直接连接 github.com'),
  proxy('proxy', 'GitHub 代理', '经 gh-proxy.org 加速');

  const UpdateSource(this.value, this.label, this.hint);
  final String value;
  final String label;
  final String hint;

  static UpdateSource parse(String? raw) => UpdateSource.values.firstWhere(
    (s) => s.value == raw,
    orElse: () => UpdateSource.github,
  );
}

/// 启动动画款式
enum BootStyle {
  defaultStyle('default', '勾勒', '线条勾勒，颜色填入'),
  shutter('shutter', '快门', '黑幕收开，露出界面'),
  develop('develop', '显影', '影像在药水中浮现'),
  flash('flash', '闪光', '快门灯一闪而过'),
  bars('bars', '遮幅', '上下黑边退开'),
  focus('focus', '对焦', '取景框收拢合焦'),
  slide('slide', '推移', '整幅画面上移'),
  double('double', '叠影', '两重影像叠合');

  const BootStyle(this.value, this.label, this.hint);
  final String value;
  final String label;
  final String hint;

  static BootStyle? tryParse(String? raw) {
    for (final s in BootStyle.values) {
      if (s.value == raw) return s;
    }
    return null;
  }
}

/// 启动动画选择：具体款式，或每次启动随机抽一款
enum BootStyleChoice {
  defaultStyle('default', '勾勒', '线条勾勒，颜色填入'),
  shutter('shutter', '快门', '黑幕收开，露出界面'),
  develop('develop', '显影', '影像在药水中浮现'),
  flash('flash', '闪光', '快门灯一闪而过'),
  bars('bars', '遮幅', '上下黑边退开'),
  focus('focus', '对焦', '取景框收拢合焦'),
  slide('slide', '推移', '整幅画面上移'),
  double('double', '叠影', '两重影像叠合'),
  random('random', '随机', '每次启动随机一款');

  const BootStyleChoice(this.value, this.label, this.hint);
  final String value;
  final String label;
  final String hint;

  static BootStyleChoice parse(String? raw) =>
      BootStyleChoice.values.firstWhere(
        (s) => s.value == raw,
        orElse: () => BootStyleChoice.defaultStyle,
      );

  /// 把设置里的选择解析成实际款式：随机时在这里抽一次
  BootStyle pick() {
    if (this != BootStyleChoice.random) {
      return BootStyle.tryParse(value) ?? BootStyle.defaultStyle;
    }
    final pool = BootStyle.values;
    return pool[(DateTime.now().microsecondsSinceEpoch ~/ 1000) % pool.length];
  }
}

const int bootDurationMin = 800;
const int bootDurationMax = 3000;
const int bootDurationDefault = 1500;

/* ------------------------------------------------------------------ 设置 */

class AppSettings {
  const AppSettings({
    required this.locale,
    this.theme = AppThemeId.auto,
    this.fontFamily = '',
    this.uiZoom = 1,
    this.bootEnabled = true,
    this.bootStyle = BootStyleChoice.defaultStyle,
    this.bootDuration = bootDurationDefault,
    this.exifNotice = true,
    this.minZoom = 1,
    this.defaultZoom = 100,
    this.panMargin = 12,
    this.libraryBar = LibraryBarLayout.bottom,
    this.libraryThumbSize = libraryThumbDefault,
    this.libraryColumns = libraryColumnsDefault,
    this.libraryNativeRatio = false,
    this.libraryRatioLabel = false,
    this.libraryBadgeSize = libraryBadgeDefault,
    this.showFileSizes = true,
    this.projectCardStyle = ProjectCardStyle.thumbnail,
    this.projectCardColumns = 4,
    this.projectCardHeight = 118,
    this.projectCardRadius = 10,
    this.projectCardFlow = ProjectCardFlow.fixed,
    this.projectCardMinWidth = projectCardMinWidthDefault,
    this.bgPreset = WorkspaceBgPreset.theme,
    this.bgSolidColor = '#17120e',
    this.bgGradientFrom = '#0b0b0c',
    this.bgGradientTo = '#241a12',
    this.bgGradientAngle = 135,
    this.bgCanvasEffect = WorkspaceBgEffect.ripple,
    this.bgCanvasOpacity = 45,
    this.bgCanvasFps = bgFpsDefault,
    this.previewQuality = PreviewQuality.high,
    this.previewQualityValue = 1200,
    this.wmSnap = true,
    this.updateChannel = UpdateChannel.stable,
    this.updateSource = UpdateSource.github,
    this.dataDir = '',
    this.oobeDone = false,
  });

  /// 界面语言：首次按系统语言选择，可在设置里随时切换
  final AppLocale locale;

  /// 外观主题：auto 跟随系统
  final AppThemeId theme;

  /// 界面显示字体：字体族名；空 = 系统默认栈
  final String fontFamily;

  /// 界面字号缩放：0.9 小 / 1 标准 / 1.1 大 / 1.25 特大
  final double uiZoom;

  final bool bootEnabled;
  final BootStyleChoice bootStyle;

  /// 启动动画总时长（毫秒）
  final int bootDuration;

  /// 导入时提醒缺少 EXIF 元数据
  final bool exifNotice;

  /// 最小缩放：滚轮 / 双指能缩到的最小比例（1 = 适应窗口）
  final double minZoom;

  /// 默认缩放：首次进入项目或首次渲染时的缩放大小，100 = 适应窗口，30–300
  final int defaultZoom;

  /// 平移安全区（像素）：任何缩放下都可平移的额外边距
  final int panMargin;

  /// 照片列表栏形态；窄屏（≤900px）没有侧边空间，一律按底部渲染
  final LibraryBarLayout libraryBar;
  final int libraryThumbSize;
  final int libraryColumns;

  /// 缩略图按照片原始画幅完整显示（格子不变，不裁成方形）
  final bool libraryNativeRatio;

  /// 在缩略图角上标注画幅比（如 3:2）
  final bool libraryRatioLabel;
  final int libraryBadgeSize;

  /// 工作目录 / 工作项目是否显示占用体积（关闭后不扫描磁盘）
  final bool showFileSizes;

  final ProjectCardStyle projectCardStyle;
  final int projectCardColumns;
  final int projectCardHeight;
  final int projectCardRadius;
  final ProjectCardFlow projectCardFlow;
  final int projectCardMinWidth;

  final WorkspaceBgPreset bgPreset;
  final String bgSolidColor;
  final String bgGradientFrom;
  final String bgGradientTo;
  final int bgGradientAngle;
  final WorkspaceBgEffect bgCanvasEffect;
  final int bgCanvasOpacity;
  final int bgCanvasFps;

  final PreviewQuality previewQuality;

  /// 自定义预览精度：精修长边像素（仅 previewQuality = custom 时生效）
  final int previewQualityValue;

  /// 水印拖动吸附与参考线
  final bool wmSnap;

  final UpdateChannel updateChannel;
  final UpdateSource updateSource;

  /// 软件数据目录（桌面端 OOBE 设置；空 = 便携版 exe 根目录）
  final String dataDir;

  /// 首次启动引导已完成
  final bool oobeDone;

  AppSettings copyWith({
    AppLocale? locale,
    AppThemeId? theme,
    String? fontFamily,
    double? uiZoom,
    bool? bootEnabled,
    BootStyleChoice? bootStyle,
    int? bootDuration,
    bool? exifNotice,
    double? minZoom,
    int? defaultZoom,
    int? panMargin,
    LibraryBarLayout? libraryBar,
    int? libraryThumbSize,
    int? libraryColumns,
    bool? libraryNativeRatio,
    bool? libraryRatioLabel,
    int? libraryBadgeSize,
    bool? showFileSizes,
    ProjectCardStyle? projectCardStyle,
    int? projectCardColumns,
    int? projectCardHeight,
    int? projectCardRadius,
    ProjectCardFlow? projectCardFlow,
    int? projectCardMinWidth,
    WorkspaceBgPreset? bgPreset,
    String? bgSolidColor,
    String? bgGradientFrom,
    String? bgGradientTo,
    int? bgGradientAngle,
    WorkspaceBgEffect? bgCanvasEffect,
    int? bgCanvasOpacity,
    int? bgCanvasFps,
    PreviewQuality? previewQuality,
    int? previewQualityValue,
    bool? wmSnap,
    UpdateChannel? updateChannel,
    UpdateSource? updateSource,
    String? dataDir,
    bool? oobeDone,
  }) => AppSettings(
    locale: locale ?? this.locale,
    theme: theme ?? this.theme,
    fontFamily: fontFamily ?? this.fontFamily,
    uiZoom: uiZoom ?? this.uiZoom,
    bootEnabled: bootEnabled ?? this.bootEnabled,
    bootStyle: bootStyle ?? this.bootStyle,
    bootDuration: bootDuration ?? this.bootDuration,
    exifNotice: exifNotice ?? this.exifNotice,
    minZoom: minZoom ?? this.minZoom,
    defaultZoom: defaultZoom ?? this.defaultZoom,
    panMargin: panMargin ?? this.panMargin,
    libraryBar: libraryBar ?? this.libraryBar,
    libraryThumbSize: libraryThumbSize ?? this.libraryThumbSize,
    libraryColumns: libraryColumns ?? this.libraryColumns,
    libraryNativeRatio: libraryNativeRatio ?? this.libraryNativeRatio,
    libraryRatioLabel: libraryRatioLabel ?? this.libraryRatioLabel,
    libraryBadgeSize: libraryBadgeSize ?? this.libraryBadgeSize,
    showFileSizes: showFileSizes ?? this.showFileSizes,
    projectCardStyle: projectCardStyle ?? this.projectCardStyle,
    projectCardColumns: projectCardColumns ?? this.projectCardColumns,
    projectCardHeight: projectCardHeight ?? this.projectCardHeight,
    projectCardRadius: projectCardRadius ?? this.projectCardRadius,
    projectCardFlow: projectCardFlow ?? this.projectCardFlow,
    projectCardMinWidth: projectCardMinWidth ?? this.projectCardMinWidth,
    bgPreset: bgPreset ?? this.bgPreset,
    bgSolidColor: bgSolidColor ?? this.bgSolidColor,
    bgGradientFrom: bgGradientFrom ?? this.bgGradientFrom,
    bgGradientTo: bgGradientTo ?? this.bgGradientTo,
    bgGradientAngle: bgGradientAngle ?? this.bgGradientAngle,
    bgCanvasEffect: bgCanvasEffect ?? this.bgCanvasEffect,
    bgCanvasOpacity: bgCanvasOpacity ?? this.bgCanvasOpacity,
    bgCanvasFps: bgCanvasFps ?? this.bgCanvasFps,
    previewQuality: previewQuality ?? this.previewQuality,
    previewQualityValue: previewQualityValue ?? this.previewQualityValue,
    wmSnap: wmSnap ?? this.wmSnap,
    updateChannel: updateChannel ?? this.updateChannel,
    updateSource: updateSource ?? this.updateSource,
    dataDir: dataDir ?? this.dataDir,
    oobeDone: oobeDone ?? this.oobeDone,
  );

  Map<String, Object?> toJson() => {
    'locale': locale.tag,
    'theme': theme.id,
    'fontFamily': fontFamily,
    'uiZoom': uiZoom,
    'bootEnabled': bootEnabled,
    'bootStyle': bootStyle.value,
    'bootDuration': bootDuration,
    'exifNotice': exifNotice,
    'minZoom': minZoom,
    'defaultZoom': defaultZoom,
    'panMargin': panMargin,
    'libraryBar': libraryBar.value,
    'libraryThumbSize': libraryThumbSize,
    'libraryColumns': libraryColumns,
    'libraryNativeRatio': libraryNativeRatio,
    'libraryRatioLabel': libraryRatioLabel,
    'libraryBadgeSize': libraryBadgeSize,
    'showFileSizes': showFileSizes,
    'projectCardStyle': projectCardStyle.value,
    'projectCardColumns': projectCardColumns,
    'projectCardHeight': projectCardHeight,
    'projectCardRadius': projectCardRadius,
    'projectCardFlow': projectCardFlow.value,
    'projectCardMinWidth': projectCardMinWidth,
    'bgPreset': bgPreset.value,
    'bgSolidColor': bgSolidColor,
    'bgGradientFrom': bgGradientFrom,
    'bgGradientTo': bgGradientTo,
    'bgGradientAngle': bgGradientAngle,
    'bgCanvasEffect': bgCanvasEffect.value,
    'bgCanvasOpacity': bgCanvasOpacity,
    'bgCanvasFps': bgCanvasFps,
    'previewQuality': previewQuality.value,
    'previewQualityValue': previewQualityValue,
    'wmSnap': wmSnap,
    'updateChannel': updateChannel.value,
    'updateSource': updateSource.value,
    'dataDir': dataDir,
    'oobeDone': oobeDone,
  };

  /// 读入存档并夹回范围。规则与 V1 的 load() 逐条对应。
  factory AppSettings.fromJson(
    Map<String, Object?> json, {
    required AppLocale fallbackLocale,
    required bool defaultOobeDone,
  }) {
    int intIn(Object? v, int min, int max, int fallback) {
      final n = v is num ? v.toDouble() : double.nan;
      if (!n.isFinite) return fallback;
      return n.round().clamp(min, max);
    }

    double doubleIn(Object? v, double fallback) =>
        v is num ? v.toDouble() : fallback;

    String hex(Object? v, String fallback) {
      if (v is String && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(v)) {
        return v.toLowerCase();
      }
      return fallback;
    }

    final defaultZoomRaw = doubleIn(json['defaultZoom'], double.nan);
    final defaultZoom = defaultZoomRaw.isFinite
        ? (defaultZoomRaw / 5).round() * 5
        : 100;
    final minZoomRaw = doubleIn(json['minZoom'], double.nan);
    final minZoom = minZoomRaw.isFinite ? (minZoomRaw * 20).round() / 20 : 1.0;
    final bootDur = doubleIn(json['bootDuration'], double.nan);
    final pq = doubleIn(json['previewQualityValue'], double.nan);

    return AppSettings(
      locale: AppLocale.byTag(json['locale'] as String?) ?? fallbackLocale,
      theme: AppThemeId.parse(json['theme'] as String?),
      fontFamily: json['fontFamily'] as String? ?? '',
      uiZoom: doubleIn(json['uiZoom'], 1),
      bootEnabled: json['bootEnabled'] != false,
      bootStyle: BootStyleChoice.parse(json['bootStyle'] as String?),
      bootDuration: bootDur.isFinite
          ? (bootDur / 100).round() * 100
          : bootDurationDefault,
      exifNotice: json['exifNotice'] != false,
      minZoom: minZoom.clamp(0.3, 1),
      defaultZoom: defaultZoom.clamp(30, 300),
      panMargin: intIn(json['panMargin'], 0, 200, 12),
      libraryBar: LibraryBarLayout.parse(json['libraryBar'] as String?),
      libraryThumbSize: intIn(
        json['libraryThumbSize'],
        libraryThumbMin,
        libraryThumbMax,
        libraryThumbDefault,
      ),
      libraryColumns: intIn(
        json['libraryColumns'],
        libraryColumnsMin,
        libraryColumnsMax,
        libraryColumnsDefault,
      ),
      libraryNativeRatio: json['libraryNativeRatio'] == true,
      libraryRatioLabel: json['libraryRatioLabel'] == true,
      libraryBadgeSize: intIn(
        json['libraryBadgeSize'],
        libraryBadgeMin,
        libraryBadgeMax,
        libraryBadgeDefault,
      ),
      showFileSizes: json['showFileSizes'] != false,
      projectCardStyle: ProjectCardStyle.parse(
        json['projectCardStyle'] as String?,
      ),
      projectCardColumns: intIn(
        json['projectCardColumns'],
        projectCardColumnsMin,
        projectCardColumnsMax,
        4,
      ),
      projectCardHeight: intIn(
        json['projectCardHeight'],
        projectCardHeightMin,
        projectCardHeightMax,
        118,
      ),
      projectCardRadius: intIn(
        json['projectCardRadius'],
        projectCardRadiusMin,
        projectCardRadiusMax,
        10,
      ),
      projectCardFlow: ProjectCardFlow.parse(
        json['projectCardFlow'] as String?,
      ),
      projectCardMinWidth: intIn(
        json['projectCardMinWidth'],
        projectCardMinWidthMin,
        projectCardMinWidthMax,
        projectCardMinWidthDefault,
      ),
      bgPreset: WorkspaceBgPreset.parse(json['bgPreset'] as String?),
      bgSolidColor: hex(json['bgSolidColor'], '#17120e'),
      bgGradientFrom: hex(json['bgGradientFrom'], '#0b0b0c'),
      bgGradientTo: hex(json['bgGradientTo'], '#241a12'),
      bgGradientAngle: intIn(json['bgGradientAngle'], 0, 359, 135),
      bgCanvasEffect: WorkspaceBgEffect.parse(
        json['bgCanvasEffect'] as String?,
      ),
      bgCanvasOpacity: intIn(json['bgCanvasOpacity'], 0, 100, 45),
      bgCanvasFps: intIn(json['bgCanvasFps'], bgFpsMin, bgFpsMax, bgFpsDefault),
      previewQuality: PreviewQuality.parse(json['previewQuality'] as String?),
      previewQualityValue: pq.isFinite ? (pq / 50).round() * 50 : 1200,
      wmSnap: json['wmSnap'] != false,
      updateChannel: UpdateChannel.parse(json['updateChannel'] as String?),
      updateSource: UpdateSource.parse(json['updateSource'] as String?),
      dataDir: json['dataDir'] as String? ?? '',
      oobeDone: json['oobeDone'] as bool? ?? defaultOobeDone,
    )._clamped();
  }

  /// copyWith 之后的兜底夹取：滑杆之外的写入路径（存档、迁移）也可能越界
  AppSettings _clamped() {
    final zoom = uiZoom.isFinite ? uiZoom : 1.0;
    final pq = previewQualityValue.clamp(previewCustomMin, previewCustomMax);
    final dz = defaultZoom.clamp(30, 300);
    final mz = minZoom.isFinite ? minZoom.clamp(0.3, 1.0) : 1.0;
    final bd = bootDuration.clamp(bootDurationMin, bootDurationMax);
    if (zoom == uiZoom &&
        pq == previewQualityValue &&
        dz == defaultZoom &&
        mz == minZoom &&
        bd == bootDuration) {
      return this;
    }
    return copyWith(
      uiZoom: zoom,
      previewQualityValue: pq,
      defaultZoom: dz,
      minZoom: mz,
      bootDuration: bd,
    );
  }

  /// 存档键（与 V1 一致）
  static const String persistKey = 'albumark.settings.v1';
}
