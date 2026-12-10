// 图库：当前项目里的照片列表与选择状态，对应 V1 的 src/stores/images.ts。
//
// V1 的条目带一个内存 Blob；V2 的条目只记磁盘路径，尺寸 / EXIF / 缩略图由 Rust
// 核心按需读出后补齐，整张照片不驻留 Dart 内存——安卓上 50MP 的照片整图解码
// 要几秒、上百 MB，V1 吃过这个亏。

import 'dart:convert';
import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge.dart' as bridge;
import '../core/i18n/i18n.dart';
import '../core/models/image.dart';
import 'settings_store.dart';
import 'toast_store.dart';

/// 图库缩略图长边（px）：60px 缩略图按 2x DPR 留足余量
const int thumbLongEdge = 240;

/// 补齐尺寸 / EXIF / 缩略图的并发数：过高会与预览渲染抢 CPU
const int hydrateParallel = 4;

class ImagesState {
  const ImagesState({
    this.items = const [],
    this.activeId,
    this.selectedIds = const {},
    this.multiSelect = false,
    this.lastChecked,
  });

  final List<ImageItem> items;

  /// 当前照片（编辑页正在看的那张）
  final String? activeId;

  /// 多选模式下勾选的照片
  final Set<String> selectedIds;
  final bool multiSelect;

  /// Shift 范围选择的锚点（最近一次勾选的照片）
  final String? lastChecked;

  int get count => items.length;

  ImageItem? get active {
    for (final item in items) {
      if (item.id == activeId) return item;
    }
    return null;
  }

  ImageItem? find(String id) {
    for (final item in items) {
      if (item.id == id) return item;
    }
    return null;
  }

  ImagesState copyWith({
    List<ImageItem>? items,
    String? activeId,
    Set<String>? selectedIds,
    bool? multiSelect,
    String? lastChecked,
    bool clearActive = false,
    bool clearLastChecked = false,
  }) => ImagesState(
    items: items ?? this.items,
    activeId: clearActive ? null : (activeId ?? this.activeId),
    selectedIds: selectedIds ?? this.selectedIds,
    multiSelect: multiSelect ?? this.multiSelect,
    lastChecked: clearLastChecked ? null : (lastChecked ?? this.lastChecked),
  );
}

final imagesProvider = NotifierProvider<ImagesStore, ImagesState>(
  ImagesStore.new,
);

class ImagesStore extends Notifier<ImagesState> {
  @override
  ImagesState build() => const ImagesState();

  /* ------------------------------------------------------------------ 列表 */

  /// 工作区装载：整体替换图库内容
  void setItems(List<ImageItem> next) => state = ImagesState(
    items: List.unmodifiable(next),
    activeId: next.isEmpty ? null : next.first.id,
  );

  /// 增量追加一个条目（导入照片时）
  void adopt(ImageItem item) {
    final next = [...state.items, item];
    state = state.copyWith(
      items: List.unmodifiable(next),
      activeId: state.activeId ?? item.id,
    );
  }

  void patchItem(String id, ImageItem Function(ImageItem current) apply) {
    final i = state.items.indexWhere((e) => e.id == id);
    if (i < 0) return;
    final next = [...state.items];
    next[i] = apply(next[i]);
    state = state.copyWith(items: List.unmodifiable(next));
  }

  /// 替换缩略图（几何合成结果由调用方生成）
  void setThumb(String id, Uint8List bytes) =>
      patchItem(id, (item) => item.copyWith(thumb: bytes));

  void remove(List<String> ids) {
    final gone = ids.toSet();
    final kept = [
      for (final item in state.items)
        if (!gone.contains(item.id)) item,
    ];
    state = state.copyWith(
      items: List.unmodifiable(kept),
      selectedIds: {
        for (final id in state.selectedIds)
          if (!gone.contains(id)) id,
      },
      activeId: state.activeId != null && gone.contains(state.activeId)
          ? (kept.isEmpty ? null : kept.first.id)
          : state.activeId,
    );
  }

  void clear() => state = const ImagesState();

  /* ------------------------------------------------------------------ 选择 */

  void select(String id, {bool additive = false}) {
    final next = additive
        ? (state.selectedIds.contains(id)
              ? ({...state.selectedIds}..remove(id))
              : {...state.selectedIds, id})
        : {id};
    state = state.copyWith(selectedIds: next, activeId: id);
  }

  void toggleMultiSelect([bool? on]) {
    final next = on ?? !state.multiSelect;
    state = next
        ? state.copyWith(multiSelect: true)
        : state.copyWith(
            multiSelect: false,
            selectedIds: const {},
            clearLastChecked: true,
          );
  }

  /// 勾选 / 取消勾选一张（不改变当前照片）
  void toggleSelect(String id) {
    final next = {...state.selectedIds};
    if (!next.remove(id)) next.add(id);
    state = state.copyWith(selectedIds: next, lastChecked: id);
  }

  /// 从锚点到目标照片的区间全部勾选（Shift + 点击）
  void selectRange(String anchorId, String id) {
    final order = [for (final item in state.items) item.id];
    final a = order.indexOf(anchorId);
    final b = order.indexOf(id);
    if (a < 0 || b < 0) return;
    final next = {...state.selectedIds};
    for (var i = min(a, b); i <= max(a, b); i++) {
      next.add(order[i]);
    }
    state = state.copyWith(selectedIds: next, lastChecked: id);
  }

  void selectAll() => state = state.copyWith(
    selectedIds: {for (final item in state.items) item.id},
  );

  /// 按方向键顺序切换当前照片（循环），返回是否切换成功
  bool step(int delta) {
    final list = state.items;
    if (list.length < 2) return false;
    final i = list.indexWhere((x) => x.id == state.activeId);
    final from = i < 0 ? 0 : i;
    final next =
        list[((from + delta) % list.length + list.length) % list.length];
    state = state.copyWith(activeId: next.id, selectedIds: {next.id});
    return true;
  }

  /* ------------------------------------------------------------------ 补齐 */

  /// 补齐一张照片的尺寸 / EXIF / 缩略图
  Future<void> processItem(String id) async {
    final item = state.find(id);
    if (item == null) return;
    final hydrated = await hydrateItem(item);
    patchItem(id, (_) => hydrated);
  }

  /// 并发补齐一批新导入的照片，全部完成后按设置提示 EXIF 缺失
  Future<void> processAdded(List<String> ids) async {
    if (ids.isEmpty) return;
    var cursor = 0;
    var missingExif = 0;
    Future<void> worker() async {
      while (cursor < ids.length) {
        final id = ids[cursor++];
        await processItem(id);
        final item = state.find(id);
        if (item != null && item.exif == null) missingExif++;
      }
    }

    await Future.wait([
      for (var i = 0; i < min(hydrateParallel, ids.length); i++) worker(),
    ]);

    if (missingExif > 0 && ref.read(settingsProvider).exifNotice) {
      ref
          .read(toastProvider.notifier)
          .info(
            missingExif == ids.length
                ? t('这批照片都没有 EXIF 拍摄信息，相关令牌会留空')
                : t('有 {0} 张照片缺少 EXIF 拍摄信息，相关令牌会留空', [missingExif]),
          );
    }
  }
}

/// 读一张照片的尺寸、EXIF 与缩略图；文件读不到时标记失联。
///
/// 尺寸与格式只读文件头（几 KB），缩略图由 Rust 侧按小尺寸解码——
/// 不为读尺寸整图解码。
Future<ImageItem> hydrateItem(ImageItem item) async {
  try {
    final raw = await bridge.describeImage(item.path);
    if (raw == 'null') return item.copyWith(missing: true);
    final json = jsonDecode(raw) as Map<String, Object?>;
    return item.copyWith(
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
      exif: await readExifSummary(item.path),
      // 缩略图用「透明像素先铺白」的封面合成：JPEG 没有透明通道，
      // 直接编码会把 PNG 的透明区压成黑块
      thumb: await _thumbOf(item.path),
      missing: false,
    );
  } catch (_) {
    // 单张失败不中断队列：标记失联，界面回落到占位
    return item.copyWith(missing: true);
  }
}

Future<ExifSummary?> readExifSummary(String path) async {
  try {
    final raw = await bridge.readExif(path);
    if (raw.isEmpty || raw == 'null') return null;
    final decoded = jsonDecode(raw);
    return decoded is Map
        ? ExifSummary.fromJson(decoded.cast<String, Object?>())
        : null;
  } catch (_) {
    return null;
  }
}

Future<Uint8List?> _thumbOf(String path) async {
  try {
    return await bridge.cover(path, thumbLongEdge);
  } catch (_) {
    // 缩略图失败不影响条目本身：界面回落到占位底色
    return null;
  }
}
