// 模板库：对应 V1 的 src/stores/templates.ts。
//
// V1 存在 localStorage（albumark.templates.v3），V2 存在数据根下的 templates.json。
// V1 的 v1 / v2 旧键与「水印预设」旧键同样在 localStorage 里，V2 读不到，
// 所以这里没有迁移分支：模板库从「内置模板 + 空的自建列表」开始。

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/i18n/i18n.dart';
import '../core/id.dart';
import '../core/models/watermark.dart';
import '../core/storage/json_store.dart';
import 'providers.dart';
import 'toast_store.dart';
import 'watermark_store.dart';

/// 模板库的落盘文件（数据根下）
const String templatesFileName = 'templates.json';

/// 单个模板的体积上限（assets 以 dataUrl 内嵌）
const int templateSizeLimit = 4500000;

/// 模板文件夹：模板可以归到某个文件夹里分类，文件夹本身只有名字
class TemplateFolder {
  const TemplateFolder({required this.id, required this.name});

  final String id;
  final String name;

  factory TemplateFolder.fromJson(Map<String, Object?> json) => TemplateFolder(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
  );

  Map<String, Object?> toJson() => {'id': id, 'name': name};
}

/// 自建模板：比 [WatermarkTemplate] 多一个所属文件夹
class SavedTemplate {
  const SavedTemplate({
    required this.id,
    required this.name,
    required this.createdAt,
    this.updatedAt,
    this.folderId,
    this.author,
    this.description,
    this.thumbnail,
    this.layers = const [],
    this.assets = const [],
  });

  final String id;
  final String name;
  final int createdAt;
  final int? updatedAt;

  /// 所属文件夹；缺省 = 根目录
  final String? folderId;

  /// 署名 / 说明 / 自选封面：随模板保存，导出 zip 时一并带走
  final String? author;
  final String? description;
  final String? thumbnail;

  final List<WatermarkLayer> layers;
  final List<SerializedAsset> assets;

  /// 读档容错：署名 / 说明 / 封面只接受非空字符串，其余当作没填
  static String? _str(Object? raw) =>
      (raw is String && raw.isNotEmpty) ? raw : null;

  factory SavedTemplate.fromJson(Map<String, Object?> json) => SavedTemplate(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    createdAt:
        (json['createdAt'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch,
    updatedAt: (json['updatedAt'] as num?)?.toInt(),
    folderId: _str(json['folderId']),
    author: _str(json['author']),
    description: _str(json['description']),
    thumbnail: _str(json['thumbnail']),
    layers: [
      for (final e in (json['layers'] as List? ?? const []))
        WatermarkLayer.fromJson((e as Map).cast<String, Object?>()),
    ],
    assets: [
      for (final e in (json['assets'] as List? ?? const []))
        SerializedAsset.fromJson((e as Map).cast<String, Object?>()),
    ],
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt,
    if (updatedAt != null) 'updatedAt': updatedAt,
    if (folderId != null) 'folderId': folderId,
    if (author != null) 'author': author,
    if (description != null) 'description': description,
    if (thumbnail != null) 'thumbnail': thumbnail,
    'layers': [for (final l in layers) l.toJson()],
    'assets': [for (final a in assets) a.toJson()],
  };

  SavedTemplate copyWith({
    String? name,
    int? updatedAt,
    String? folderId,
    String? author,
    String? description,
    String? thumbnail,
    List<WatermarkLayer>? layers,
    List<SerializedAsset>? assets,
    bool clearFolderId = false,
    bool clearAuthor = false,
    bool clearDescription = false,
    bool clearThumbnail = false,
  }) => SavedTemplate(
    id: id,
    name: name ?? this.name,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    folderId: clearFolderId ? null : (folderId ?? this.folderId),
    author: clearAuthor ? null : (author ?? this.author),
    description: clearDescription ? null : (description ?? this.description),
    thumbnail: clearThumbnail ? null : (thumbnail ?? this.thumbnail),
    layers: layers ?? this.layers,
    assets: assets ?? this.assets,
  );
}

class TemplatesState {
  const TemplatesState({
    this.saved = const [],
    this.folders = const [],
    this.builtinFolder = const {},
  });

  final List<SavedTemplate> saved;
  final List<TemplateFolder> folders;

  /// 内置模板的归属文件夹（内置模板本身只读，只记它被放进了哪个文件夹）
  final Map<String, String> builtinFolder;

  TemplatesState copyWith({
    List<SavedTemplate>? saved,
    List<TemplateFolder>? folders,
    Map<String, String>? builtinFolder,
  }) => TemplatesState(
    saved: saved ?? this.saved,
    folders: folders ?? this.folders,
    builtinFolder: builtinFolder ?? this.builtinFolder,
  );
}

/// 内置模板：每次取用生成全新 id，避免跨图状态串扰。
List<WatermarkTemplate> builtinTemplates() {
  final signature = makeTextLayer(
    name: t('签名'),
    content: 'Albumark',
    anchor: AnchorPreset.bottomRight,
    offsetX: -40,
    offsetY: -40,
    scale: 3.6,
    shadow: const TextShadow(enabled: true, blur: 18, opacity: 55, x: 0, y: 8),
  );
  final tile = makeTextLayer(
    name: t('平铺文字'),
    content: 'Albumark',
    anchor: AnchorPreset.middleCenter,
    offsetX: 0,
    offsetY: 0,
    scale: 3,
    rotation: -30,
    opacity: 30,
    color: '#FFFFFF',
    shadow: const TextShadow(enabled: false, blur: 0, opacity: 0, x: 0, y: 0),
    tile: const TileOptions(enabled: true, gapX: 140, gapY: 110),
  );
  final exifBar = makeTextLayer(
    name: t('EXIF 参数条'),
    // 令牌键为英文，中文写法无法解析
    content: '{Model}　{Lens}\n{FocalLength}　{Aperture}　{Shutter}　{ISO}',
    anchor: AnchorPreset.bottomLeft,
    offsetX: 40,
    offsetY: -40,
    scale: 2.2,
    lineHeight: 1.6,
    letterSpacing: 2,
    align: TextAlign.left,
    shadow: const TextShadow(enabled: false, blur: 0, opacity: 0, x: 0, y: 0),
    background: const TextBackground(
      enabled: true,
      color: '#000000',
      opacity: 45,
      padding: 7,
      radius: 16,
    ),
  );
  final thinFrame = makeBorderLayer(
    name: t('细白边框'),
    top: 28,
    right: 28,
    bottom: 28,
    left: 28,
  );
  final galleryFrame = [
    makeBorderLayer(
      name: t('画框 · 内衬'),
      top: 44,
      right: 44,
      bottom: 44,
      left: 44,
      colorTop: '#F5F1E8',
      colorRight: '#F5F1E8',
      colorBottom: '#F5F1E8',
      colorLeft: '#F5F1E8',
    ),
    makeBorderLayer(
      name: t('画框 · 外沿'),
      top: 14,
      right: 14,
      bottom: 14,
      left: 14,
      colorTop: '#211D19',
      colorRight: '#211D19',
      colorBottom: '#211D19',
      colorLeft: '#211D19',
    ),
  ];
  // 背景水印模板：BG 层默认 source self（照片自身模糊填充），应用后到工作室
  // 可继续调外扩 / 画幅 / 模糊；背景层随模板 layers 一起迁移
  final blurCard = makeBackgroundLayer(
    name: t('虚化卡纸'),
    expand: 40,
    blur: 45,
    shadow: 30,
    radius: 10,
  );
  final ratioCard = makeBackgroundLayer(
    name: t('画幅卡纸'),
    ratio: '4:5',
    photoScale: 95,
    blur: 60,
    shadow: 20,
  );
  final cardSign = makeTextLayer(
    name: t('签名'),
    content: 'Albumark',
    anchor: AnchorPreset.bottomCenter,
    offsetX: 0,
    offsetY: 34,
    scale: 2.6,
  );

  return [
    WatermarkTemplate(
      id: 'builtin-signature',
      name: t('右下签名'),
      builtin: true,
      layers: [signature],
    ),
    WatermarkTemplate(
      id: 'builtin-tile',
      name: t('全图平铺'),
      builtin: true,
      layers: [tile],
    ),
    WatermarkTemplate(
      id: 'builtin-exif',
      name: t('EXIF 参数条'),
      builtin: true,
      layers: [exifBar],
    ),
    WatermarkTemplate(
      id: 'builtin-frame-thin',
      name: t('细白边框'),
      builtin: true,
      layers: [thinFrame],
    ),
    WatermarkTemplate(
      id: 'builtin-frame-gallery',
      name: t('画廊双框'),
      builtin: true,
      layers: galleryFrame,
    ),
    WatermarkTemplate(
      id: 'builtin-bg-blur-card',
      name: t('虚化卡纸'),
      builtin: true,
      layers: [blurCard, cardSign],
    ),
    WatermarkTemplate(
      id: 'builtin-bg-ratio-card',
      name: t('4:5 画幅卡纸'),
      builtin: true,
      layers: [ratioCard, cardSign],
    ),
  ];
}

WatermarkTemplate _toTemplate(SavedTemplate s) => WatermarkTemplate(
  id: s.id,
  name: s.name,
  createdAt: s.createdAt,
  updatedAt: s.updatedAt,
  author: s.author,
  description: s.description,
  thumbnail: s.thumbnail,
  layers: s.layers,
  assets: s.assets,
);

/// 全部模板：内置在前，自建在后（与文件夹内外的顺序一致）
List<WatermarkTemplate> _allOf(TemplatesState s) => [
  ...builtinTemplates(),
  ...s.saved.map(_toTemplate),
];

final templatesProvider = NotifierProvider<TemplatesStore, TemplatesState>(
  TemplatesStore.new,
);

/// 界面读的全部模板（含内置）
final allTemplatesProvider = Provider<List<WatermarkTemplate>>(
  (ref) => _allOf(ref.watch(templatesProvider)),
);

class TemplatesStore extends Notifier<TemplatesState> {
  /// 存档读回来之前用户已经动过模板库：读到的旧值不再覆盖
  bool _touched = false;

  @override
  TemplatesState build() {
    // build 返回之后才能写 state
    Future.microtask(_load);
    return const TemplatesState();
  }

  /* ---------- 落盘 ---------- */

  String? get _path => ref.read(appPathsProvider).file(templatesFileName);

  Future<void> _load() async {
    final json = await readJsonFile(_path);
    if (json == null || _touched) return;
    final saved = <SavedTemplate>[];
    for (final e in (json['templates'] as List? ?? const [])) {
      if (e is! Map) continue;
      try {
        final tpl = SavedTemplate.fromJson(e.cast<String, Object?>());
        if (tpl.id.isEmpty || tpl.name.isEmpty) continue;
        saved.add(tpl);
      } catch (_) {
        // 单个模板损坏不影响其余模板
      }
    }
    final folders = <TemplateFolder>[];
    for (final e in (json['folders'] as List? ?? const [])) {
      if (e is! Map) continue;
      final f = TemplateFolder.fromJson(e.cast<String, Object?>());
      if (f.id.isEmpty) continue;
      folders.add(f);
    }
    final builtinFolder = <String, String>{};
    final raw = json['builtinFolder'];
    if (raw is Map) {
      for (final e in raw.entries) {
        final v = e.value;
        if (v is String) builtinFolder['${e.key}'] = v;
      }
    }
    state = TemplatesState(
      saved: saved,
      folders: folders,
      builtinFolder: builtinFolder,
    );
  }

  Future<void> _persist() async {
    final ok = await writeJsonFile(_path, {
      'templates': [for (final t in state.saved) t.toJson()],
      'folders': [for (final f in state.folders) f.toJson()],
      'builtinFolder': state.builtinFolder,
    });
    if (!ok) {
      ref.read(toastProvider.notifier).error(t('模板过大，仅保存到本次会话'));
    }
  }

  void _set(TemplatesState next) {
    _touched = true;
    state = next;
    unawaited(_persist());
  }

  /* ---------- 文件夹 ---------- */

  /// 内置模板的 id 全部以 builtin- 开头：判断归属时不必重建整份内置清单
  static bool _isBuiltinId(String id) => id.startsWith('builtin-');

  /// 模板的所属文件夹（内置模板查 builtinFolder，自建模板查自身字段）
  String? folderOf(String id) {
    if (_isBuiltinId(id)) return state.builtinFolder[id];
    for (final s in state.saved) {
      if (s.id == id) return s.folderId;
    }
    return null;
  }

  /// 某个文件夹里的全部模板（内置在前，自建在后，与根目录一致）
  List<WatermarkTemplate> inFolder(String? folderId) => [
    for (final tpl in _allOf(state))
      if (folderOf(tpl.id) == folderId) tpl,
  ];

  String createFolder(String rawName) {
    final trimmed = rawName.trim();
    final folder = TemplateFolder(
      id: uid(),
      name: trimmed.isEmpty ? t('未命名文件夹') : trimmed,
    );
    _set(state.copyWith(folders: [...state.folders, folder]));
    return folder.id;
  }

  void renameFolder(String id, String rawName) {
    final name = rawName.trim();
    if (name.isEmpty) return;
    _set(
      state.copyWith(
        folders: [
          for (final f in state.folders)
            if (f.id == id) TemplateFolder(id: f.id, name: name) else f,
        ],
      ),
    );
  }

  /// 删文件夹：里面的模板回到根目录，不连带删除模板本身
  void removeFolder(String id) {
    _set(
      state.copyWith(
        folders: [
          for (final f in state.folders)
            if (f.id != id) f,
        ],
        saved: [
          for (final s in state.saved)
            if (s.folderId == id) s.copyWith(clearFolderId: true) else s,
        ],
        builtinFolder: {
          for (final e in state.builtinFolder.entries)
            if (e.value != id) e.key: e.value,
        },
      ),
    );
  }

  /// 批量归类：内置模板只记归属（不改只读数据），自建模板写自身字段
  void moveToFolder(List<String> ids, String? folderId) {
    final set = ids.toSet();
    final builtinFolder = {...state.builtinFolder};
    for (final id in set) {
      if (!_isBuiltinId(id)) continue;
      if (folderId != null) {
        builtinFolder[id] = folderId;
      } else {
        builtinFolder.remove(id);
      }
    }
    _set(
      state.copyWith(
        builtinFolder: builtinFolder,
        saved: [
          for (final s in state.saved)
            if (!set.contains(s.id))
              s
            else if (folderId != null)
              s.copyWith(folderId: folderId)
            else
              s.copyWith(clearFolderId: true),
        ],
      ),
    );
  }

  /* ---------- 模板 ---------- */

  /// 序列化体积超限（含序列化抛错）时返回 true，调用方放弃保存
  static bool _overLimit(Object? data) {
    try {
      return jsonEncode(data).length > templateSizeLimit;
    } catch (_) {
      return true;
    }
  }

  WatermarkTemplate? get(String id) {
    for (final tpl in _allOf(state)) {
      if (tpl.id == id) return tpl;
    }
    return null;
  }

  /// 当前编辑内容存为新模板，返回新模板 id（失败返回 null）
  String? save(String name) {
    final data = ref.read(watermarkProvider.notifier).serialize();
    final trimmed = name.trim();
    final tpl = SavedTemplate(
      id: uid(),
      name: trimmed.isEmpty ? t('未命名模板') : trimmed,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      layers: data.layers,
      assets: data.assets,
    );
    if (_overLimit(tpl.toJson())) return null;
    _set(state.copyWith(saved: [tpl, ...state.saved]));
    return tpl.id;
  }

  /// 把编辑器当前内容写回自建模板；内置模板不可覆盖
  bool update(String id) {
    final i = state.saved.indexWhere((x) => x.id == id);
    if (i < 0) return false;
    final data = ref.read(watermarkProvider.notifier).serialize();
    final next = state.saved[i].copyWith(
      layers: data.layers,
      assets: data.assets,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    if (_overLimit(next.toJson())) return false;
    _set(state.copyWith(saved: _replaced(i, next)));
    return true;
  }

  /// 编辑模板信息：名称 / 署名 / 说明 / 卡片封面一次写回（内置模板不可改）。
  /// 封面为 null 即恢复为按图层自动生成；连同封面一起超限时返回 false
  bool setInfo(
    String id, {
    required String name,
    required String author,
    required String description,
    String? thumbnail,
  }) {
    final i = state.saved.indexWhere((x) => x.id == id);
    if (i < 0) return false;
    final cur = state.saved[i];
    final trimmedName = name.trim();
    final trimmedAuthor = author.trim();
    final trimmedDescription = description.trim();
    // 没填的署名 / 说明不落盘（空串不如不存），封面为 null 即恢复自动生成
    final next = cur.copyWith(
      name: trimmedName.isEmpty ? cur.name : trimmedName,
      author: trimmedAuthor.isEmpty ? null : trimmedAuthor,
      description: trimmedDescription.isEmpty ? null : trimmedDescription,
      thumbnail: thumbnail,
      clearAuthor: trimmedAuthor.isEmpty,
      clearDescription: trimmedDescription.isEmpty,
      clearThumbnail: thumbnail == null,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    if (_overLimit(next.toJson())) return false;
    _set(state.copyWith(saved: _replaced(i, next)));
    return true;
  }

  /// 复制任意模板（含内置）为新的自建模板，返回新 id；署名 / 说明 / 封面一并带走
  String? duplicate(String id) {
    final src = get(id);
    if (src == null) return null;
    final tpl = SavedTemplate(
      id: uid(),
      name: t('{0} 副本', [src.name]),
      createdAt: DateTime.now().millisecondsSinceEpoch,
      author: src.author,
      description: src.description,
      thumbnail: src.thumbnail,
      layers: src.layers,
      assets: src.assets,
    );
    if (_overLimit(tpl.toJson())) return null;
    _set(state.copyWith(saved: [tpl, ...state.saved]));
    return tpl.id;
  }

  /// 名称去重：导入 / 复制时避免列表出现两条同名模板
  String uniqueName(String raw) {
    final trimmed = raw.trim();
    final base = trimmed.isEmpty ? t('未命名模板') : trimmed;
    final all = _allOf(state);
    if (!all.any((tpl) => tpl.name == base)) return base;
    var i = 2;
    while (all.any((tpl) => tpl.name == '$base $i')) {
      i++;
    }
    return '$base $i';
  }

  /// 从水印模板 zip 导入的模板：写入自建模板库（重新生成 id，重名自动追加序号）
  String? importTemplate(WatermarkTemplate tpl) {
    // 素材 id 全局共用一张表：导入时重映射，避免两个模板 zip 携带同一 id
    // 但内容不同时互相顶掉图片
    final idMap = <String, String>{for (final a in tpl.assets) a.id: uid()};
    final layers = [
      for (final l in tpl.layers)
        switch (l) {
          ImageLayer layer => layer.copyWith(
            assetId: idMap[layer.assetId] ?? layer.assetId,
          ),
          BackgroundLayer layer
              when layer.source == BgSource.custom && layer.assetId != null =>
            layer.copyWith(assetId: idMap[layer.assetId!] ?? layer.assetId),
          _ => l,
        },
    ];
    final assets = [
      for (final a in tpl.assets)
        SerializedAsset(
          id: idMap[a.id] ?? a.id,
          name: a.name,
          dataUrl: a.dataUrl,
          aspect: a.aspect,
        ),
    ];
    final data = SavedTemplate(
      id: uid(),
      name: uniqueName(tpl.name),
      createdAt: DateTime.now().millisecondsSinceEpoch,
      author: tpl.author,
      description: tpl.description,
      thumbnail: tpl.thumbnail,
      layers: layers,
      assets: assets,
    );
    if (_overLimit(data.toJson())) return null;
    _set(state.copyWith(saved: [data, ...state.saved]));
    return data.id;
  }

  void remove(String id) {
    _set(
      state.copyWith(
        saved: [
          for (final s in state.saved)
            if (s.id != id) s,
        ],
      ),
    );
  }

  void apply(String id) {
    final tpl = get(id);
    if (tpl == null) return;
    ref
        .read(watermarkProvider.notifier)
        .applySerialized(tpl.layers, tpl.assets);
  }

  List<SavedTemplate> _replaced(int i, SavedTemplate next) => [
    for (var k = 0; k < state.saved.length; k++) k == i ? next : state.saved[k],
  ];
}
