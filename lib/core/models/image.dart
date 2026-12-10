// 照片与项目清单的数据模型。
//
// 字段名与 V1 落盘格式（albumark.json / workdir.json）完全一致，V1 的项目可以
// 直接被 V2 打开。V1 的 ImageItem 带一个内存 Blob，V2 侧照片一律对应磁盘上的
// 真实文件（复制模式在项目 images/ 内，链接模式在源路径），因此这里用 path
// 取代 blob——渲染、导出都从文件流式读取，不把整张照片驻留内存。

import 'dart:typed_data';

/// EXIF 摘要：只取水印令牌用得到的字段
class ExifSummary {
  const ExifSummary({
    this.make,
    this.model,
    this.lens,
    this.fNumber,
    this.exposureTime,
    this.iso,
    this.focalLength,
    this.focalLength35,
    this.dateTime,
    this.artist,
  });

  final String? make;
  final String? model;
  final String? lens;
  final double? fNumber;
  final double? exposureTime;
  final int? iso;
  final double? focalLength;

  /// 35mm 等效焦距（mm）：相机直写、机身画幅表或焦平面尺寸换算
  final double? focalLength35;
  final String? dateTime;
  final String? artist;

  factory ExifSummary.fromJson(Map<String, Object?> json) => ExifSummary(
    make: json['make'] as String?,
    model: json['model'] as String?,
    lens: json['lens'] as String?,
    fNumber: (json['fNumber'] as num?)?.toDouble(),
    exposureTime: (json['exposureTime'] as num?)?.toDouble(),
    iso: (json['iso'] as num?)?.toInt(),
    focalLength: (json['focalLength'] as num?)?.toDouble(),
    focalLength35: (json['focalLength35'] as num?)?.toDouble(),
    dateTime: json['dateTime'] as String?,
    artist: json['artist'] as String?,
  );

  Map<String, Object?> toJson() => {
    if (make != null) 'make': make,
    if (model != null) 'model': model,
    if (lens != null) 'lens': lens,
    if (fNumber != null) 'fNumber': fNumber,
    if (exposureTime != null) 'exposureTime': exposureTime,
    if (iso != null) 'iso': iso,
    if (focalLength != null) 'focalLength': focalLength,
    if (focalLength35 != null) 'focalLength35': focalLength35,
    if (dateTime != null) 'dateTime': dateTime,
    if (artist != null) 'artist': artist,
  };

  bool get isEmpty =>
      make == null &&
      model == null &&
      lens == null &&
      fNumber == null &&
      exposureTime == null &&
      iso == null &&
      focalLength == null &&
      focalLength35 == null &&
      dateTime == null &&
      artist == null;
}

/// 入库方式：copy 复制原文件 / link 链接源文件路径
enum ImportMode {
  copy('copy'),
  link('link');

  const ImportMode(this.value);
  final String value;

  static ImportMode? parse(String? raw) {
    for (final m in ImportMode.values) {
      if (m.value == raw) return m;
    }
    return null;
  }
}

/// 图库里的单张照片
class ImageItem {
  const ImageItem({
    required this.id,
    required this.name,
    required this.baseName,
    required this.path,
    required this.width,
    required this.height,
    this.exif,
    this.sourcePath,
    this.storedAs,
    this.kind,
    this.code,
    this.missing = false,
    this.thumb,
  });

  final String id;

  /// 原始文件名（含扩展名）
  final String name;

  /// 去掉最后一个扩展名
  final String baseName;

  /// 实际可读的文件绝对路径（复制模式 = 项目 images/ 内文件；链接模式 = 源文件）
  final String path;

  final int width;
  final int height;
  final ExifSummary? exif;

  /// 工作项目链接模式：源文件路径（仅桌面端）
  final String? sourcePath;

  /// 工作项目复制模式：项目 images/ 内的存储文件名
  final String? storedAs;

  final ImportMode? kind;

  /// 内容识别码（SHA-256 前 32 位），重定位源文件时校对用
  final String? code;

  /// 源文件路径无法读取，需要用户重新定位
  final bool missing;

  /// 图库缩略图（240px 长边）的 JPEG 字节；导入后异步生成，不写盘
  final Uint8List? thumb;

  ImageItem copyWith({
    String? id,
    String? name,
    String? baseName,
    String? path,
    int? width,
    int? height,
    ExifSummary? exif,
    String? sourcePath,
    String? storedAs,
    ImportMode? kind,
    String? code,
    bool? missing,
    Uint8List? thumb,
  }) => ImageItem(
    id: id ?? this.id,
    name: name ?? this.name,
    baseName: baseName ?? this.baseName,
    path: path ?? this.path,
    width: width ?? this.width,
    height: height ?? this.height,
    exif: exif ?? this.exif,
    sourcePath: sourcePath ?? this.sourcePath,
    storedAs: storedAs ?? this.storedAs,
    kind: kind ?? this.kind,
    code: code ?? this.code,
    missing: missing ?? this.missing,
    thumb: thumb ?? this.thumb,
  );
}

/* ------------------------------------------------------------------ 项目 */

/// 项目清单里的照片引用
class PrjImageRef {
  const PrjImageRef({
    required this.id,
    required this.name,
    this.storedAs,
    this.sourcePath,
    required this.kind,
    required this.code,
  });

  final String id;
  final String name;

  /// copy：项目 images/ 内的文件名
  final String? storedAs;

  /// link：源文件绝对路径
  final String? sourcePath;
  final ImportMode kind;

  /// 内容识别码（SHA-256 前 32 位十六进制）
  final String code;

  factory PrjImageRef.fromJson(Map<String, Object?> json) => PrjImageRef(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    storedAs: json['storedAs'] as String?,
    sourcePath: json['sourcePath'] as String?,
    kind: ImportMode.parse(json['kind'] as String?) ?? ImportMode.copy,
    code: json['code'] as String? ?? '',
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    if (storedAs != null) 'storedAs': storedAs,
    if (sourcePath != null) 'sourcePath': sourcePath,
    'kind': kind.value,
    'code': code,
  };
}

/// albumark.json：项目清单
class ProjectManifest {
  const ProjectManifest({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.images,
    this.emoji,
    this.description,
  });

  final String id;
  final String name;
  final int createdAt;
  final List<PrjImageRef> images;

  /// 自定义 emoji 图标（可选，旧清单没有该字段）
  final String? emoji;

  /// 项目简介（可选）
  final String? description;

  factory ProjectManifest.fromJson(Map<String, Object?> json) =>
      ProjectManifest(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
        images: (json['images'] as List? ?? const [])
            .map(
              (e) => PrjImageRef.fromJson((e as Map).cast<String, Object?>()),
            )
            .toList(),
        emoji: json['emoji'] as String?,
        description: json['description'] as String?,
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt,
    'images': images.map((i) => i.toJson()).toList(),
    if (emoji != null) 'emoji': emoji,
    if (description != null) 'description': description,
  };

  ProjectManifest copyWith({
    String? id,
    String? name,
    int? createdAt,
    List<PrjImageRef>? images,
    String? emoji,
    String? description,
  }) => ProjectManifest(
    id: id ?? this.id,
    name: name ?? this.name,
    createdAt: createdAt ?? this.createdAt,
    images: images ?? this.images,
    emoji: emoji ?? this.emoji,
    description: description ?? this.description,
  );
}

/// 工作目录
class WorkDirMeta {
  const WorkDirMeta({
    required this.path,
    required this.name,
    this.projects,
    this.emoji,
  });

  final String path;
  final String name;

  /// 上次扫描时的工作项目数（未扫描过的目录没有该字段）
  final int? projects;

  /// 目录的自定义 emoji 图标（空 / 未设置时用默认文件夹图形）
  final String? emoji;

  factory WorkDirMeta.fromJson(Map<String, Object?> json) => WorkDirMeta(
    path: json['path'] as String? ?? '',
    name: json['name'] as String? ?? '',
    projects: (json['projects'] as num?)?.toInt(),
    emoji: json['emoji'] as String?,
  );

  Map<String, Object?> toJson() => {
    'path': path,
    'name': name,
    if (projects != null) 'projects': projects,
    if (emoji != null) 'emoji': emoji,
  };

  WorkDirMeta copyWith({
    String? path,
    String? name,
    int? projects,
    String? emoji,
  }) => WorkDirMeta(
    path: path ?? this.path,
    name: name ?? this.name,
    projects: projects ?? this.projects,
    emoji: emoji ?? this.emoji,
  );
}

/// 工作项目：工作目录下的一个子文件夹
class ProjectMeta {
  const ProjectMeta({
    required this.id,
    required this.name,
    required this.path,
    required this.createdAt,
    required this.count,
    this.emoji,
    this.description,
    this.coverStoredAs,
    this.coverSourcePath,
    this.photoRefs = const [],
  });

  final String id;
  final String name;
  final String path;
  final int createdAt;
  final int count;

  /// 项目的自定义 emoji 图标（存 albumark.json，随项目导出 / 导入）
  final String? emoji;

  /// 项目简介（存 albumark.json）
  final String? description;

  /// 扫描时带出的首张照片引用（缩略图卡片用，不写盘）
  final String? coverStoredAs;
  final String? coverSourcePath;

  /// 扫描时带出的全部照片引用（照片墙随机抽样用，不写盘）
  final List<PrjImageRef> photoRefs;

  factory ProjectMeta.fromJson(Map<String, Object?> json) => ProjectMeta(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    path: json['path'] as String? ?? '',
    createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
    count: (json['count'] as num?)?.toInt() ?? 0,
    emoji: json['emoji'] as String?,
    description: json['description'] as String?,
    coverStoredAs: json['coverStoredAs'] as String?,
    coverSourcePath: json['coverSourcePath'] as String?,
    photoRefs: (json['photoRefs'] as List? ?? const [])
        .map((e) => PrjImageRef.fromJson((e as Map).cast<String, Object?>()))
        .toList(),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'path': path,
    'createdAt': createdAt,
    'count': count,
    if (emoji != null) 'emoji': emoji,
    if (description != null) 'description': description,
    if (coverStoredAs != null) 'coverStoredAs': coverStoredAs,
    if (coverSourcePath != null) 'coverSourcePath': coverSourcePath,
    'photoRefs': photoRefs.map((r) => r.toJson()).toList(),
  };

  ProjectMeta copyWith({
    String? id,
    String? name,
    String? path,
    int? createdAt,
    int? count,
    String? emoji,
    String? description,
    String? coverStoredAs,
    String? coverSourcePath,
    List<PrjImageRef>? photoRefs,
  }) => ProjectMeta(
    id: id ?? this.id,
    name: name ?? this.name,
    path: path ?? this.path,
    createdAt: createdAt ?? this.createdAt,
    count: count ?? this.count,
    emoji: emoji ?? this.emoji,
    description: description ?? this.description,
    coverStoredAs: coverStoredAs ?? this.coverStoredAs,
    coverSourcePath: coverSourcePath ?? this.coverSourcePath,
    photoRefs: photoRefs ?? this.photoRefs,
  );
}

/// 失联照片的文件夹匹配候选：确认窗口里逐条展示并让用户勾选
class RelinkCandidate {
  const RelinkCandidate({
    required this.id,
    required this.name,
    required this.path,
    required this.codeOk,
  });

  final String id;

  /// 失联照片的原文件名（匹配依据）
  final String name;

  /// 文件夹里同名文件的路径；null = 没找到同名文件
  final String? path;

  /// 同名文件的内容识别码是否与原照片一致
  final bool codeOk;
}

/// workdir.json 的 v2 结构：多工作目录列表
class DirStoreFile {
  const DirStoreFile({this.version = 2, this.dirs = const [], this.current});

  final int version;
  final List<WorkDirMeta> dirs;
  final String? current;

  factory DirStoreFile.fromJson(Map<String, Object?> json) => DirStoreFile(
    version: (json['version'] as num?)?.toInt() ?? 2,
    dirs: (json['dirs'] as List? ?? const [])
        .map((e) => WorkDirMeta.fromJson((e as Map).cast<String, Object?>()))
        .toList(),
    current: json['current'] as String?,
  );

  Map<String, Object?> toJson() => {
    'version': version,
    'dirs': dirs.map((d) => d.toJson()).toList(),
    'current': current,
  };
}
