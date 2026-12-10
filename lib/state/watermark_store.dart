// 水印：图层、素材、逐图独立水印与工作室草稿，对应 V1 的 src/stores/watermark.ts。
//
// 与 V1 的三处结构差别：
//
// 1. 图层是不可变对象（core/models/watermark.dart），所以「改属性」是函数式
//    patch（返回新图层），不是 V1 的 Object.assign 原地改。
// 2. V1 把水印按项目 id 分片存在 localStorage，V2 存在数据根下的
//    `watermark/<作用域>.json`。V1 的 localStorage 数据 V2 读不到，所以没有
//    旧键迁移：项目第一次在 V2 打开时从「无水印」开始。
// 3. 渲染按文件路径取素材（Rust 侧只认路径），素材入库时复制一份到应用数据
//    目录；从模板 / 存档读回的素材按 dataUrl 还原到同一目录。

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/bridge.dart' as bridge;
import '../core/fs.dart' as fs;
import '../core/i18n/i18n.dart';
import '../core/id.dart';
import '../core/models/watermark.dart';
import '../core/storage/json_store.dart';
import 'providers.dart';
import 'toast_store.dart';
import 'workspace_store.dart';

/* ------------------------------------------------------------------ 常量 */

/// 水印分片所在的数据根子目录
const String watermarkDirName = 'watermark';

/// 素材渲染文件所在的应用数据子目录
const String watermarkAssetDirName = 'watermark-assets';

/// SVG 栅格化的目标长边（与 V1 的 core/svg.ts 一致）
const int svgRasterLong = 1024;

/// 防抖落盘间隔（与 V1 一致）
const Duration watermarkPersistDelay = Duration(milliseconds: 500);

/// 作用域前缀：与历史上的裸目录路径区分开
const String projectScopePrefix = 'p:';

/// 新文本图层的字体族：V1 的 CSS 栈，Rust 侧按同样的族名列表逐字回退
const String defaultFontFamily =
    '-apple-system, BlinkMacSystemFont, "PingFang SC", "Microsoft YaHei", sans-serif';

/// 素材导入失败：message 已是可直接展示的本地化文案
class WatermarkAssetException implements Exception {
  const WatermarkAssetException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 置顶 / 置底
enum LayerEdge { top, bottom }

/// 把模板图层应用到当前编辑目标的方式
enum ApplyMode { replace, append }

/* ------------------------------------------------------------------ 图层工厂 */

/// 九宫格锚点的默认边距（设计像素）：贴边的一侧往图内收 40
({double offsetX, double offsetY}) defaultOffset(AnchorPreset anchor) =>
    (offsetX: (1 - anchor.col) * 40, offsetY: (1 - anchor.row) * 40);

/// 新文本图层：缺省右下角贴边，文字框锚点跟随定位锚点（贴边文字向图内展开，
/// 框中心对准角落会越界）
TextLayer makeTextLayer({
  String? name,
  AnchorPreset anchor = AnchorPreset.bottomRight,
  double? offsetX,
  double? offsetY,
  AnchorPreset? boxAnchor,
  double scale = 3.6,
  double rotation = 0,
  double opacity = 100,
  BlendMode blend = BlendMode.normal,
  TileOptions tile = const TileOptions(gapX: 120, gapY: 90),
  String content = 'Albumark',
  String fontFamily = defaultFontFamily,
  double fontWeight = 600,
  bool italic = false,
  String color = '#FFFFFF',
  double letterSpacing = 4,
  double lineHeight = 1.45,
  TextAlign align = TextAlign.center,
  TextShadow shadow = const TextShadow(
    enabled: true,
    blur: 18,
    opacity: 55,
    x: 0,
    y: 8,
  ),
  TextStroke stroke = const TextStroke(
    enabled: false,
    width: 6,
    color: '#000000',
  ),
  TextBackground background = const TextBackground(
    enabled: false,
    color: '#000000',
    opacity: 45,
    padding: 6,
    radius: 14,
  ),
}) {
  final off = defaultOffset(anchor);
  return TextLayer(
    id: uid(),
    name: name ?? '文本水印',
    anchor: anchor,
    offsetX: offsetX ?? off.offsetX,
    offsetY: offsetY ?? off.offsetY,
    boxAnchor: boxAnchor ?? anchor,
    scale: scale,
    rotation: rotation,
    opacity: opacity,
    blend: blend,
    tile: tile,
    content: content,
    fontFamily: fontFamily,
    fontWeight: fontWeight,
    italic: italic,
    color: color,
    letterSpacing: letterSpacing,
    lineHeight: lineHeight,
    align: align,
    shadow: shadow,
    stroke: stroke,
    background: background,
  );
}

/// 新边框图层：四边等宽的白色边框，`linked` 缺省 = 四边同步
BorderLayer makeBorderLayer({
  String? name,
  bool? linked,
  double top = 24,
  double right = 24,
  double bottom = 24,
  double left = 24,
  String colorTop = '#FFFFFF',
  String colorRight = '#FFFFFF',
  String colorBottom = '#FFFFFF',
  String colorLeft = '#FFFFFF',
}) => BorderLayer(
  id: uid(),
  name: name ?? '边框',
  linked: linked,
  top: top,
  right: right,
  bottom: bottom,
  left: left,
  colorTop: colorTop,
  colorRight: colorRight,
  colorBottom: colorBottom,
  colorLeft: colorLeft,
);

/// 新背景图层：照片自身模糊填充，四周外扩
BackgroundLayer makeBackgroundLayer({
  String? name,
  BgSource source = BgSource.self,
  BgFit fit = BgFit.background,
  String? ratio,
  double expand = 30,
  double expandX = 12,
  double expandY = 12,
  double blur = 35,
  double photoScale = 100,
  double offsetX = 0,
  double offsetY = 0,
  double radius = 0,
  double shadow = 25,
}) => BackgroundLayer(
  id: uid(),
  name: name ?? '背景水印',
  source: source,
  fit: fit,
  ratio: ratio,
  expand: expand,
  expandX: expandX,
  expandY: expandY,
  blur: blur,
  photoScale: photoScale,
  offsetX: offsetX,
  offsetY: offsetY,
  radius: radius,
  shadow: shadow,
);

/* ------------------------------------------------------------------ 跨类型改写 */

/// 改所有图层类型都有的属性（显示 / 隐藏、重命名）
WatermarkLayer withCommon(
  WatermarkLayer layer, {
  bool? visible,
  String? name,
}) => switch (layer) {
  TextLayer l => l.copyWith(visible: visible, name: name),
  ImageLayer l => l.copyWith(visible: visible, name: name),
  BorderLayer l => l.copyWith(visible: visible, name: name),
  BackgroundLayer l => l.copyWith(visible: visible, name: name),
};

/// 改位置类图层（文本 / 图片）的几何属性：拖动、缩放、旋转、锚点、混合
PositionalLayer withGeometry(
  PositionalLayer layer, {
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
  bool clearAnchorMode = false,
  bool clearAnchorParent = false,
  bool clearAnchorCustom = false,
}) => switch (layer) {
  TextLayer l => l.copyWith(
    anchor: anchor,
    anchorMode: anchorMode,
    anchorParentId: anchorParentId,
    anchorParent: anchorParent,
    anchorX: anchorX,
    anchorY: anchorY,
    offsetX: offsetX,
    offsetY: offsetY,
    scale: scale,
    rotation: rotation,
    opacity: opacity,
    blend: blend,
    tile: tile,
    clearAnchorMode: clearAnchorMode,
    clearAnchorParent: clearAnchorParent,
    clearAnchorCustom: clearAnchorCustom,
  ),
  ImageLayer l => l.copyWith(
    anchor: anchor,
    anchorMode: anchorMode,
    anchorParentId: anchorParentId,
    anchorParent: anchorParent,
    anchorX: anchorX,
    anchorY: anchorY,
    offsetX: offsetX,
    offsetY: offsetY,
    scale: scale,
    rotation: rotation,
    opacity: opacity,
    blend: blend,
    tile: tile,
    clearAnchorMode: clearAnchorMode,
    clearAnchorParent: clearAnchorParent,
    clearAnchorCustom: clearAnchorCustom,
  ),
};

/* ------------------------------------------------------------------ 状态 */

class WatermarkState {
  const WatermarkState({
    this.layers = const [],
    this.selectedIds = const [],
    this.assets = const {},
    this.perImage = const {},
    this.editId,
    this.studioActive = false,
    this.studioLayers = const [],
    this.scopeKey = '',
    this.scopeEpoch = 0,
    this.bgOverrides = const {},
    this.pickingAnchor = false,
  });

  /// 项目级水印图层（落盘的那一份）
  final List<WatermarkLayer> layers;

  /// 选中集合（有序：末位为「主」选中项）。单选是它的特例
  final List<String> selectedIds;

  /// 素材表：id → 素材。会话级，跨项目共用
  final Map<String, SerializedAsset> assets;

  /// 照片 id → 独立水印图层（会话级），存在即为开启；图层引用全局素材
  final Map<String, List<WatermarkLayer>> perImage;

  /// 当前编辑目标照片：选中带独立水印的照片时面板编辑其副本；null = 项目级水印
  final String? editId;

  /// 水印工作室沙箱：工作室内的编辑只落在草稿上，退回编辑界面即丢弃
  final bool studioActive;
  final List<WatermarkLayer> studioLayers;

  /// 当前作用域（`p:<项目 id>`）。空串 = 没有打开任何项目，不读也不写水印
  final String scopeKey;

  /// 作用域装载计数：换作用域、以及该作用域的分片读完（无论有没有内容）各加一。
  /// 撤销历史据此重立基线——分片是异步读的，基线必须立在「换装完成」之后，
  /// 否则「载入新项目的水印」会被记成一步可撤销的编辑。
  final int scopeEpoch;

  /// 照片 id → 「仅当前照片使用」的自定义背景素材 id
  final Map<String, String> bgOverrides;

  /// 自定义锚点拾取中：下一次在预览画布上点击即为选中图层落锚点
  final bool pickingAnchor;

  String? get selectedId => selectedIds.isEmpty ? null : selectedIds.last;

  /// 当前正在编辑的图层列表：工作室草稿 / 某张照片的独立副本 / 项目级水印
  List<WatermarkLayer> get editTarget {
    if (studioActive) return studioLayers;
    final id = editId;
    return (id != null ? perImage[id] : null) ?? layers;
  }

  /// 查询用选中集合：已从编辑目标里消失的 id 会被剔除（删图层 / 换上下文后不残留）
  Set<String> get selection {
    final alive = {for (final l in editTarget) l.id};
    return {
      for (final id in selectedIds)
        if (alive.contains(id)) id,
    };
  }

  WatermarkLayer? get selected {
    final id = selectedId;
    if (id == null) return null;
    for (final l in editTarget) {
      if (l.id == id) return l;
    }
    return null;
  }

  /// 预览 / 导出用的图层：单张独立优先，否则项目级水印
  List<WatermarkLayer> effectiveLayers(String? id) =>
      (id != null ? perImage[id] : null) ?? layers;

  bool isIndividual(String? id) => id != null && perImage.containsKey(id);

  /// 某张照片的背景覆盖（渲染 / 导出取自定义背景的唯一入口）
  ({String assetId, double? aspect})? bgOverrideFor(String? imageId) {
    if (imageId == null) return null;
    final assetId = bgOverrides[imageId];
    if (assetId == null) return null;
    return (assetId: assetId, aspect: assets[assetId]?.aspect);
  }

  WatermarkState copyWith({
    List<WatermarkLayer>? layers,
    List<String>? selectedIds,
    Map<String, SerializedAsset>? assets,
    Map<String, List<WatermarkLayer>>? perImage,
    String? editId,
    bool clearEditId = false,
    bool? studioActive,
    List<WatermarkLayer>? studioLayers,
    String? scopeKey,
    int? scopeEpoch,
    Map<String, String>? bgOverrides,
    bool? pickingAnchor,
  }) => WatermarkState(
    layers: layers ?? this.layers,
    selectedIds: selectedIds ?? this.selectedIds,
    assets: assets ?? this.assets,
    perImage: perImage ?? this.perImage,
    editId: clearEditId ? null : (editId ?? this.editId),
    studioActive: studioActive ?? this.studioActive,
    studioLayers: studioLayers ?? this.studioLayers,
    scopeKey: scopeKey ?? this.scopeKey,
    scopeEpoch: scopeEpoch ?? this.scopeEpoch,
    bgOverrides: bgOverrides ?? this.bgOverrides,
    pickingAnchor: pickingAnchor ?? this.pickingAnchor,
  );
}

/* ------------------------------------------------------------------ store */

final watermarkProvider = NotifierProvider<WatermarkStore, WatermarkState>(
  WatermarkStore.new,
);

/// 素材入库的中间产物：渲染用的原图字节 + 可入库（已按预算降采样）的字节
typedef _AssetPrep = ({
  Uint8List renderBytes,
  String ext,
  Uint8List storedBytes,
  String mime,
  double aspect,
});

class WatermarkStore extends Notifier<WatermarkState> {
  /// 逐图独立水印是会话级数据，按作用域暂存：切走项目再切回来仍然保留
  final Map<String, Map<String, List<WatermarkLayer>>> _perImageByScope = {};

  /// 素材 id → 渲染用的真实文件（会话级缓存）
  final Map<String, String> _assetFiles = {};

  DebouncedSaver? _saver;

  /// 分片读取序号：切项目后晚到的旧分片不再写进状态
  int _scopeSeq = 0;

  /// 落盘失败只提示一次：防抖保存会反复触发，重复弹窗比不提示更烦
  bool _persistWarned = false;

  @override
  WatermarkState build() {
    _saver = DebouncedSaver(_persist, watermarkPersistDelay);
    ref.onDispose(() => _saver?.cancel());
    // 作用域绑定长在 store 内部：由当前工作项目直接推导，项目变即换配置。
    // 依赖外部手动同步的话，装配顺序一变就会让作用域与实际项目脱节、
    // 水印凭空消失或串项目。
    ref.listen(
      workspaceProvider,
      (_, next) => _setScope(_scopeOf(next.current?.id)),
    );
    final scope = _scopeOf(ref.read(workspaceProvider).current?.id);
    if (scope.isNotEmpty) {
      final seq = ++_scopeSeq;
      // build 返回之后才能写 state
      Future.microtask(() => _loadShard(scope, seq));
    }
    return WatermarkState(scopeKey: scope);
  }

  /* ---------- 写入骨架 ---------- */

  /// 统一写状态：项目级图层变了就排一次落盘（等价于 V1 对 layers 的深度 watch）
  void _commit(WatermarkState next) {
    final changed = !identical(next.layers, state.layers);
    state = next;
    if (changed) schedulePersist();
  }

  /// 把一份新图层列表写回它所属的位置：工作室草稿 / 逐图副本 / 项目级
  WatermarkState _withTarget(List<WatermarkLayer> list) {
    if (state.studioActive) return state.copyWith(studioLayers: list);
    final id = state.editId;
    if (id != null) {
      return state.copyWith(perImage: {...state.perImage, id: list});
    }
    return state.copyWith(layers: list);
  }

  /// 边框同步保护：链接状态下四边宽度出现不一致（模板数据、批量修改等）→ 自动断开
  WatermarkLayer _guarded(WatermarkLayer layer) {
    if (layer is BorderLayer && layer.isLinked && !layer.isUniform) {
      return layer.copyWith(linked: false);
    }
    return layer;
  }

  /// 在编辑目标里改一个图层，返回新状态；找不到该图层返回 null
  WatermarkState? _patched(
    String id,
    WatermarkLayer Function(WatermarkLayer) patch,
  ) {
    final target = state.editTarget;
    final i = target.indexWhere((l) => l.id == id);
    if (i < 0) return null;
    final list = [...target]..[i] = _guarded(patch(target[i]));
    return _withTarget(list);
  }

  /* ---------- 工作室 / 编辑上下文 ---------- */

  /// 进入工作室：快照一份当前项目的水印作为草稿，工作室的全部编辑都只作用于草稿
  void enterStudio() {
    state = state.copyWith(
      studioLayers: plainLayers(),
      studioActive: true,
      clearEditId: true,
      selectedIds: const [],
    );
  }

  /// 离开工作室：丢弃草稿，编辑上下文回到项目级水印
  void exitStudio() {
    state = state.copyWith(
      studioActive: false,
      studioLayers: const [],
      clearEditId: true,
      selectedIds: const [],
    );
  }

  /// 编辑上下文跟随当前照片：有独立水印则编辑它，否则回项目级。
  /// 切换查看的照片不自动选中任何图层——选中是用户的主动动作。
  void setEditContext(String? id) {
    final individual = id != null && state.perImage.containsKey(id);
    state = state.copyWith(
      editId: individual ? id : null,
      clearEditId: !individual,
      selectedIds: const [],
    );
  }

  /// 开启时把当前生效的图层作为这张照片的独立水印，关闭即恢复项目级水印
  void setIndividual(String? id, bool on) {
    if (id == null) return;
    var next = state;
    if (on) {
      next = next.copyWith(
        perImage: {...next.perImage, id: plainLayers()},
        editId: id,
      );
    } else {
      final perImage = {...next.perImage}..remove(id);
      next = next.copyWith(perImage: perImage, clearEditId: next.editId == id);
    }
    final first = next.editTarget.isEmpty ? null : next.editTarget.first;
    state = next.copyWith(selectedIds: first == null ? const [] : [first.id]);
  }

  /* ---------- 选中 ---------- */

  /// 只选它（等同旧语义的单选）
  void selectOnly(String? id) {
    state = state.copyWith(selectedIds: id == null ? const [] : [id]);
  }

  /// Cmd/Ctrl 点选：已在集合里则移出，否则追加为主选中项
  void toggleSelect(String id) {
    final ids = state.selectedIds.where((x) => x != id).toList();
    if (ids.length == state.selectedIds.length) ids.add(id);
    state = state.copyWith(selectedIds: ids);
  }

  /// 框选结果整体替换（空列表即清空）
  void selectMany(List<String> ids) {
    final seen = <String>{};
    state = state.copyWith(
      selectedIds: [
        for (final id in ids)
          if (seen.add(id)) id,
      ],
    );
  }

  void clearSelection() => state = state.copyWith(selectedIds: const []);

  /* ---------- 编辑 ---------- */

  /// 改一个图层的属性
  void update(String id, WatermarkLayer Function(WatermarkLayer) patch) {
    final next = _patched(id, patch);
    if (next != null) _commit(next);
  }

  /// 批量改属性：作用于整个选中集合（右键指令的显示 / 隐藏、重置旋转等）
  void updateMany(
    List<String> ids,
    WatermarkLayer Function(WatermarkLayer) patch,
  ) {
    final set = ids.toSet();
    final list = [
      for (final l in state.editTarget)
        set.contains(l.id) ? _guarded(patch(l)) : l,
    ];
    _commit(_withTarget(list));
  }

  /// 批量删除；选中的一并移出集合
  void removeMany(List<String> ids) {
    final set = ids.toSet();
    final list = [
      for (final l in state.editTarget)
        if (!set.contains(l.id)) l,
    ];
    _commit(
      _withTarget(list).copyWith(
        selectedIds: [
          for (final id in state.selectedIds)
            if (!set.contains(id)) id,
        ],
      ),
    );
  }

  void remove(String id) => removeMany([id]);

  /// 批量原地复制：副本紧跟各自原图层，完成后选中全部副本
  void duplicateMany(List<String> ids) {
    final set = ids.toSet();
    final out = <WatermarkLayer>[];
    final copies = <String>[];
    for (final l in state.editTarget) {
      out.add(l);
      if (!set.contains(l.id)) continue;
      final copy = _duplicateOf(l);
      out.add(copy);
      copies.add(copy.id);
    }
    if (copies.isEmpty) return;
    _commit(_withTarget(out).copyWith(selectedIds: copies));
  }

  /// 原地复制：位置、尺寸、旋转、锚点与父级绑定全部保留，紧跟原图层之后
  void duplicate(String id) {
    final target = state.editTarget;
    final i = target.indexWhere((l) => l.id == id);
    if (i < 0) return;
    final copy = _duplicateOf(target[i]);
    final list = [...target]..insert(i + 1, copy);
    _commit(_withTarget(list).copyWith(selectedIds: [copy.id]));
  }

  WatermarkLayer _duplicateOf(WatermarkLayer layer) {
    final id = uid();
    // 文本按内容命名展示，重名会让列表两条一模一样；其余类型补「副本」区分
    final suffix = ' ${t('副本')}';
    return switch (layer) {
      TextLayer l => l.copyWith(id: id),
      ImageLayer l => l.copyWith(id: id, name: '${l.name}$suffix'),
      BorderLayer l => l.copyWith(id: id, name: '${l.name}$suffix'),
      BackgroundLayer l => l.copyWith(id: id, name: '${l.name}$suffix'),
    };
  }

  /// 置顶 / 置底：保持所选图层之间的相对顺序
  void moveManyToEdge(List<String> ids, LayerEdge edge) {
    final set = ids.toSet();
    final target = state.editTarget;
    final picked = [
      for (final l in target)
        if (set.contains(l.id)) l,
    ];
    if (picked.isEmpty) return;
    final rest = [
      for (final l in target)
        if (!set.contains(l.id)) l,
    ];
    _commit(
      _withTarget(
        edge == LayerEdge.top ? [...rest, ...picked] : [...picked, ...rest],
      ),
    );
  }

  /// 上下挪一格
  void move(int index, int dir) {
    final target = state.editTarget;
    final j = index + dir;
    if (index < 0 || index >= target.length || j < 0 || j >= target.length) {
      return;
    }
    final list = [...target];
    list.insert(j, list.removeAt(index));
    _commit(_withTarget(list));
  }

  /// 一步移动到目标位置（拖拽排序提交用）；越界或原地返回
  void moveTo(int from, int to) {
    final target = state.editTarget;
    if (from < 0 || from >= target.length || to < 0 || to >= target.length) {
      return;
    }
    if (from == to) return;
    final list = [...target];
    list.insert(to, list.removeAt(from));
    _commit(_withTarget(list));
  }

  /* ---------- 新增图层 ---------- */

  void addText() {
    final layer = makeTextLayer();
    _commit(
      _withTarget([
        ...state.editTarget,
        layer,
      ]).copyWith(selectedIds: [layer.id]),
    );
  }

  void addBorderLayer() {
    final layer = makeBorderLayer();
    // 边框按「图层列表靠前者更贴近照片」叠加：新边框放在已有边框之后、其余图层之前
    final target = state.editTarget;
    var at = 0;
    for (var i = 0; i < target.length; i++) {
      if (target[i] is BorderLayer) at = i + 1;
    }
    final list = [...target]..insert(at, layer);
    _commit(_withTarget(list).copyWith(selectedIds: [layer.id]));
  }

  void addBackgroundLayer() {
    final layer = makeBackgroundLayer();
    // 背景层渲染时统一垫底，列表放末尾（最底层）最直观
    _commit(
      _withTarget([
        ...state.editTarget,
        layer,
      ]).copyWith(selectedIds: [layer.id]),
    );
  }

  void addImageLayer(String assetId, double aspect, String name) {
    final layer = ImageLayer(
      id: uid(),
      name: name,
      anchor: AnchorPreset.middleCenter,
      scale: 20,
      tile: const TileOptions(gapX: 120, gapY: 90),
      assetId: assetId,
      aspect: aspect,
    );
    _commit(
      _withTarget([
        ...state.editTarget,
        layer,
      ]).copyWith(selectedIds: [layer.id]),
    );
  }

  /* ---------- 锚点 ---------- */

  /// 切换锚点参照；切到「水印」时默认绑定列表里第一个其他文本 / 图片图层
  void setAnchorMode(AnchorMode mode) {
    final l = state.selected;
    if (l is! PositionalLayer) return;
    final target = state.editTarget;
    update(l.id, (cur) {
      if (cur is! PositionalLayer) return cur;
      var parentId = cur.anchorParentId;
      var parent = cur.anchorParent;
      if (mode == AnchorMode.layer && parentId == null) {
        for (final other in target) {
          if (other.id == cur.id || other is! PositionalLayer) continue;
          parentId = other.id;
          parent = cur.anchor;
          break;
        }
      }
      var x = cur.anchorX;
      var y = cur.anchorY;
      if (mode == AnchorMode.custom) {
        x ??= 50;
        y ??= 50;
      }
      return withGeometry(
        cur,
        anchorMode: mode,
        anchorParentId: parentId,
        anchorParent: parent,
        anchorX: x,
        anchorY: y,
      );
    });
  }

  /// 预览画布点选自定义锚点：写入百分比坐标并退出拾取
  void placeCustomAnchor(double xPct, double yPct) {
    final l = state.selected;
    if (l is! PositionalLayer) return;
    final next = _patched(
      l.id,
      (cur) => cur is PositionalLayer
          ? withGeometry(
              cur,
              anchorMode: AnchorMode.custom,
              anchorX: xPct.clamp(0, 100),
              anchorY: yPct.clamp(0, 100),
            )
          : cur,
    );
    if (next != null) _commit(next.copyWith(pickingAnchor: false));
  }

  void setPickingAnchor(bool on) {
    state = state.copyWith(pickingAnchor: on);
  }

  /// 点击九宫格：设为定位锚点，偏移重置为该角落的默认边距；
  /// 文字框锚点跟随（向图内展开）
  void positionPreset(AnchorPreset anchor) {
    final id = state.selectedId;
    if (id == null) return;
    final off = defaultOffset(anchor);
    update(id, (l) {
      if (l is! PositionalLayer) return l;
      final next = withGeometry(
        l,
        anchor: anchor,
        offsetX: off.offsetX,
        offsetY: off.offsetY,
      );
      return next is TextLayer ? next.copyWith(boxAnchor: anchor) : next;
    });
  }

  /* ---------- 素材 ---------- */

  /// 图片水印：入库素材并新建图层
  Future<void> addImageFile(String path) async {
    final prep = await _prepImageFile(path);
    final name = fs.baseName(path);
    final id = await _registerAsset(prep, name);
    addImageLayer(id, prep.aspect, name);
  }

  /// 替换某个图片水印图层的素材（图层位置与其余属性不动）
  Future<void> replaceImageFile(String layerId, String path) async {
    WatermarkLayer? layer;
    for (final l in state.editTarget) {
      if (l.id == layerId) {
        layer = l;
        break;
      }
    }
    if (layer is! ImageLayer) return;
    final prep = await _prepImageFile(path);
    final name = fs.baseName(path);
    final id = await _registerAsset(prep, name);
    update(
      layerId,
      (l) => l is ImageLayer
          ? l.copyWith(assetId: id, aspect: prep.aspect, name: name)
          : l,
    );
  }

  /// 为背景水印挑选素材：只入库素材，不建图层
  Future<String> addBackgroundAsset(String path) async {
    final prep = await _prepImageFile(path);
    final id = await _registerAsset(prep, fs.baseName(path));
    schedulePersist();
    return id;
  }

  /// 解析一个素材文件：SVG 先栅格化成位图，其余按头部量尺寸
  Future<_AssetPrep> _prepImageFile(String path) async {
    final Uint8List bytes;
    try {
      bytes = await fs.readBytes(path);
    } catch (_) {
      throw WatermarkAssetException(t('图片无法解析'));
    }
    if (p.extension(path).toLowerCase() == '.svg') {
      try {
        final svg = await bridge.rasterizeSvg(bytes, svgRasterLong);
        final stored = await bridge.storableAsset(svg.png, 'image/png');
        return (
          renderBytes: svg.png,
          ext: 'png',
          storedBytes: stored.bytes,
          mime: stored.mime,
          aspect: svg.aspect,
        );
      } catch (_) {
        throw WatermarkAssetException(t('图片无法解析'));
      }
    }
    final raw = await bridge.describeImage(path);
    if (raw == 'null') throw WatermarkAssetException(t('图片无法解析'));
    final json = jsonDecode(raw) as Map<String, Object?>;
    final w = (json['width'] as num?)?.toDouble() ?? 0;
    final h = (json['height'] as num?)?.toDouble() ?? 0;
    final format = json['format'] as String?;
    // 项目只吃 JPG / PNG：认不出格式或量不出尺寸的一律按「无法解析」处理
    if (w <= 0 || h <= 0 || format == null) {
      throw WatermarkAssetException(t('图片无法解析'));
    }
    if (format != 'jpg' && format != 'png') {
      throw WatermarkAssetException(t('图片无法解析'));
    }
    final stored = await bridge.storableAsset(
      bytes,
      format == 'png' ? 'image/png' : 'image/jpeg',
    );
    return (
      renderBytes: bytes,
      ext: format,
      storedBytes: stored.bytes,
      mime: stored.mime,
      aspect: w / h,
    );
  }

  /// 素材入库：渲染用的原图复制到缓存目录，入库形态转成 dataUrl
  Future<String> _registerAsset(_AssetPrep prep, String name) async {
    final id = uid();
    final file = await _writeAssetFile(id, prep.renderBytes, prep.ext);
    _assetFiles[id] = file;
    state = state.copyWith(
      assets: {
        ...state.assets,
        id: SerializedAsset(
          id: id,
          name: name,
          dataUrl: 'data:${prep.mime};base64,${base64Encode(prep.storedBytes)}',
          aspect: prep.aspect,
        ),
      },
    );
    return id;
  }

  Future<String> _writeAssetFile(String id, List<int> bytes, String ext) async {
    final dir = await _assetCacheDir();
    if (dir == null) throw WatermarkAssetException(t('素材导入失败'));
    final file = p.join(dir, '$id.$ext');
    try {
      await fs.writeBytes(file, bytes);
    } catch (_) {
      throw WatermarkAssetException(t('素材导入失败'));
    }
    return file;
  }

  Future<String?> _assetCacheDir() async {
    final base =
        ref.read(appPathsProvider).appDataDir ?? Directory.systemTemp.path;
    final dir = p.join(base, watermarkAssetDirName);
    try {
      await fs.ensureDir(dir);
      return dir;
    } catch (_) {
      return null;
    }
  }

  /// 素材的渲染文件：会话里第一次用到时按 dataUrl 还原到缓存目录
  Future<String?> _assetFile(SerializedAsset asset) async {
    final hit = _assetFiles[asset.id];
    if (hit != null) return hit;
    final parsed = _parseDataUrl(asset.dataUrl);
    if (parsed == null) return null;
    final ext =
        _extOfMime(parsed.mime) ?? await bridge.sniffFormat(parsed.bytes);
    if (ext == null) return null;
    try {
      final file = await _writeAssetFile(asset.id, parsed.bytes, ext);
      _assetFiles[asset.id] = file;
      return file;
    } catch (_) {
      return null;
    }
  }

  /// 收集图层引用到的素材，交给渲染 / 导出（按文件路径）
  Future<List<({String id, String path})>> assetPayloads(
    List<WatermarkLayer> layerList,
  ) async {
    final ids = <String>{};
    for (final l in layerList) {
      if (l is ImageLayer) {
        ids.add(l.assetId);
      } else if (l is BackgroundLayer &&
          l.source == BgSource.custom &&
          l.assetId != null) {
        ids.add(l.assetId!);
      }
    }
    // 「仅当前照片」的背景覆盖图同样要给渲染侧
    ids.addAll(state.bgOverrides.values);
    final out = <({String id, String path})>[];
    for (final id in ids) {
      final asset = state.assets[id];
      if (asset == null) continue;
      final path = await _assetFile(asset);
      if (path != null) out.add((id: id, path: path));
    }
    return out;
  }

  /* ---------- 背景「仅当前照片」 ---------- */

  /// 写入 / 清除某张照片的背景覆盖
  void setBgOverride(String imageId, String? assetId) {
    final next = {...state.bgOverrides};
    if (assetId == null || assetId.isEmpty) {
      next.remove(imageId);
    } else {
      next[imageId] = assetId;
    }
    state = state.copyWith(bgOverrides: next);
    if (!state.studioActive) schedulePersist();
  }

  /// 给一组图层应用背景覆盖：第一个可见背景层改用覆盖素材
  List<WatermarkLayer> _withBackgroundOverride(
    List<WatermarkLayer> list,
    String assetId,
  ) {
    final out = <WatermarkLayer>[];
    var done = false;
    for (final l in list) {
      if (!done && l is BackgroundLayer && l.visible) {
        // 布局与渲染取列表第一个可见背景层
        out.add(
          l.copyWith(
            source: BgSource.custom,
            assetId: assetId,
            aspect: state.assets[assetId]?.aspect ?? l.aspect,
          ),
        );
        done = true;
      } else {
        out.add(l);
      }
    }
    return out;
  }

  /* ---------- 取数 / 序列化 ---------- */

  /// 当前编辑目标的图层（工作室时取草稿）
  List<WatermarkLayer> plainLayers() =>
      state.studioActive ? state.studioLayers : state.layers;

  /// 全部照片独立水印的快照，供导出使用：
  /// 「仅当前照片使用」的自定义背景在这里展开成完整图层副本，
  /// 导出侧无需感知覆盖机制
  Map<String, List<WatermarkLayer>> perImageSnapshot() {
    final out = <String, List<WatermarkLayer>>{};
    for (final entry in state.perImage.entries) {
      final assetId = state.bgOverrides[entry.key];
      out[entry.key] = assetId == null
          ? entry.value
          : _withBackgroundOverride(entry.value, assetId);
    }
    for (final entry in state.bgOverrides.entries) {
      if (out.containsKey(entry.key)) continue;
      out[entry.key] = _withBackgroundOverride(state.layers, entry.value);
    }
    return out;
  }

  /// 序列化一组图层（连同它们引用的素材）：模板保存与项目持久化共用
  ({List<WatermarkLayer> layers, List<SerializedAsset> assets}) serializeList(
    List<WatermarkLayer> list,
  ) => _serializeList(list, state.assets, state.bgOverrides);

  /// 保存模板时序列化当前编辑目标（可能是某张照片的独立水印）
  ({List<WatermarkLayer> layers, List<SerializedAsset> assets}) serialize() =>
      serializeList(state.editTarget);

  ({List<WatermarkLayer> layers, List<SerializedAsset> assets}) _serializeList(
    List<WatermarkLayer> list,
    Map<String, SerializedAsset> assets,
    Map<String, String> bgOverrides,
  ) {
    final used = <String>{};
    for (final l in list) {
      if (l is ImageLayer) {
        used.add(l.assetId);
      } else if (l is BackgroundLayer &&
          l.source == BgSource.custom &&
          l.assetId != null) {
        used.add(l.assetId!);
      }
    }
    // 背景「仅当前照片」覆盖引用的素材一并序列化，否则持久化后图就丢了
    used.addAll(bgOverrides.values);
    return (
      layers: list,
      assets: [
        for (final a in assets.values)
          if (used.contains(a.id)) a,
      ],
    );
  }

  /* ---------- 模板 / 撤销重做 ---------- */

  Map<String, SerializedAsset> _withAssets(List<SerializedAsset> incoming) {
    final next = {...state.assets};
    for (final a in incoming) {
      // 素材缓存是会话级的：同 id 已经加载过就不覆盖
      if (!next.containsKey(a.id)) next[a.id] = a;
    }
    return next;
  }

  /// 整份替换当前编辑目标（应用模板 / 工作室清空）
  void applySerialized(
    List<WatermarkLayer> layersData,
    List<SerializedAsset> assetData,
  ) {
    final incoming = [for (final l in layersData) migrateLayer(l)];
    final sel = incoming.isEmpty ? const <String>[] : [incoming.first.id];
    // 工作室内应用模板只写草稿，不触碰照片正在使用的项目级水印
    final next = state.studioActive
        ? state.copyWith(studioLayers: incoming)
        : state.copyWith(layers: incoming);
    _commit(next.copyWith(assets: _withAssets(assetData), selectedIds: sel));
  }

  /// 把模板图层应用到当前编辑目标（项目级或独立副本）。
  /// replace 完全覆盖，append 追加到现有图层之后。
  void applyToTarget(
    List<WatermarkLayer> layersData,
    List<SerializedAsset> assetData, {
    ApplyMode mode = ApplyMode.replace,
  }) {
    final incoming = [for (final l in layersData) migrateLayer(l)];
    final sel = incoming.isEmpty ? const <String>[] : [incoming.first.id];
    final assets = _withAssets(assetData);
    if (mode == ApplyMode.append) {
      // 工作室沙箱：覆盖 / 追加都只作用于草稿
      _commit(
        _withTarget([
          ...state.editTarget,
          ...incoming,
        ]).copyWith(assets: assets, selectedIds: sel),
      );
      return;
    }
    _commit(_withTarget(incoming).copyWith(assets: assets, selectedIds: sel));
  }

  /// 撤销 / 重做：整份替换当前项目的项目级水印与逐图独立水印。
  /// 只处理照片使用中的图层，不碰工作室草稿（草稿有自己的保存语义）。
  void restoreState(
    List<WatermarkLayer> nextLayers,
    Map<String, List<WatermarkLayer>> nextPerImage, {
    Map<String, String>? nextBgOverrides,
  }) {
    var next = state.copyWith(
      layers: [for (final l in nextLayers) migrateLayer(l)],
      perImage: {
        for (final e in nextPerImage.entries)
          e.key: [for (final l in e.value) migrateLayer(l)],
      },
    );
    if (nextBgOverrides != null) {
      next = next.copyWith(bgOverrides: {...nextBgOverrides});
    }
    final first = next.editTarget.isEmpty ? null : next.editTarget.first;
    _commit(next.copyWith(selectedIds: first == null ? const [] : [first.id]));
  }

  /* ---------- 持久化：只写当前作用域的分片 ---------- */

  String? _shardPath(String scope) {
    final root = ref.read(appPathsProvider).root;
    if (root == null) return null;
    // 作用域里的 `:` 在 Windows 上不是合法文件名字符，编码后落盘
    return p.join(root, watermarkDirName, '${Uri.encodeComponent(scope)}.json');
  }

  void schedulePersist() => _saver?.schedule();

  /// 立即写出水印：切目录 / 切后台 / 退出前调用，避免 500ms 窗口丢改动
  Future<void> flushPersist() async {
    _saver?.cancel();
    await _writeShard(state, state.scopeKey);
  }

  Future<void> _persist() => _writeShard(state, state.scopeKey);

  Future<void> _writeShard(WatermarkState snapshot, String scope) async {
    // 工作室草稿不写入；没有打开项目时也没有可写的分片
    if (snapshot.studioActive || scope.isEmpty) return;
    final path = _shardPath(scope);
    if (path == null) return;
    try {
      // 项目从未存过配置、现在也没有任何图层：不落盘，不给它留一个空分片
      if (snapshot.layers.isEmpty && !await fs.pathExists(path)) return;
      // 恒写「项目级」水印：正在编辑某张照片的独立水印时，不能把它顶成项目默认
      final payload = _serializeList(
        snapshot.layers,
        snapshot.assets,
        snapshot.bgOverrides,
      );
      final ok = await writeJsonFile(path, {
        'layers': [for (final l in payload.layers) l.toJson()],
        'assets': [for (final a in payload.assets) a.toJson()],
        if (snapshot.bgOverrides.isNotEmpty)
          'bgOverrides': snapshot.bgOverrides,
      });
      if (ok) {
        _persistWarned = false;
        return;
      }
      // 写不进去（多为权限或磁盘空间）：必须告诉用户
      if (!_persistWarned) {
        _persistWarned = true;
        ref
            .read(toastProvider.notifier)
            .error(t('本地存储空间不足，水印配置未能保存；本次会话内仍然有效'));
      }
    } catch (_) {
      // 序列化失败（素材异常）：放弃本次持久化，不影响画面
    }
  }

  /* ---------- 作用域 ---------- */

  String _scopeOf(String? projectId) => (projectId == null || projectId.isEmpty)
      ? ''
      : '$projectScopePrefix$projectId';

  /// 切换水印作用域（工作项目）。
  ///
  /// 这是「水印只属于一个工作项目」的闸门：切换时先把旧项目的改动落盘、
  /// 暂存它的逐图水印，再清空运行态并载入新项目的配置。
  /// 传入空串 = 当前没有打开项目：保持无水印，绝不沿用上一个项目的图层。
  void _setScope(String next) {
    if (next == state.scopeKey) return;
    final prev = state;
    if (prev.scopeKey.isNotEmpty) {
      _saver?.cancel();
      unawaited(_writeShard(prev, prev.scopeKey));
      _perImageByScope[prev.scopeKey] = prev.perImage;
    }
    final seq = ++_scopeSeq;
    state = WatermarkState(
      scopeKey: next,
      scopeEpoch: prev.scopeEpoch + 1,
      // 素材是会话级的：切项目不清空，已还原的渲染文件继续可用
      assets: prev.assets,
      perImage: next.isEmpty ? const {} : (_perImageByScope[next] ?? const {}),
    );
    if (next.isEmpty) return;
    unawaited(_loadShard(next, seq));
  }

  /// 读当前作用域的分片。数据损坏时落在「无水印」——绝不回退到其他项目的配置。
  Future<void> _loadShard(String scope, int seq) async {
    final raw = await readJsonFile(_shardPath(scope));
    if (seq != _scopeSeq) return;
    final layers = <WatermarkLayer>[];
    final assets = <SerializedAsset>[];
    final overrides = <String, String>{};
    try {
      final rawLayers = raw?['layers'];
      if (rawLayers is! List) throw const FormatException();
      for (final e in rawLayers) {
        layers.add(
          migrateLayer(
            WatermarkLayer.fromJson((e as Map).cast<String, Object?>()),
          ),
        );
      }
      for (final e in (raw!['assets'] as List? ?? const [])) {
        assets.add(
          SerializedAsset.fromJson((e as Map).cast<String, Object?>()),
        );
      }
      final rawOverrides = raw['bgOverrides'];
      if (rawOverrides is Map) {
        for (final e in rawOverrides.entries) {
          final v = e.value;
          if (v is String) overrides['${e.key}'] = v;
        }
      }
    } catch (_) {
      // 整份放弃：半截图层比没有水印更难收拾
      state = state.copyWith(scopeEpoch: state.scopeEpoch + 1);
      return;
    }
    state = state.copyWith(
      layers: layers,
      assets: _withAssets(assets),
      bgOverrides: overrides,
      selectedIds: layers.isEmpty ? const [] : [layers.first.id],
      scopeEpoch: state.scopeEpoch + 1,
    );
  }

  /// 项目被删除：它的分片不再有归属，一并清除，避免残留数据在新建同名项目
  /// 或复用 id 时被读回来。
  void forgetProject(String id) {
    final key = '$projectScopePrefix$id';
    _perImageByScope.remove(key);
    final path = _shardPath(key);
    if (path != null) unawaited(fs.removePath(path));
    if (state.scopeKey != key) return;
    // 正在编辑的就是它：直接清空，不走 _setScope（那会把分片又写回去）
    _saver?.cancel();
    _scopeSeq++;
    state = WatermarkState(
      assets: state.assets,
      scopeEpoch: state.scopeEpoch + 1,
    );
  }
}

/* ------------------------------------------------------------------ data URL */

({String mime, Uint8List bytes})? _parseDataUrl(String url) {
  if (!url.startsWith('data:')) return null;
  final comma = url.indexOf(',');
  if (comma < 0) return null;
  final mime = url.substring(5, comma).split(';').first;
  try {
    return (mime: mime, bytes: base64Decode(url.substring(comma + 1)));
  } catch (_) {
    return null;
  }
}

/// 解码器按扩展名选分支（Rust 侧用 `image::open`），所以落盘后缀必须与编码一致
String? _extOfMime(String mime) => switch (mime) {
  'image/png' => 'png',
  'image/jpeg' => 'jpg',
  'image/webp' => 'webp',
  _ => null,
};
