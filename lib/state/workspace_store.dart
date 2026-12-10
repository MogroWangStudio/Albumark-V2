// 工作区：工作目录 → 工作项目 → 照片，对应 V1 的 src/stores/workspace.ts。
//
// 落盘布局与 V1 完全一致（见 core/storage/paths.dart），V1 的数据目录可以直接
// 被 V2 接管：workdir.json 记工作目录列表，每个项目文件夹内一份 albumark.json。
// 与 V1 的差别只有一处：V1 的条目带内存 Blob，V2 一律对应磁盘上的真实文件。

import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemException;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge.dart' as bridge;
import '../core/fs.dart' as fs;
import '../core/i18n/i18n.dart';
import '../core/id.dart';
import '../core/models/image.dart';
import '../core/platform.dart' as platform;
import '../core/storage/json_store.dart';
import '../core/storage/paths.dart';
import 'images_store.dart';
import 'providers.dart';
import 'toast_store.dart';

/// 工作区的两级页面：目录列表页 / 项目列表页。
/// 安卓返回键按此逐级回退，项目页是最后一级。
enum WorkspaceSubPage { dirs, projects }

class WorkspaceState {
  const WorkspaceState({
    this.dirs = const [],
    this.dir,
    this.projects = const [],
    this.current,
    this.manifest,
    this.importMode = ImportMode.copy,
    this.loading = false,
    this.subPage = WorkspaceSubPage.dirs,
  });

  /// 已记录的全部工作目录
  final List<WorkDirMeta> dirs;

  /// 当前工作目录
  final WorkDirMeta? dir;

  /// 当前工作目录下的全部工作项目
  final List<ProjectMeta> projects;

  /// 当前打开的工作项目
  final ProjectMeta? current;

  /// 当前项目的清单（照片引用）
  final ProjectManifest? manifest;

  /// 导入方式：复制 / 链接，随导入方式记忆
  final ImportMode importMode;

  final bool loading;
  final WorkspaceSubPage subPage;

  bool get inProject => current != null;

  WorkspaceState copyWith({
    List<WorkDirMeta>? dirs,
    WorkDirMeta? dir,
    bool clearDir = false,
    List<ProjectMeta>? projects,
    ProjectMeta? current,
    bool clearCurrent = false,
    ProjectManifest? manifest,
    bool clearManifest = false,
    ImportMode? importMode,
    bool? loading,
    WorkspaceSubPage? subPage,
  }) => WorkspaceState(
    dirs: dirs ?? this.dirs,
    dir: clearDir ? null : (dir ?? this.dir),
    projects: projects ?? this.projects,
    current: clearCurrent ? null : (current ?? this.current),
    manifest: clearManifest ? null : (manifest ?? this.manifest),
    importMode: importMode ?? this.importMode,
    loading: loading ?? this.loading,
    subPage: subPage ?? this.subPage,
  );
}

final workspaceProvider = NotifierProvider<WorkspaceStore, WorkspaceState>(
  WorkspaceStore.new,
);

class WorkspaceStore extends Notifier<WorkspaceState> {
  DebouncedSaver? _manifestSaver;

  /// 渐进填充的会话序号：切换 / 关闭项目后旧后台任务作废
  int _hydrateSeq = 0;

  /// 同一张照片的读取只跑一次：后台补齐队列与「切图按需读取」可能同时命中同一张
  final Map<String, Future<ImageItem>> _inflight = {};

  @override
  WorkspaceState build() {
    _manifestSaver = DebouncedSaver(
      _writeManifest,
      const Duration(milliseconds: 400),
    );
    ref.onDispose(() => _manifestSaver?.cancel());
    return const WorkspaceState();
  }

  AppPaths get _paths => ref.read(appPathsProvider);

  /// 数据根取不到时（三个候选目录都不可用）降级为「只在内存里」
  bool get _available => _paths.root != null;

  ToastStore get _toast => ref.read(toastProvider.notifier);

  ImagesStore get _images => ref.read(imagesProvider.notifier);

  void gotoSubPage(WorkspaceSubPage page) =>
      state = state.copyWith(subPage: page);

  void setImportMode(ImportMode mode) =>
      state = state.copyWith(importMode: mode);

  /* ------------------------------------------------------------------ 工作目录记录 */

  Future<void> _persistDirs() async {
    final path = _paths.registryPath;
    if (path == null) return;
    await writeJsonFile(
      path,
      DirStoreFile(dirs: state.dirs, current: state.dir?.path).toJson(),
    );
  }

  /// 读取目录记录，兼容 v1 的单目录对象格式
  Future<DirStoreFile> _loadDirStore() async {
    final raw = await readJsonFile(_paths.registryPath);
    if (raw == null) return const DirStoreFile();
    final list = raw['dirs'];
    if (list is List) {
      final dirs = <WorkDirMeta>[];
      for (final e in list) {
        if (e is! Map) continue;
        final json = e.cast<String, Object?>();
        if ((json['path'] as String? ?? '').isEmpty) continue;
        dirs.add(WorkDirMeta.fromJson(json));
      }
      return DirStoreFile(dirs: dirs, current: raw['current'] as String?);
    }
    final path = raw['path'] as String?;
    if (path != null && path.isNotEmpty) {
      return DirStoreFile(
        dirs: [
          WorkDirMeta(
            path: path,
            name: raw['name'] as String? ?? fs.baseName(path),
          ),
        ],
        current: path,
      );
    }
    return const DirStoreFile();
  }

  /// 启动时恢复目录列表与上次使用的目录，并扫描其中的项目。
  Future<void> init() async {
    if (!_available) return;
    final store = await _loadDirStore();
    WorkDirMeta? current;
    if (store.current != null) {
      for (final d in store.dirs) {
        if (d.path == store.current) {
          current = d;
          break;
        }
      }
    }
    state = state.copyWith(
      dirs: store.dirs,
      dir: current,
      clearDir: current == null,
      projects: const [],
    );
    if (current == null) return;
    // 上次使用过目录：直接落在工作项目页（常用路径优先，返回可看目录页）
    state = state.copyWith(subPage: WorkspaceSubPage.projects);
    await scanProjects();
  }

  /// 把一个目录加入列表并激活（已记录则只激活）；扫描其中的 Albumark 项目。
  Future<bool> adoptDir(String path) async {
    if (!await _readableDir(path)) {
      _toast.error(t('无法读取所选文件夹'));
      return false;
    }
    var meta = _findDir(path);
    if (meta == null) {
      meta = WorkDirMeta(path: path, name: fs.baseName(path));
      state = state.copyWith(dirs: [...state.dirs, meta]);
    }
    state = state.copyWith(dir: meta);
    await scanProjects();
    return true;
  }

  Future<bool> _readableDir(String path) async {
    try {
      if (!await fs.isDirectory(path)) return false;
      await fs.listDir(path);
      return true;
    } catch (_) {
      return false;
    }
  }

  WorkDirMeta? _findDir(String path) {
    for (final d in state.dirs) {
      if (d.path == path) return d;
    }
    return null;
  }

  /// 桌面端：选择一个文件夹加入工作目录列表。允许非空——会自动扫描其中的项目。
  Future<bool> addDir() async {
    if (!isDesktop) return false;
    final picked = await platform.pickDirectory(
      confirmLabel: t('选择工作目录（可以是已有项目的文件夹）'),
    );
    if (picked == null) return false;
    return adoptDir(picked);
  }

  /// 在数据根下新建（或发现）一个命名工作目录（安卓没有「任意文件夹」可选）。
  Future<bool> createDir(String rawName) async {
    final root = _paths.root;
    if (root == null) return false;
    final clean = sanitizeDirName(rawName);
    if (clean.isEmpty) {
      _toast.error(t('请输入有效的目录名称'));
      return false;
    }
    final path = fs.joinPath(root, clean);
    if (_findDir(path) != null) {
      _toast.error(t('已有同名工作目录'));
      return false;
    }
    await fs.ensureDir(fs.joinPath(path, imagesDirName));
    final meta = WorkDirMeta(path: path, name: clean);
    state = state.copyWith(dirs: [...state.dirs, meta], dir: meta);
    await scanProjects();
    return true;
  }

  /// 切换到某个已记录的工作目录并扫描其中的项目。
  Future<void> useDir(WorkDirMeta meta) async {
    state = state.copyWith(dir: meta);
    if (state.current != null) {
      await closeProject();
    } else {
      await scanProjects();
    }
    // 打开着项目时走的是 closeProject（其中的扫描走目录失联分支才会落盘）；
    // 这里补一次，保证「上次使用的目录」真的被记住
    await _persistDirs();
  }

  /// 移除工作目录记录（不删除磁盘上的文件）。
  Future<void> removeDir(WorkDirMeta meta) async {
    final dirs = [
      for (final d in state.dirs)
        if (d.path != meta.path) d,
    ];
    final wasCurrent = state.dir?.path == meta.path;
    state = state.copyWith(
      dirs: dirs,
      clearDir: wasCurrent,
      projects: wasCurrent ? const [] : null,
    );
    if (wasCurrent && dirs.isNotEmpty) await useDir(dirs.first);
    await _persistDirs();
  }

  /* ------------------------------------------------------------------ 项目扫描 */

  /// 扫描当前工作目录里的全部项目（含 albumark.json 的子文件夹）。
  Future<void> scanProjects() async {
    final dir = state.dir;
    if (!_available || dir == null) {
      state = state.copyWith(projects: const []);
      return;
    }
    final List<ProjectMeta> projects;
    try {
      projects = await scanDirProjects(dir.path);
    } catch (_) {
      // 当前目录失联（被移动 / 删除）：清掉记录，回空态
      state = state.copyWith(projects: const [], clearDir: true);
      await _persistDirs();
      return;
    }
    final count = projects.length;
    state = state.copyWith(
      projects: projects,
      dir: dir.copyWith(projects: count),
      dirs: [
        for (final d in state.dirs)
          if (d.path == dir.path) d.copyWith(projects: count) else d,
      ],
    );
    await _persistDirs();
  }

  /// 扫描一个目录下的有效项目（目录失联时抛错）。
  Future<List<ProjectMeta>> scanDirProjects(String dirPath) async {
    if (!await fs.isDirectory(dirPath)) {
      throw const FileSystemException('工作目录不可读');
    }
    final out = <ProjectMeta>[];
    for (final e in await fs.listDir(dirPath)) {
      if (!e.isDir || e.name.startsWith('.')) continue;
      final projectPath = fs.joinPath(dirPath, e.name);
      final raw = await readJsonFile(_paths.projectManifest(projectPath));
      if (raw == null || raw['images'] is! List) continue;
      final m = ProjectManifest.fromJson(raw);
      final valid = [
        for (final r in m.images)
          if (r.storedAs != null || r.sourcePath != null) r,
      ];
      out.add(
        ProjectMeta(
          id: m.id,
          name: m.name.isEmpty ? e.name : m.name,
          path: projectPath,
          createdAt: m.createdAt,
          count: m.images.length,
          emoji: m.emoji,
          description: m.description,
          coverStoredAs: valid.isEmpty ? null : valid.first.storedAs,
          coverSourcePath: valid.isEmpty ? null : valid.first.sourcePath,
          photoRefs: valid,
        ),
      );
    }
    out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  }

  /* ------------------------------------------------------------------ 改名 / 信息 */

  /// 改清单里的元数据字段：直接改原始 JSON，未知字段原样保留。
  Future<bool> _editManifest(
    String projectPath,
    void Function(Map<String, Object?> json) edit,
  ) async {
    final path = _paths.projectManifest(projectPath);
    final json = await readJsonFile(path);
    if (json == null) return false;
    edit(json);
    return writeJsonFile(path, json);
  }

  Future<bool> _renameOnDisk(String from, String clean) async {
    final nextPath = fs.joinPath(fs.dirName(from), clean);
    if (await fs.pathExists(nextPath)) {
      _toast.error(t('同名文件夹已存在，换一个名字'));
      return false;
    }
    try {
      await fs.movePath(from, nextPath);
      return true;
    } catch (_) {
      _toast.error(t('重命名失败，文件夹可能正被占用'));
      return false;
    }
  }

  /// 重命名工作项目：文件夹改名，清单内的名称同步更新。
  ///
  /// 项目 id 在 albumark.json 内、与文件夹名无关——水印等按 id 记录的数据不随
  /// 改名丢失；显示名优先取 manifest.name，因此两者都要改。
  Future<bool> renameProject(ProjectMeta meta, String raw) async {
    final clean = sanitizeDirName(raw);
    if (!_available || clean.isEmpty || clean == meta.name) return false;
    if (!await _renameOnDisk(meta.path, clean)) return false;
    // 清单的 name 写在新路径上：失败不致命（显示回落为文件夹名）
    await _editManifest(
      fs.joinPath(fs.dirName(meta.path), clean),
      (json) => json['name'] = clean,
    );
    await scanProjects();
    return true;
  }

  /// 重命名工作目录：磁盘改名 + workdir.json 记录同步。
  ///
  /// 启动按 path 精确匹配恢复目录，不同步更新记录会让目录在重启后失联。
  Future<bool> renameDir(WorkDirMeta meta, String raw) async {
    final clean = sanitizeDirName(raw);
    if (!_available || clean.isEmpty || clean == meta.name) return false;
    if (!await _renameOnDisk(meta.path, clean)) return false;
    final nextPath = fs.joinPath(fs.dirName(meta.path), clean);
    final renamed = meta.copyWith(path: nextPath, name: clean);
    state = state.copyWith(
      dirs: [
        for (final d in state.dirs)
          if (d.path == meta.path) renamed else d,
      ],
      dir: state.dir?.path == meta.path ? renamed : null,
    );
    if (state.dir?.path == nextPath) {
      // 当前目录下的项目 path 全部随目录变化：重扫拿新路径
      await scanProjects();
    } else {
      await _persistDirs();
    }
    return true;
  }

  /// 编辑信息：名字 / 简介 / emoji 一次写入（简介与 emoji 传空串表示清除）。
  Future<bool> updateProjectInfo(
    ProjectMeta meta, {
    String? name,
    String? description,
    String? emoji,
  }) async {
    if (!_available) return false;
    final clean = sanitizeDirName(name ?? meta.name);
    if (clean.isEmpty) return false;
    var path = meta.path;
    if (clean != meta.name) {
      if (!await _renameOnDisk(meta.path, clean)) return false;
      path = fs.joinPath(fs.dirName(meta.path), clean);
    }
    // 只读写一次清单，避免多次落盘
    await _editManifest(path, (json) {
      json['name'] = clean;
      final desc = description?.trim() ?? '';
      if (desc.isEmpty) {
        json.remove('description');
      } else {
        json['description'] = desc;
      }
      final emo = emoji?.trim() ?? '';
      if (emo.isEmpty) {
        json.remove('emoji');
      } else {
        json['emoji'] = emo;
      }
    });
    await scanProjects();
    return true;
  }

  /// 设置项目的 emoji 图标：写入项目清单（随项目导出 / 导入）
  Future<bool> setProjectEmoji(ProjectMeta meta, String emoji) async {
    if (!_available) return false;
    final path = _paths.projectManifest(meta.path);
    if (await readJsonFile(path) == null) {
      _toast.error(t('读取项目清单失败，无法设置图标'));
      return false;
    }
    final v = emoji.trim();
    await _editManifest(meta.path, (json) {
      if (v.isEmpty) {
        json.remove('emoji');
      } else {
        json['emoji'] = v;
      }
    });
    await scanProjects();
    return true;
  }

  /// 设置目录的 emoji 图标：写进 workdir.json 的目录记录
  Future<bool> setDirEmoji(WorkDirMeta meta, String emoji) async {
    if (!_available) return false;
    final v = emoji.trim();
    final patched = WorkDirMeta(
      path: meta.path,
      name: meta.name,
      projects: meta.projects,
      emoji: v.isEmpty ? null : v,
    );
    state = state.copyWith(
      dirs: [
        for (final d in state.dirs)
          if (d.path == meta.path) patched else d,
      ],
      dir: state.dir?.path == meta.path ? patched : null,
    );
    await _persistDirs();
    return true;
  }

  Future<bool> createProject(String name) async {
    final dir = state.dir;
    if (!_available || dir == null) return false;
    final clean = sanitizeDirName(name);
    final folder = clean.isEmpty ? '未命名项目' : clean;
    final path = fs.joinPath(dir.path, folder);
    if (await fs.pathExists(path)) {
      _toast.error(t('同名文件夹已存在，换一个名字'));
      return false;
    }
    await fs.ensureDir(fs.joinPath(path, imagesDirName));
    await writeJsonFile(
      _paths.projectManifest(path),
      ProjectManifest(
        id: uid(),
        name: folder,
        createdAt: DateTime.now().millisecondsSinceEpoch,
        images: const [],
      ).toJson(),
    );
    await scanProjects();
    return true;
  }

  /* ------------------------------------------------------------------ 导入项目 */

  /// 当前目录内唯一的项目文件夹名：重名自动追加 (2) / (3)…
  Future<String> _uniqueProjectDir(String display) async {
    final base = sanitizeDirName(display);
    final stem = base.isEmpty ? '导入的项目' : base;
    final dir = state.dir;
    if (dir == null) return stem;
    var name = stem;
    for (var i = 2; await fs.pathExists(fs.joinPath(dir.path, name)); i++) {
      name = '$stem ($i)';
    }
    return name;
  }

  ProjectManifest _parseManifest(String text) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      throw StateError(t('项目清单格式不正确'));
    }
    if (decoded is! Map || decoded['images'] is! List) {
      throw StateError(t('项目清单格式不正确'));
    }
    return ProjectManifest.fromJson(decoded.cast<String, Object?>());
  }

  /// 扫描结果里找刚导入的项目（按磁盘路径），找不到就按清单拼一个元信息
  ProjectMeta _findImported(String dest, ProjectManifest m, String dirName) {
    for (final p in state.projects) {
      if (p.path == dest) return p;
    }
    final first = m.images
        .where((r) => r.storedAs != null || r.sourcePath != null)
        .firstOrNull;
    return ProjectMeta(
      id: m.id,
      name: m.name.isEmpty ? dirName : m.name,
      path: dest,
      createdAt: m.createdAt,
      count: m.images.length,
      emoji: m.emoji,
      description: m.description,
      coverStoredAs: first?.storedAs,
      coverSourcePath: first?.sourcePath,
    );
  }

  /// 导入 ZIP 工作项目：探测清单 → 流式解压到当前工作目录 →
  /// 项目 id 重新生成（同一项目多次导入互不干扰），名称与创建时间保留。
  Future<ProjectMeta> importProjectZip(
    String zipPath,
    String fallbackName,
  ) async {
    final dir = state.dir;
    if (!_available || dir == null) throw StateError(t('尚未打开工作目录'));
    final probe = await bridge.probeZipManifest(zipPath);
    if (probe == null) {
      throw StateError(t('ZIP 里没有找到工作项目（缺少 albumark.json 清单）'));
    }
    final manifest = _parseManifest(probe.manifest);
    final next = manifest.copyWith(id: uid());
    final dirName = await _uniqueProjectDir(
      manifest.name.isEmpty ? fallbackName : manifest.name,
    );
    final dest = fs.joinPath(dir.path, dirName);
    final written = await bridge.unzipTo(
      zipPath: zipPath,
      dest: dest,
      prefix: probe.prefix,
      manifest: jsonEncode(next.toJson()),
    );
    if (written == 0) throw StateError(t('ZIP 里没有可导入的文件'));
    await scanProjects();
    return _findImported(dest, next, dirName);
  }

  /// 导入 ZIP（单项目 / 批量归档自动识别）：先按单项目结构探测，失败则按批量
  /// 结构（顶层多个项目文件夹，来自批量导出）逐个导入。
  Future<List<ProjectMeta>> importProjectsZip(
    String zipPath,
    String fallbackName,
  ) async {
    final dir = state.dir;
    if (!_available || dir == null) throw StateError(t('尚未打开工作目录'));
    try {
      return [await importProjectZip(zipPath, fallbackName)];
    } catch (singleErr) {
      // 单项目结构不成立：按批量归档再试一次
      final batch = await bridge.probeZipBatch(zipPath);
      if (batch.isEmpty) rethrow;
      final out = <ProjectMeta>[];
      for (var i = 0; i < batch.length; i++) {
        final probe = batch[i];
        final ProjectManifest manifest;
        try {
          manifest = _parseManifest(probe.manifest);
        } catch (_) {
          continue;
        }
        final next = manifest.copyWith(id: uid());
        final dirName = await _uniqueProjectDir(
          manifest.name.isEmpty ? '$fallbackName-${i + 1}' : manifest.name,
        );
        final dest = fs.joinPath(dir.path, dirName);
        await bridge.unzipTo(
          zipPath: zipPath,
          dest: dest,
          prefix: probe.prefix,
          manifest: jsonEncode(next.toJson()),
        );
        out.add(_findImported(dest, next, dirName));
      }
      if (out.isEmpty) throw StateError(t('ZIP 里的项目清单都格式不正确'));
      await scanProjects();
      return out;
    }
  }

  /// 导入文件夹工作项目（桌面）：校验清单 → 原样复制 → id 重新生成。
  Future<ProjectMeta> importProjectFolder(String srcDir) async {
    final dir = state.dir;
    if (!_available || dir == null) throw StateError(t('尚未打开工作目录'));
    final raw = await readJsonFile(_paths.projectManifest(srcDir));
    if (raw == null || raw['images'] is! List) {
      throw StateError(t('所选文件夹不是工作项目（缺少 albumark.json 清单）'));
    }
    final manifest = ProjectManifest.fromJson(raw).copyWith(id: uid());
    final dirName = await _uniqueProjectDir(
      manifest.name.isEmpty ? fs.baseName(srcDir) : manifest.name,
    );
    final dest = fs.joinPath(dir.path, dirName);
    await fs.copyDir(srcDir, dest);
    await writeJsonFile(_paths.projectManifest(dest), manifest.toJson());
    await scanProjects();
    return _findImported(dest, manifest, dirName);
  }

  /* ------------------------------------------------------------------ 打开 / 关闭 */

  ImageItem _itemOf(PrjImageRef r, String projectPath) => ImageItem(
    id: r.id,
    name: r.name,
    baseName: fs.stemName(r.name),
    path: r.storedAs != null
        ? _paths.storedImage(projectPath, r.storedAs!)
        : (r.sourcePath ?? ''),
    width: 0,
    height: 0,
    code: r.code,
    sourcePath: r.sourcePath,
    storedAs: r.storedAs,
    kind: r.kind,
  );

  Future<ImageItem> _hydrateItem(ImageItem item) {
    final running = _inflight[item.id];
    if (running != null) return running;
    final task = hydrateItem(
      item,
    ).whenComplete(() => _inflight.remove(item.id));
    _inflight[item.id] = task;
    return task;
  }

  /// 后台渐进补齐图片数据：首张（进入后的当前照片）优先，让编辑页立刻可看；
  /// 其余按受限并发处理。切换项目后旧任务作废，不再写 store。
  Future<void> _hydrateItems(List<PrjImageRef> refs, String projectPath) async {
    final seq = ++_hydrateSeq;
    if (refs.isEmpty) return;
    final first = await _hydrateItem(_itemOf(refs.first, projectPath));
    if (seq != _hydrateSeq) return;
    _images.patchItem(refs.first.id, (_) => first);

    final rest = refs.sublist(1);
    var cursor = 0;
    Future<void> worker() async {
      while (cursor < rest.length) {
        final r = rest[cursor++];
        final item = await _hydrateItem(_itemOf(r, projectPath));
        if (seq != _hydrateSeq) return;
        _images.patchItem(r.id, (_) => item);
      }
    }

    // 安卓并发压到 2：每张都要解码做缩略图，并发高了会和预览渲染抢 CPU，
    // 表现为切图 / 平移时整段卡住
    final parallel = isDesktop ? 3 : 2;
    await Future.wait([
      for (
        var i = 0;
        i < (parallel < rest.length ? parallel : rest.length);
        i++
      )
        worker(),
    ]);
  }

  /// 切到尚未装载的照片时按需读取：后台队列还没轮到它时，读这一张就能先渲染
  Future<void> ensureImageLoaded(String? id) async {
    final cur = state.current;
    if (id == null || cur == null) return;
    final item = _images.state.find(id);
    if (item == null || item.missing || item.width > 0 || item.thumb != null) {
      return;
    }
    final hydrated = await _hydrateItem(item);
    if (_images.state.find(id) == null) return;
    _images.patchItem(id, (_) => hydrated);
  }

  Future<void> openProject(ProjectMeta meta) async {
    if (!_available || state.loading) return;
    state = state.copyWith(loading: true);
    try {
      final raw = await readJsonFile(_paths.projectManifest(meta.path));
      if (raw == null || raw['images'] is! List) {
        _toast.error(t('这个文件夹不是有效的 Albumark 项目'));
        return;
      }
      final manifest = ProjectManifest.fromJson(raw);
      // 占位条目先进入项目，尺寸 / EXIF / 缩略图转后台渐进补齐
      _images.setItems([
        for (final r in manifest.images) _itemOf(r, meta.path),
      ]);
      state = state.copyWith(manifest: manifest, current: meta);
      // 补齐转后台，不阻塞进入项目
      unawaited(_hydrateItems(manifest.images, meta.path));
    } on FileSystemException catch (e) {
      // 慢存储上读文件可能偶发失败：给出提示而不是静默失败，让用户能重试
      _toast.error(t('打开项目失败：{0}', [e.message]));
    } catch (_) {
      _toast.error(t('打开项目失败：{0}', [t('文件读取异常，请重试')]));
    } finally {
      state = state.copyWith(loading: false);
    }
  }

  /// 关闭当前项目。
  ///
  /// 清单必须在这里落盘：防抖保存有 400ms 窗口，刚导入照片就点「工作区」退出时
  /// 定时器会被取消而记录从此丢失——照片文件还在 images/ 里，但重新打开项目
  /// 就看不到它们了。
  Future<void> closeProject() async {
    _hydrateSeq++;
    _manifestSaver?.cancel();
    final cur = state.current;
    final manifest = state.manifest;
    if (_available && manifest != null && cur != null) {
      // 写盘失败不阻塞关闭，否则用户会被困在当前项目里
      await writeJsonFile(_paths.projectManifest(cur.path), manifest.toJson());
    }
    state = state.copyWith(clearCurrent: true, clearManifest: true);
    _images.clear();
    await scanProjects();
  }

  /// 删除项目：桌面移入系统回收站（可找回）；安卓无系统回收站，直接删除
  /// （确认框已警示不可撤销）。返回是否真的删掉了。
  Future<bool> removeProject(ProjectMeta meta) async {
    if (!_available) return false;
    if (state.current?.path == meta.path) await closeProject();
    try {
      await bridge.deletePath(meta.path, useTrash: hasSystemTrash);
    } catch (_) {
      _toast.error(t('无法移入回收站，项目保持原样'));
      await scanProjects();
      return false;
    }
    await scanProjects();
    return true;
  }

  /* ------------------------------------------------------------------ 批量：复制 / 移动 / 删除 */

  /// 整目录搬移：同盘走 rename（原子），跨盘降级为整树复制后删除源。
  Future<String?> _moveDir(String from, String to) async {
    if (from == to) return to;
    if (await fs.pathExists(to)) return null;
    try {
      await fs.movePath(from, to);
      return to;
    } catch (_) {
      _toast.error(t('移动失败,目标位置可能不可写'));
      return null;
    }
  }

  /// 批量复制项目为当前目录内的副本：整树复制 + 清单重生成 id
  Future<int> copyProjects(List<ProjectMeta> metas) async {
    final dir = state.dir;
    if (!_available || dir == null) return 0;
    var done = 0;
    for (final meta in metas) {
      final dest = fs.joinPath(
        dir.path,
        await _uniqueProjectDir('${meta.name} 副本'),
      );
      try {
        await fs.copyDir(meta.path, dest);
        await _editManifest(dest, (json) => json['id'] = uid());
        done++;
      } catch (_) {
        _toast.error(t('复制「{0}」失败,已跳过', [meta.name]));
      }
    }
    if (done > 0) await scanProjects();
    return done;
  }

  /// 批量移动项目到另一个工作目录：搬移后两端目录重新扫描
  Future<int> moveProjects(List<ProjectMeta> metas, WorkDirMeta target) async {
    final dir = state.dir;
    if (!_available || dir == null || target.path == dir.path) return 0;
    var done = 0;
    for (final meta in metas) {
      final dest = fs.joinPath(target.path, meta.name);
      if (await _moveDir(meta.path, dest) != null) done++;
    }
    if (done == 0) return 0;
    final cur = state.current;
    if (cur != null && metas.any((m) => m.path == cur.path)) {
      await closeProject();
    } else {
      await scanProjects();
    }
    // 目标目录的项目数刷新（非当前目录，轻量统计一次）
    int? count;
    try {
      count = (await scanDirProjects(target.path)).length;
    } catch (_) {
      // 目标目录读不到：保留旧的项目数
    }
    if (count != null) {
      state = state.copyWith(
        dirs: [
          for (final d in state.dirs)
            if (d.path == target.path) d.copyWith(projects: count) else d,
        ],
      );
      await _persistDirs();
    }
    return done;
  }

  /// 批量删除项目：桌面移入回收站 / 安卓直接删除（调用方负责二次确认）
  Future<int> removeProjects(List<ProjectMeta> metas) async {
    if (!_available) return 0;
    var done = 0;
    for (final meta in metas) {
      if (state.current?.path == meta.path) await closeProject();
      try {
        await bridge.deletePath(meta.path, useTrash: hasSystemTrash);
        done++;
      } catch (_) {
        _toast.error(t('删除「{0}」失败,已跳过', [meta.name]));
      }
    }
    if (done > 0) await scanProjects();
    return done;
  }

  /// 批量复制目录整树到目标父目录（目标位置由 UI 层选定）
  Future<int> copyDirs(List<WorkDirMeta> metas, String parentPath) async {
    if (!_available) return 0;
    var done = 0;
    for (final meta in metas) {
      final dest = fs.joinPath(parentPath, meta.name);
      if (await fs.pathExists(dest)) {
        _toast.error(t('「{0}」在目标位置已存在,已跳过', [meta.name]));
        continue;
      }
      try {
        await fs.copyDir(meta.path, dest);
        done++;
      } catch (_) {
        _toast.error(t('复制「{0}」失败,已跳过', [meta.name]));
      }
    }
    return done;
  }

  /// 批量搬移目录：磁盘移动 + workdir.json 记录同步（正在使用中的目录跟随）
  Future<int> moveDirs(List<WorkDirMeta> metas, String parentPath) async {
    if (!_available) return 0;
    var done = 0;
    final moved = <({String from, String to})>[];
    for (final meta in metas) {
      final dest = fs.joinPath(parentPath, meta.name);
      if (await fs.pathExists(dest)) {
        _toast.error(t('「{0}」在目标位置已存在,已跳过', [meta.name]));
        continue;
      }
      final to = await _moveDir(meta.path, dest);
      if (to != null) {
        moved.add((from: meta.path, to: to));
        done++;
      }
    }
    if (moved.isEmpty) return done;
    WorkDirMeta? patch(WorkDirMeta d) {
      for (final m in moved) {
        if (m.from == d.path) return d.copyWith(path: m.to);
      }
      return null;
    }

    final dirs = [for (final d in state.dirs) patch(d) ?? d];
    final cur = state.dir;
    state = state.copyWith(
      dirs: dirs,
      dir: cur == null ? null : (patch(cur) ?? cur),
    );
    await _persistDirs();
    return done;
  }

  /// 批量移除目录记录（不删磁盘文件，语义与单个「移除记录」一致）
  void removeDirs(List<WorkDirMeta> metas) {
    final paths = {for (final m in metas) m.path};
    final dirs = [
      for (final d in state.dirs)
        if (!paths.contains(d.path)) d,
    ];
    final wasCurrent = state.dir != null && paths.contains(state.dir!.path);
    state = state.copyWith(
      dirs: dirs,
      clearDir: wasCurrent,
      projects: wasCurrent ? const [] : null,
      subPage: wasCurrent ? WorkspaceSubPage.dirs : null,
    );
    _persistDirs();
  }

  /* ------------------------------------------------------------------ 照片进出项目 */

  void _scheduleSave() {
    if (!_available || state.manifest == null || state.current == null) return;
    _manifestSaver?.schedule();
  }

  Future<void> _writeManifest() async {
    final manifest = state.manifest;
    final cur = state.current;
    if (manifest == null || cur == null) return;
    await writeJsonFile(_paths.projectManifest(cur.path), manifest.toJson());
  }

  /// 立即写出防抖中的清单：安卓返回退出、切后台前调用，防止窗口期内被杀丢数据
  Future<void> flushSave() async => await _manifestSaver?.flush();

  /// 拖入 / 对话框选择的照片（带绝对路径），复制或链接按 mode 决定。
  Future<void> addFromPaths(List<String> paths, {ImportMode? mode}) async {
    final cur = state.current;
    final manifest = state.manifest;
    if (cur == null || manifest == null || paths.isEmpty) return;

    final supported = <String>[];
    for (final path in paths) {
      if (await bridge.isImportableImage(fs.baseName(path))) {
        supported.add(path);
      }
    }
    final skipped = paths.length - supported.length;
    if (skipped > 0) {
      _toast.info(t('已跳过 {0} 个非 JPG/PNG 文件', [skipped]));
    }

    // 链接模式只在桌面成立：移动端拿到的路径来自 SAF，随时可能失效
    final link = (mode ?? state.importMode) == ImportMode.link && isDesktop;
    final refs = [...manifest.images];
    final added = <String>[];
    for (final path in supported) {
      try {
        final raw = await bridge.describeImage(path);
        final json = raw == 'null'
            ? null
            : jsonDecode(raw) as Map<String, Object?>;
        // 内容优先：扩展名写错（例如被改名的 PNG）也按真实格式落盘
        final format = json?['format'] as String?;
        if (format == null) {
          _toast.error(t('无法识别：{0}', [fs.baseName(path)]));
          continue;
        }
        final id = uid();
        final name = fs.baseName(path);
        final PrjImageRef ref;
        if (link) {
          ref = PrjImageRef(
            id: id,
            name: name,
            sourcePath: path,
            kind: ImportMode.link,
            code: await bridge.codeOfFile(path),
          );
        } else {
          final storedAs = '$id.$format';
          await fs.copyFile(path, _paths.storedImage(cur.path, storedAs));
          ref = PrjImageRef(
            id: id,
            name: name,
            storedAs: storedAs,
            kind: ImportMode.copy,
            code: await bridge.codeOfFile(path),
          );
        }
        refs.add(ref);
        _images.adopt(_itemOf(ref, cur.path));
        added.add(id);
      } catch (_) {
        _toast.error(t('无法读取：{0}', [path]));
      }
    }

    if (added.isEmpty) return;
    state = state.copyWith(manifest: manifest.copyWith(images: refs));
    _scheduleSave();
    // 尺寸 / EXIF / 缩略图转后台补齐，先让占位条目上屏
    unawaited(_images.processAdded(added));
  }

  /// 从项目移除图片：复制的源文件随平台删除（桌面进回收站 / 安卓直接删除），
  /// 清单记录删除。
  Future<void> removeImage(String id) async {
    _images.remove([id]);
    final manifest = state.manifest;
    if (manifest == null) return;
    final i = manifest.images.indexWhere((r) => r.id == id);
    if (i < 0) return;
    final ref = manifest.images[i];
    final next = [...manifest.images]..removeAt(i);
    state = state.copyWith(manifest: manifest.copyWith(images: next));
    final cur = state.current;
    if (ref.storedAs != null && cur != null && _available) {
      try {
        await bridge.deletePath(
          _paths.storedImage(cur.path, ref.storedAs!),
          useTrash: hasSystemTrash,
        );
      } catch (_) {
        // 文件删不掉只留孤儿文件，不影响清单一致性
      }
    }
    _scheduleSave();
  }

  /// 把一条引用重连到新文件：写入新路径与识别码、重建内存条目与缩略图。
  /// 单张 relink 与批量 relinkBatch 共用；识别码一致性由调用方负责。
  Future<void> _applyRelink(int index, String newPath, String code) async {
    final manifest = state.manifest;
    if (manifest == null) return;
    final ref = manifest.images[index];
    final nextRef = PrjImageRef(
      id: ref.id,
      name: ref.name,
      sourcePath: newPath,
      kind: ref.kind,
      code: code,
    );
    final next = [...manifest.images]..[index] = nextRef;
    state = state.copyWith(manifest: manifest.copyWith(images: next));
    final hydrated = await hydrateItem(
      ImageItem(
        id: ref.id,
        name: ref.name,
        baseName: fs.stemName(ref.name),
        path: newPath,
        width: 0,
        height: 0,
        code: code,
        sourcePath: newPath,
        kind: ref.kind,
      ),
    );
    _images.patchItem(ref.id, (_) => hydrated);
    _scheduleSave();
  }

  /// 重新定位失联的源文件：用识别码校对后再建立链接（仅桌面端）。
  Future<void> relink(String id, String newPath) async {
    final manifest = state.manifest;
    if (manifest == null || !isDesktop) return;
    final i = manifest.images.indexWhere((r) => r.id == id);
    if (i < 0) return;
    try {
      final code = await bridge.codeOfFile(newPath);
      if (code != manifest.images[i].code) {
        _toast.error(t('识别码不符：选择的不是原来的那张图'));
        return;
      }
      await _applyRelink(i, newPath, code);
      _toast.success(t('已重新链接到源文件'));
    } catch (_) {
      _toast.error(t('无法读取选择的文件'));
    }
  }

  /// 按文件名在所选文件夹里匹配失联照片并预校验识别码（仅扫第一层）。
  /// 同名即候选；识别码当场比对，确认窗口据此区分「相符 / 内容不符」。
  Future<List<RelinkCandidate>> matchMissing(String dirPath) async {
    final missing = [
      for (final item in _images.state.items)
        if (item.missing) item,
    ];
    if (missing.isEmpty || !isDesktop) return const [];
    final entries = await fs.listDir(dirPath);
    final files = [
      for (final e in entries)
        if (!e.isDir) e,
    ];
    final out = <RelinkCandidate>[];
    for (final m in missing) {
      fs.DirEntry? hit;
      for (final e in files) {
        if (e.name == m.name) {
          hit = e;
          break;
        }
      }
      if (hit == null) {
        out.add(
          RelinkCandidate(id: m.id, name: m.name, path: null, codeOk: false),
        );
        continue;
      }
      var codeOk = false;
      try {
        final code = m.code;
        codeOk =
            code != null &&
            code.isNotEmpty &&
            await bridge.codeOfFile(hit.path) == code;
      } catch (_) {
        // 读不到按内容不符处理
      }
      out.add(
        RelinkCandidate(id: m.id, name: m.name, path: hit.path, codeOk: codeOk),
      );
    }
    return out;
  }

  /// 批量重定位确认后的执行：force 项接受同名但内容有差异的文件，识别码随新内容
  /// 更新（此后失联重定位按新码校对）。结果按「成功（含强制数）/ 失败」合并汇报。
  Future<void> relinkBatch(
    List<({String id, String path, bool force})> list,
  ) async {
    if (state.manifest == null || !isDesktop) return;
    var ok = 0;
    var forced = 0;
    var failed = 0;
    for (final it in list) {
      final manifest = state.manifest;
      final i = manifest == null
          ? -1
          : manifest.images.indexWhere((r) => r.id == it.id);
      if (manifest == null || i < 0) {
        failed++;
        continue;
      }
      try {
        final code = await bridge.codeOfFile(it.path);
        final changed = code != manifest.images[i].code;
        if (changed && !it.force) {
          failed++;
          continue;
        }
        await _applyRelink(i, it.path, code);
        ok++;
        if (changed) forced++;
      } catch (_) {
        failed++;
      }
    }
    if (ok > 0) {
      _toast.success(
        forced > 0
            ? t('已重新链接 {0} 张（其中 {1} 张为同名但内容有差异的文件）', [ok, forced])
            : t('已重新链接 {0} 张源文件', [ok]),
      );
    }
    if (failed > 0) _toast.error(t('{0} 张未能重新链接', [failed]));
  }
}
