// 调节预设：对应 V1 的 src/stores/adjustPresets.ts。
//
// 一条预设只存调节参数，不含水印与裁剪（那两者与构图强相关）。
// V1 存在 localStorage，V2 存在数据根下的 adjust-presets.json。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/i18n/i18n.dart';
import '../core/id.dart';
import '../core/models/adjustments.dart';
import '../core/storage/json_store.dart';
import 'adjust_store.dart';
import 'images_store.dart';
import 'providers.dart';
import 'toast_store.dart';

/// 预设的落盘文件（数据根下）
const String adjustPresetsFileName = 'adjust-presets.json';

/// 一条调节预设
class AdjustPreset {
  const AdjustPreset({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.values,
  });

  final String id;
  final String name;
  final int createdAt;
  final Adjustments values;

  factory AdjustPreset.fromJson(Map<String, Object?> json) => AdjustPreset(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    createdAt:
        (json['createdAt'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch,
    values: json['values'] is Map
        ? Adjustments.fromJson((json['values'] as Map).cast<String, Object?>())
        : Adjustments.neutral,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt,
    'values': values.toJson(),
  };

  AdjustPreset copyWith({String? name}) => AdjustPreset(
    id: id,
    name: name ?? this.name,
    createdAt: createdAt,
    values: values,
  );
}

final adjustPresetsProvider =
    NotifierProvider<AdjustPresetsStore, List<AdjustPreset>>(
      AdjustPresetsStore.new,
    );

class AdjustPresetsStore extends Notifier<List<AdjustPreset>> {
  /// 存档读回来之前用户已经改过列表：读到的旧值不再覆盖
  bool _touched = false;

  @override
  List<AdjustPreset> build() {
    // build 返回之后才能写 state
    Future.microtask(_load);
    return const [];
  }

  String? get _path => ref.read(appPathsProvider).file(adjustPresetsFileName);

  Future<void> _load() async {
    final json = await readJsonFile(_path);
    if (json == null || _touched) return;
    final raw = json['presets'];
    if (raw is! List) return;
    final list = <AdjustPreset>[];
    for (final e in raw) {
      if (e is! Map) continue;
      final p = AdjustPreset.fromJson(e.cast<String, Object?>());
      if (p.id.isEmpty || p.name.isEmpty) continue;
      list.add(p);
    }
    state = list;
  }

  Future<void> _persist() async {
    final ok = await writeJsonFile(_path, {
      'presets': [for (final p in state) p.toJson()],
    });
    if (!ok) {
      ref.read(toastProvider.notifier).error(t('预设保存失败：本地存储空间不足'));
    }
  }

  /// 名称去重：同名时追加序号，避免列表里两条一模一样的名字
  String uniqueName(String raw) {
    final trimmed = raw.trim();
    final base = trimmed.isEmpty ? t('未命名预设') : trimmed;
    if (!state.any((p) => p.name == base)) return base;
    var i = 2;
    while (state.any((p) => p.name == '$base $i')) {
      i++;
    }
    return '$base $i';
  }

  /// 把一份参数存为预设，返回新建的条目
  AdjustPreset save(String name, Adjustments values) {
    final preset = AdjustPreset(
      id: uid(),
      name: uniqueName(name),
      createdAt: DateTime.now().millisecondsSinceEpoch,
      values: values,
    );
    _touched = true;
    state = [preset, ...state];
    unawaited(_persist());
    return preset;
  }

  void remove(String id) {
    _touched = true;
    state = [
      for (final p in state)
        if (p.id != id) p,
    ];
    unawaited(_persist());
  }

  void rename(String id, String name) {
    final i = state.indexWhere((p) => p.id == id);
    if (i < 0) return;
    _touched = true;
    final next = [...state];
    next[i] = next[i].copyWith(name: uniqueName(name));
    state = next;
    unawaited(_persist());
  }

  /// 应用目标：多选模式下取勾选的照片，否则当前照片
  List<String> targets() {
    final images = ref.read(imagesProvider);
    final picked = images.selectedIds.toList();
    if (images.multiSelect && picked.isNotEmpty) return picked;
    final active = images.activeId;
    return active == null ? const [] : [active];
  }

  /// 把预设写到指定照片（默认当前 / 所选），返回实际应用张数
  int apply(AdjustPreset preset, [List<String>? ids]) {
    final list = ids ?? targets();
    if (list.isEmpty) return 0;
    ref.read(adjustProvider.notifier).applyToImages(list, preset.values);
    return list.length;
  }

  /// 应用到全局：所有未开启单独调节的照片一起变化
  void applyToAll(AdjustPreset preset) {
    ref.read(adjustProvider.notifier).applyToGlobal(preset.values);
  }
}
