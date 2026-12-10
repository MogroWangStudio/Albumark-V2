// 调节与裁剪：对应 V1 的 src/stores/adjust.ts。
//
// 全局调节应用到所有未开启「单独调节」的照片；单独调节与裁剪随照片独立、
// 只在会话内有效。V1 把全局调节存在 localStorage，V2 存在数据根下的
// adjust.json（与工作目录同寿命：备份数据目录即备份全部调节参数）。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/adjust_math.dart';
import '../core/models/adjustments.dart';
import '../core/models/crop.dart';
import '../core/storage/json_store.dart';
import 'images_store.dart';
import 'providers.dart';

/// 全局调节的落盘文件（数据根下）
const String adjustFileName = 'adjust.json';

/// 防抖落盘间隔：拖滑杆时每帧都在变，合并成静默 400ms 一次
const Duration adjustPersistDelay = Duration(milliseconds: 400);

/// 操作面板当前页
enum EditPanel { watermark, adjust, crop, export }

class AdjustState {
  const AdjustState({
    this.values = Adjustments.neutral,
    this.perImage = const {},
    this.pickingWb = false,
    this.panel = EditPanel.watermark,
    this.crops = const {},
    this.cropDraft,
    this.cropRatio = 'free',
    this.hydrated = false,
  });

  /// 全局调节：应用到所有未开启「单独调节」的照片
  final Adjustments values;

  /// 单独调节的照片：id → 独立参数（存在即为开启），随会话结束不持久化
  final Map<String, Adjustments> perImage;

  /// 白平衡吸管待取样：预览层据此把下一次点击解释为「取中性色」
  final bool pickingWb;

  final EditPanel panel;

  /// 照片 id → 已应用的裁剪区域
  final Map<String, Crop> crops;

  /// 编辑中的裁剪框（归一化），确认后写入 crops
  final Crop? cropDraft;

  /// 裁剪比例预设值（cropRatios 的 value）
  final String cropRatio;

  /// 存档是否已读完：撤销历史等「立基线」的一方据此判断装载是否结束
  final bool hydrated;

  /// 裁剪模式（派生自面板页）：预览显示全图与裁剪框
  bool get cropMode => panel == EditPanel.crop;

  bool isIndividual(String? id) => id != null && perImage.containsKey(id);

  /// 该照片当前的生效参数：独立参数优先，否则全局
  Adjustments effectiveFor(String? id) =>
      (id != null ? perImage[id] : null) ?? values;

  Crop? cropOf(String? id) => id == null ? null : crops[id];

  AdjustState copyWith({
    Adjustments? values,
    Map<String, Adjustments>? perImage,
    bool? pickingWb,
    EditPanel? panel,
    Map<String, Crop>? crops,
    Crop? cropDraft,
    bool clearCropDraft = false,
    String? cropRatio,
    bool? hydrated,
  }) => AdjustState(
    values: values ?? this.values,
    perImage: perImage ?? this.perImage,
    pickingWb: pickingWb ?? this.pickingWb,
    panel: panel ?? this.panel,
    crops: crops ?? this.crops,
    cropDraft: clearCropDraft ? null : (cropDraft ?? this.cropDraft),
    cropRatio: cropRatio ?? this.cropRatio,
    hydrated: hydrated ?? this.hydrated,
  );
}

final adjustProvider = NotifierProvider<AdjustStore, AdjustState>(
  AdjustStore.new,
);

class AdjustStore extends Notifier<AdjustState> {
  DebouncedSaver? _saver;

  /// 存档读回来之前用户已经动过参数：读到的旧值不再覆盖
  bool _touched = false;

  @override
  AdjustState build() {
    _saver = DebouncedSaver(_persist, adjustPersistDelay);
    ref.onDispose(() => _saver?.cancel());
    // build 返回之后才能写 state
    Future.microtask(_load);
    return const AdjustState();
  }

  /* ---------- 落盘 ---------- */

  String? get _path => ref.read(appPathsProvider).file(adjustFileName);

  Future<void> _load() async {
    final json = await readJsonFile(_path);
    state = state.copyWith(
      values: (json != null && !_touched)
          ? Adjustments.fromJson(json)
          : state.values,
      hydrated: true,
    );
  }

  Future<void> _persist() async {
    await writeJsonFile(_path, state.values.toJson());
  }

  /// 立即写出防抖中的调节参数：切后台 / 页面隐藏 / 退出前调用
  Future<void> flushPersist() async => await _saver?.flush();

  void _setValues(Adjustments next) {
    _touched = true;
    if (next == state.values) return;
    state = state.copyWith(values: next);
    _saver?.schedule();
  }

  /* ---------- 全局 / 单独调节 ---------- */

  /// 全部滑杆与曲线归零
  void reset() => _setValues(Adjustments.neutral);

  /// 开启时从当前全局值取一份作为起点，关闭即回到全局参数
  void setIndividual(String? id, bool on) {
    if (id == null) return;
    final next = {...state.perImage};
    if (on) {
      next[id] = state.values;
    } else {
      next.remove(id);
    }
    state = state.copyWith(perImage: next);
  }

  /// 改某张照片的生效参数：独立参数优先，否则改全局
  void edit(String? id, Adjustments Function(Adjustments) patch) {
    final cur = state.effectiveFor(id);
    final next = patch(cur);
    if (next == cur) return;
    if (state.isIndividual(id)) {
      state = state.copyWith(perImage: {...state.perImage, id!: next});
      return;
    }
    _setValues(next);
  }

  /// 单独调节模式下把这张照片还原为全局参数
  void resetToGlobal(String? id) {
    if (id == null || !state.perImage.containsKey(id)) return;
    state = state.copyWith(perImage: {...state.perImage, id: state.values});
  }

  /// 纯数据快照：全部照片的独立参数（键与照片 id 对应），供导出使用
  Map<String, Adjustments> perImageSnapshot() => {...state.perImage};

  /// 把一组参数整份写入指定照片（预设应用）；无独立参数时先落成独立参数
  void applyToImages(List<String> ids, Adjustments src) {
    if (ids.isEmpty) return;
    final next = {...state.perImage};
    for (final id in ids) {
      next[id] = src;
    }
    state = state.copyWith(perImage: next);
  }

  /// 把一组参数写入全局（用于预设的「应用到全部照片」）
  void applyToGlobal(Adjustments src) => _setValues(_normalized(src));

  /// 撤销 / 重做：整份状态回填（全局 + 逐图 + 裁剪）
  void restoreState({
    required Adjustments values,
    required Map<String, Adjustments> perImage,
    required Map<String, Crop> crops,
  }) {
    _touched = true;
    state = state.copyWith(
      values: values,
      perImage: {...perImage},
      crops: {...crops},
    );
    _saver?.schedule();
  }

  /// 降噪强度为 0 时不带算法字段：强度与算法一起清掉，不留上一份的残留
  Adjustments _normalized(Adjustments src) =>
      (src.denoise ?? 0) <= 0 ? src.copyWith(clearDenoise: true) : src;

  /* ---------- 白平衡吸管 ---------- */

  void setPickingWb(bool on) => state = state.copyWith(pickingWb: on);

  /// 用取样色反解色温 / 色调：在当前值上叠加增量，使取样点三通道相等。
  /// 取样值来自预览合成结果（已含当前色温 / 色调），所以增量与现值可叠加。
  void applyWhiteBalanceSample(int r, int g, int b) {
    final id = ref.read(imagesProvider).activeId;
    final d = whiteBalanceDelta(r, g, b);
    edit(
      id,
      (a) => a.copyWith(
        temperature: (a.temperature + d.temperature)
            .round()
            .clamp(-100, 100)
            .toDouble(),
        tint: (a.tint + d.tint).round().clamp(-100, 100).toDouble(),
      ),
    );
  }

  /* ---------- 裁剪 ---------- */

  /// 切面板页：任何离开裁剪页的路径（点页签 / Esc）都自动保存草稿
  void setPanel(EditPanel next) {
    final prev = state.panel;
    if (next == prev) return;
    if (prev == EditPanel.crop) {
      commitCropDraft(ref.read(imagesProvider).activeId);
    }
    state = state.copyWith(panel: next);
  }

  /// 离开裁剪页：裁剪可复原，无需确认——草稿自动应用到当前照片
  void exitCrop() => setPanel(EditPanel.adjust);

  void setCropDraft(Crop? draft) =>
      state = state.copyWith(cropDraft: draft, clearCropDraft: draft == null);

  void setCropRatio(String value) => state = state.copyWith(cropRatio: value);

  /// 把草稿落为某张照片的裁剪：纯整图等同清除，其余原样写入
  void commitCropDraft(String? id) {
    final d = state.cropDraft;
    if (id == null || d == null) return;
    if (isPlainFullCrop(d)) {
      clearCrop(id);
    } else {
      setCrop(id, d);
    }
  }

  void setCrop(String id, Crop crop) {
    state = state.copyWith(crops: {...state.crops, id: crop});
  }

  void clearCrop(String id) {
    if (!state.crops.containsKey(id)) return;
    final next = {...state.crops}..remove(id);
    state = state.copyWith(crops: next);
  }
}
