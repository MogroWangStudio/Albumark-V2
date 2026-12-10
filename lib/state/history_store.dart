// 全局撤销 / 重做：对应 V1 的 src/stores/history.ts。
//
// 采用「整份快照」而不是逐条命令：编辑操作分散在两个 store（调节 + 裁剪、
// 水印），快照能保证任意组合都能精确回退，也不会因为某一处新功能忘了登记
// 命令而漏掉撤销点。快照里只有纯数据（图层不含素材位图，素材单独存在
// assets 里），40 步的量级对内存没有压力。
//
// V2 的状态全部不可变（改一处就换一个新实例），所以快照直接持有引用，
// 不必像 V1 那样深拷贝——store 里的所有写入都是「新建一份再换上去」。
//
// 这个 store 需要有人读它才会开始工作（监听调节 / 水印 / 工作区三个 store）：
// 外壳层必须 watch 一次 historyProvider。

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/i18n/i18n.dart';
import '../core/models/adjustments.dart';
import '../core/models/crop.dart';
import '../core/models/watermark.dart';
import '../core/storage/json_store.dart';
import 'adjust_store.dart';
import 'images_store.dart';
import 'toast_store.dart';
import 'watermark_store.dart';
import 'workspace_store.dart';

/// 历史深度：连续拖滑杆只会按停顿合并，40 步足够覆盖一次完整调整
const int historyLimit = 40;

/// 连续操作的合并窗口：滑杆拖动停下 320ms 才落一步
const Duration historyIdle = Duration(milliseconds: 320);

/// 一份编辑快照：调节 + 裁剪 + 水印的全部纯数据
class EditSnapshot {
  const EditSnapshot({
    required this.values,
    required this.perImage,
    required this.crops,
    required this.layers,
    required this.wmPerImage,
    required this.wmBgOverrides,
  });

  final Adjustments values;
  final Map<String, Adjustments> perImage;
  final Map<String, Crop> crops;
  final List<WatermarkLayer> layers;
  final Map<String, List<WatermarkLayer>> wmPerImage;
  final Map<String, String> wmBgOverrides;
}

class HistoryEntry {
  const HistoryEntry({required this.state, required this.label});

  final EditSnapshot state;

  /// 这一步做了什么，用于按钮提示「撤销调节 / 撤销水印 / 撤销裁剪」
  final String label;
}

class HistoryState {
  const HistoryState({
    this.past = const [],
    this.future = const [],
    this.current,
    this.pending = false,
  });

  final List<HistoryEntry> past;
  final List<HistoryEntry> future;
  final HistoryEntry? current;

  /// 有改动尚未落步（防抖窗口内）：撤销按钮应立即变为可用
  final bool pending;

  bool get canUndo => past.isNotEmpty || pending;

  bool get canRedo => future.isNotEmpty && !pending;

  String get undoLabel => current?.label ?? '';

  String get redoLabel => future.isEmpty ? '' : future.last.label;

  HistoryState copyWith({
    List<HistoryEntry>? past,
    List<HistoryEntry>? future,
    HistoryEntry? current,
    bool? pending,
  }) => HistoryState(
    past: past ?? this.past,
    future: future ?? this.future,
    current: current ?? this.current,
    pending: pending ?? this.pending,
  );
}

final historyProvider = NotifierProvider<HistoryStore, HistoryState>(
  HistoryStore.new,
);

class HistoryStore extends Notifier<HistoryState> {
  DebouncedSaver? _saver;

  /// 回填期间屏蔽监听，避免「恢复」本身又生成一步历史
  bool _applying = false;

  /* 上一次见到的编辑相关实例：按引用比较，筛掉选中 / 面板页 / 草稿这类
     与历史无关的变化（V1 用的是按字段 watch，V2 只能按整个 store 监听） */
  Adjustments? _seenValues;
  Map<String, Adjustments>? _seenPerImage;
  Map<String, Crop>? _seenCrops;
  List<WatermarkLayer>? _seenLayers;
  Map<String, List<WatermarkLayer>>? _seenWmPerImage;
  Map<String, String>? _seenBgOverrides;

  /* 上一次见到的「基线条件」：任一变化都要重立基线 */
  bool? _seenHydrated;
  String? _seenScopeKey;
  int? _seenEpoch;
  String? _seenProjectId;

  @override
  HistoryState build() {
    _saver = DebouncedSaver(_commit, historyIdle);
    ref.onDispose(() => _saver?.cancel());
    ref.listen(adjustProvider, (_, _) => _onChange());
    ref.listen(watermarkProvider, (_, _) => _onChange());
    ref.listen(workspaceProvider, (_, _) => _onChange());
    _syncSeen();
    return HistoryState(
      current: HistoryEntry(state: _snapshot(), label: '编辑'),
    );
  }

  /// 水印工作室是沙盒草稿，保存语义独立，不参与照片编辑的撤销
  bool get suspended => ref.read(watermarkProvider).studioActive;

  /* ---------- 监听 ---------- */

  void _onChange() {
    final seen = _syncSeen();
    if (seen.rebase) {
      reset();
      return;
    }
    if (!seen.changed) return;
    if (_applying || ref.read(watermarkProvider).studioActive) return;
    state = state.copyWith(pending: true);
    _saver?.schedule();
  }

  /// 记下当前各 store 的编辑相关实例；返回是否需要重立基线、以及编辑数据
  /// 是否真的变了（选中 / 面板页 / 草稿这类变化不算）。
  ///
  /// 基线条件：项目换了、水印作用域换了、水印分片读完了、调节存档读完了。
  /// 后面两条是 V2 才有的——V1 从 localStorage 同步读，V2 是异步读文件，
  /// 基线必须立在装载完成之后，否则「读入存档」会被记成一步可撤销的编辑。
  ({bool rebase, bool changed}) _syncSeen() {
    final adjust = ref.read(adjustProvider);
    final wm = ref.read(watermarkProvider);
    final projectId = ref.read(workspaceProvider).current?.id;

    final rebase =
        adjust.hydrated != _seenHydrated ||
        wm.scopeKey != _seenScopeKey ||
        wm.scopeEpoch != _seenEpoch ||
        projectId != _seenProjectId;

    final changed =
        !identical(adjust.values, _seenValues) ||
        !identical(adjust.perImage, _seenPerImage) ||
        !identical(adjust.crops, _seenCrops) ||
        !identical(wm.layers, _seenLayers) ||
        !identical(wm.perImage, _seenWmPerImage) ||
        !identical(wm.bgOverrides, _seenBgOverrides);

    _seenHydrated = adjust.hydrated;
    _seenScopeKey = wm.scopeKey;
    _seenEpoch = wm.scopeEpoch;
    _seenProjectId = projectId;

    _seenValues = adjust.values;
    _seenPerImage = adjust.perImage;
    _seenCrops = adjust.crops;
    _seenLayers = wm.layers;
    _seenWmPerImage = wm.perImage;
    _seenBgOverrides = wm.bgOverrides;

    return (rebase: rebase, changed: changed);
  }

  /* ---------- 快照与比对 ---------- */

  EditSnapshot _snapshot() {
    final adjust = ref.read(adjustProvider);
    final wm = ref.read(watermarkProvider);
    return EditSnapshot(
      values: adjust.values,
      perImage: adjust.perImage,
      crops: adjust.crops,
      layers: wm.layers,
      wmPerImage: wm.perImage,
      wmBgOverrides: wm.bgOverrides,
    );
  }

  static String _encAdjust(EditSnapshot s) => jsonEncode([
    s.values.toJson(),
    {for (final e in s.perImage.entries) e.key: e.value.toJson()},
  ]);

  static String _encCrops(EditSnapshot s) =>
      jsonEncode({for (final e in s.crops.entries) e.key: e.value.toJson()});

  static String _encWatermark(EditSnapshot s) => jsonEncode([
    [for (final l in s.layers) l.toJson()],
    {
      for (final e in s.wmPerImage.entries)
        e.key: [for (final l in e.value) l.toJson()],
    },
    s.wmBgOverrides,
  ]);

  /// 比对两份快照，判断这次改动属于哪一类编辑
  static String _labelFor(EditSnapshot a, EditSnapshot b) {
    if (_encCrops(a) != _encCrops(b)) return '裁剪';
    if (_encWatermark(a) != _encWatermark(b)) return '水印';
    if (_encAdjust(a) != _encAdjust(b)) return '调节';
    return '编辑';
  }

  static bool _same(EditSnapshot a, EditSnapshot b) =>
      _encAdjust(a) == _encAdjust(b) &&
      _encCrops(a) == _encCrops(b) &&
      _encWatermark(a) == _encWatermark(b);

  /* ---------- 落步 ---------- */

  Future<void> _commit() async {
    if (_applying) return;
    final next = _snapshot();
    final cur = state.current;
    if (cur == null) {
      state = state.copyWith(
        pending: false,
        current: HistoryEntry(state: next, label: '编辑'),
      );
      return;
    }
    if (_same(next, cur.state)) {
      state = state.copyWith(pending: false);
      return;
    }
    final past = [...state.past, cur];
    state = state.copyWith(
      pending: false,
      past: past.length > historyLimit
          ? past.sublist(past.length - historyLimit)
          : past,
      current: HistoryEntry(state: next, label: _labelFor(cur.state, next)),
      future: const [],
    );
  }

  /// 立刻结算防抖中的改动：撤销前必须先把它落成一步，否则会撤掉上一步
  void flush() => _saver?.flush();

  void _restore(EditSnapshot s) {
    _applying = true;
    final images = ref.read(imagesProvider);
    final adjust = ref.read(adjustProvider.notifier);
    final wm = ref.read(watermarkProvider.notifier);
    adjust.restoreState(values: s.values, perImage: s.perImage, crops: s.crops);
    wm.restoreState(s.layers, s.wmPerImage, nextBgOverrides: s.wmBgOverrides);
    wm.setEditContext(images.activeId);
    // 正在裁剪页时把草稿同步到回填后的裁剪，避免预览与实际状态脱节
    final after = ref.read(adjustProvider);
    if (after.cropMode) {
      adjust.setCropDraft(after.cropOf(images.activeId) ?? Crop.full);
    }
    // 等这一轮监听都跑完再放行
    Future.microtask(() => _applying = false);
  }

  /* ---------- 撤销 / 重做 ---------- */

  void undo() {
    if (ref.read(watermarkProvider).studioActive) {
      ref.read(toastProvider.notifier).info(t('水印工作室的草稿不进入撤销历史'));
      return;
    }
    flush();
    final past = [...state.past];
    if (past.isEmpty) {
      ref.read(toastProvider.notifier).info(t('没有可撤销的操作'));
      return;
    }
    final prev = past.removeLast();
    final cur = state.current;
    state = state.copyWith(
      past: past,
      future: cur == null ? state.future : [...state.future, cur],
      current: prev,
    );
    _restore(prev.state);
  }

  void redo() {
    if (ref.read(watermarkProvider).studioActive) {
      ref.read(toastProvider.notifier).info(t('水印工作室的草稿不进入撤销历史'));
      return;
    }
    flush();
    final future = [...state.future];
    if (future.isEmpty) {
      ref.read(toastProvider.notifier).info(t('没有可重做的操作'));
      return;
    }
    final next = future.removeLast();
    final cur = state.current;
    var past = state.past;
    if (cur != null) {
      past = [...past, cur];
      if (past.length > historyLimit) {
        past = past.sublist(past.length - historyLimit);
      }
    }
    state = state.copyWith(past: past, future: future, current: next);
    _restore(next.state);
  }

  /// 以当前状态为起点清空历史：启动装载完成、切换项目时调用
  void reset() {
    _saver?.cancel();
    state = HistoryState(
      current: HistoryEntry(state: _snapshot(), label: '编辑'),
    );
  }
}
