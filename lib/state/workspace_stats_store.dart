// 工作区的附属数据：项目体积、目录体积、卡片首图与背景照片墙。
//
// 对应 V1 的 workspace.ts 里 refreshStats / refreshWall 那一段。单独拆一个 store
// 是因为这些都是「不阻塞项目扫描」的装饰性数据：它们按需异步补齐，补齐过程中
// 界面照常可用，不该让项目列表本身反复重建。

import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/bridge.dart' as bridge;
import '../core/models/image.dart';
import '../core/models/settings.dart';
import '../core/storage/paths.dart';
import 'providers.dart';
import 'settings_store.dart';
import 'workspace_store.dart';

/// 卡片首图 / 照片墙缩略图的长边（px）
const int cardThumbEdge = 480;

/// 照片墙最少凑几张、最多凑几张
const int wallMin = 8;
const int wallMax = 24;

class WorkspaceStatsState {
  const WorkspaceStatsState({
    this.projectSizes = const {},
    this.dirSizes = const {},
    this.projectThumbs = const {},
    this.wallPhotos = const [],
  });

  /// 项目 id → 字节数；null = 统计中
  final Map<String, int?> projectSizes;

  /// 目录路径 → 字节数；null = 统计中
  final Map<String, int?> dirSizes;

  /// 项目 id → 首图缩略图
  final Map<String, Uint8List> projectThumbs;

  /// 照片墙用的缩略图（背景「照片墙」动效）
  final List<Uint8List> wallPhotos;

  WorkspaceStatsState copyWith({
    Map<String, int?>? projectSizes,
    Map<String, int?>? dirSizes,
    Map<String, Uint8List>? projectThumbs,
    List<Uint8List>? wallPhotos,
  }) => WorkspaceStatsState(
    projectSizes: projectSizes ?? this.projectSizes,
    dirSizes: dirSizes ?? this.dirSizes,
    projectThumbs: projectThumbs ?? this.projectThumbs,
    wallPhotos: wallPhotos ?? this.wallPhotos,
  );
}

final workspaceStatsProvider =
    NotifierProvider<WorkspaceStatsStore, WorkspaceStatsState>(
      WorkspaceStatsStore.new,
    );

class WorkspaceStatsStore extends Notifier<WorkspaceStatsState> {
  final Random _random = Random();

  /// 同一时间只认最后一次调用
  int _statsSeq = 0;
  int _wallSeq = 0;
  String _wallStamp = '';

  /// 已按「路径 + 数量 + 首图」统计过的记录：项目集合没变就不重复扫盘
  final Map<String, String> _projectSizeStamp = {};
  final Map<String, String> _dirSizeStamp = {};
  final Map<String, String> _thumbStamp = {};

  @override
  WorkspaceStatsState build() => const WorkspaceStatsState();

  String _projectStamp(ProjectMeta p) =>
      '${p.path}|${p.count}|${p.coverStoredAs ?? p.coverSourcePath ?? ''}';

  /// 项目首图的磁盘路径：copy 取项目 images/ 内的文件，link 取源文件
  String? _coverPathOf(ProjectMeta meta) {
    if (meta.coverStoredAs != null) {
      return p.join(meta.path, imagesDirName, meta.coverStoredAs!);
    }
    return meta.coverSourcePath;
  }

  String? _refPath(ProjectMeta meta, PrjImageRef r) {
    if (r.storedAs != null) {
      return p.join(meta.path, imagesDirName, r.storedAs!);
    }
    return r.sourcePath;
  }

  Future<Uint8List?> _thumbOf(String path) async {
    try {
      return await bridge.cover(path, cardThumbEdge);
    } catch (_) {
      // 照片不可读（失联链接）：卡片回落到纯色底
      return null;
    }
  }

  void _setProjectSize(String id, int bytes) =>
      state = state.copyWith(projectSizes: {...state.projectSizes, id: bytes});

  void _setDirSize(String path, int bytes) =>
      state = state.copyWith(dirSizes: {...state.dirSizes, path: bytes});

  void _setProjectThumb(String id, Uint8List bytes) => state = state.copyWith(
    projectThumbs: {...state.projectThumbs, id: bytes},
  );

  /// 刷新工作区统计：当前目录各项目体积、全部工作目录体积、卡片首图与照片墙。
  ///
  /// 开关关闭时直接清空且不再碰磁盘；项目集合或任一项目的照片数变了才重抽照片墙。
  Future<void> refresh({bool force = false}) async {
    if (ref.read(appPathsProvider).root == null) return;
    final seq = ++_statsSeq;
    final settings = ref.read(settingsProvider);
    final workspace = ref.read(workspaceProvider);
    final projects = workspace.projects;
    final dirs = workspace.dirs;

    // 清掉已不存在的项目 / 目录记录（改名、移除后旧路径的统计没有归属）
    final ids = {for (final p in projects) p.id};
    final dirPaths = {for (final d in dirs) d.path};
    state = state.copyWith(
      projectSizes: {
        for (final e in state.projectSizes.entries)
          if (ids.contains(e.key)) e.key: e.value,
      },
      projectThumbs: {
        for (final e in state.projectThumbs.entries)
          if (ids.contains(e.key)) e.key: e.value,
      },
      dirSizes: {
        for (final e in state.dirSizes.entries)
          if (dirPaths.contains(e.key)) e.key: e.value,
      },
    );
    _projectSizeStamp.removeWhere((k, _) => !ids.contains(k));
    _thumbStamp.removeWhere((k, _) => !ids.contains(k));
    _dirSizeStamp.removeWhere((k, _) => !dirPaths.contains(k));

    if (!settings.showFileSizes) {
      state = state.copyWith(projectSizes: const {}, dirSizes: const {});
      _projectSizeStamp.clear();
      _dirSizeStamp.clear();
    } else {
      await _refreshSizes(projects, dirs, seq, force);
      if (seq != _statsSeq) return;
    }

    if (settings.projectCardStyle == ProjectCardStyle.thumbnail) {
      await _refreshThumbs(projects, seq, force);
      if (seq != _statsSeq) return;
    }

    // 照片墙：纯净卡片样式下没有首图缩略图，也要走
    final wantWall =
        settings.bgPreset == WorkspaceBgPreset.canvas &&
        settings.bgCanvasEffect == WorkspaceBgEffect.photos;
    if (!wantWall) return;
    await _refreshWall(projects);
  }

  Future<void> _refreshSizes(
    List<ProjectMeta> projects,
    List<WorkDirMeta> dirs,
    int seq,
    bool force,
  ) async {
    // 未统计过的项目先占位，界面显示「统计中」而不是空白
    final seeded = {...state.projectSizes};
    for (final p in projects) {
      seeded.putIfAbsent(p.id, () => null);
    }
    final seededDirs = {...state.dirSizes};
    for (final d in dirs) {
      seededDirs.putIfAbsent(d.path, () => null);
    }
    state = state.copyWith(projectSizes: seeded, dirSizes: seededDirs);

    final pool = [
      for (final p in projects)
        if (force ||
            _projectSizeStamp[p.id] != _projectStamp(p) ||
            !state.projectSizes.containsKey(p.id))
          p,
    ];
    var cursor = 0;
    Future<void> worker() async {
      while (cursor < pool.length) {
        final p = pool[cursor++];
        try {
          final r = await bridge.statFolder(p.path);
          if (seq != _statsSeq) return;
          _setProjectSize(p.id, r.bytes);
          _projectSizeStamp[p.id] = _projectStamp(p);
        } catch (_) {
          if (seq != _statsSeq) return;
          _setProjectSize(p.id, 0);
        }
      }
    }

    await Future.wait([worker(), worker(), worker()]);
    if (seq != _statsSeq) return;

    // 工作目录体积：全部目录并发 2（当前目录的项目已在上一步热缓存，仍是整树统计）
    final dPool = [
      for (final d in dirs)
        if (force ||
            _dirSizeStamp[d.path] != '${d.path}|${d.projects ?? 0}' ||
            !state.dirSizes.containsKey(d.path))
          d,
    ];
    cursor = 0;
    Future<void> dWorker() async {
      while (cursor < dPool.length) {
        final d = dPool[cursor++];
        try {
          final r = await bridge.statFolder(d.path);
          if (seq != _statsSeq) return;
          _setDirSize(d.path, r.bytes);
          _dirSizeStamp[d.path] = '${d.path}|${d.projects ?? 0}';
        } catch (_) {
          if (seq != _statsSeq) return;
          _setDirSize(d.path, 0);
        }
      }
    }

    await Future.wait([dWorker(), dWorker()]);
  }

  Future<void> _refreshThumbs(
    List<ProjectMeta> projects,
    int seq,
    bool force,
  ) async {
    final pool = [
      for (final p in projects)
        if (force ||
            _thumbStamp[p.id] != _projectStamp(p) ||
            !state.projectThumbs.containsKey(p.id))
          p,
    ];
    var cursor = 0;
    Future<void> worker() async {
      while (cursor < pool.length) {
        final p = pool[cursor++];
        final path = _coverPathOf(p);
        if (path == null) continue;
        final bytes = await _thumbOf(path);
        if (seq != _statsSeq) return;
        if (bytes == null) continue;
        _setProjectThumb(p.id, bytes);
        _thumbStamp[p.id] = _projectStamp(p);
      }
    }

    await Future.wait([worker(), worker()]);
  }

  List<T> _shuffled<T>(List<T> list) {
    final out = [...list];
    for (var i = out.length - 1; i > 0; i--) {
      final j = _random.nextInt(i + 1);
      final tmp = out[i];
      out[i] = out[j];
      out[j] = tmp;
    }
    return out;
  }

  /// 照片墙：从工作项目的照片里随机抽样。
  ///
  /// 不再只用首图：每个工作项目各随机抽一张，项目太少时再从各项目其余照片里补，
  /// 凑够 [wallMin] 张（总数不超过 [wallMax]）。整批抽完、缩略图全部就绪后才一次性
  /// 发布：逐张发布会让背景条带反复重建，随机刷新时画面就会闪烁、滚动位置也跟着跳。
  Future<void> _refreshWall(List<ProjectMeta> projects) async {
    final seq = ++_wallSeq;
    final stamp = [for (final p in projects) '${p.id}|${p.count}'].join(',');
    if (stamp == _wallStamp && state.wallPhotos.isNotEmpty) return;
    _wallStamp = stamp;

    // 各项目洗牌后的候选队列：首图也可能被抽到，但不总是它
    final pools = _shuffled([
      for (final p in projects)
        (
          p: p,
          refs: _shuffled([
            for (final r in p.photoRefs)
              if (r.storedAs != null || r.sourcePath != null) r,
          ]),
        ),
    ]);
    final picks = <({ProjectMeta p, PrjImageRef? r})>[];
    final withRefs = [
      for (final x in pools)
        if (x.refs.isNotEmpty) x,
    ];
    // 第一轮：每个项目一张
    for (final x in withRefs) {
      picks.add((p: x.p, r: x.refs.removeLast()));
    }
    // 不足 wallMin 张：各项目轮流再补
    var guard = 0;
    while (picks.length < wallMin &&
        withRefs.any((x) => x.refs.isNotEmpty) &&
        guard++ < 200) {
      for (final x in withRefs) {
        if (picks.length >= wallMin) break;
        if (x.refs.isEmpty) continue;
        picks.add((p: x.p, r: x.refs.removeLast()));
      }
    }
    // 一个项目都没有完整清单（导入后尚未重扫）：退回首图
    if (withRefs.isEmpty) {
      for (final p in projects) {
        picks.add((p: p, r: null));
      }
    }

    final out = <Uint8List>[];
    for (final pick in picks.take(wallMax)) {
      final path = pick.r != null
          ? _refPath(pick.p, pick.r!)
          : _coverPathOf(pick.p);
      if (path == null) continue;
      final bytes = await _thumbOf(path);
      if (seq != _wallSeq) return;
      if (bytes != null) out.add(bytes);
    }
    if (seq != _wallSeq) return;
    state = state.copyWith(wallPhotos: List.unmodifiable(out));
  }
}
