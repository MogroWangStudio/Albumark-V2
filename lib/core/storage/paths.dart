// 数据根与落盘布局。
//
// 布局与 V1 完全一致，V1 的数据目录可以直接被 V2 接管：
//
// ```text
// <数据根>/AlbumarkData/workdir.json          # 多工作目录记录（version 2）
// <工作目录>/<项目文件夹>/albumark.json        # 项目清单
// <工作目录>/<项目文件夹>/images/<id>.jpg|png  # 复制模式落盘的照片
// ```
//
// V1 把设置等放在浏览器的 localStorage，V2 没有 localStorage，改成数据根下的
// JSON 文件——文件名见 [JsonStore]。

import 'dart:io';

import '../bridge.dart' as bridge;

/// 数据子文件夹名
const String dataFolderName = 'AlbumarkData';

/// 多工作目录记录文件
const String dirFileName = 'workdir.json';

/// 项目清单文件名
const String manifestName = 'albumark.json';

/// 项目内照片文件夹名
const String imagesDirName = 'images';

/// 应用标识（系统应用数据目录下的子文件夹名，与 V1 的 bundle identifier 一致）
const String appIdentifier = 'com.mws.albumark';

/// 数据根与派生路径。
///
/// [root] 为 null 表示三个候选目录都取不到——此时所有需要落盘的功能都降级为
/// 「只在内存里」，界面照常可用，只是不持久化。
///
/// [appDataDir] 是系统应用数据目录：设置文件放在这里而不是数据根里。原因是
/// 数据根要由设置里的 `dataDir` 决定，而设置本身又要落盘——放在数据根里会
/// 成环。V1 把设置存在 localStorage（同样不在数据目录里），布局一致。
class AppPaths {
  const AppPaths({required this.root, required this.appDataDir});

  /// `<base>/AlbumarkData`，或 null
  final String? root;

  /// 系统应用数据目录（`<系统数据目录>/com.mws.albumark`），或 null
  final String? appDataDir;

  static Future<AppPaths> resolve({String? settingsDataDir}) async {
    final platform = await bridge.platformPaths();
    return AppPaths(
      root: await bridge.dataRoot(settingsDataDir: settingsDataDir),
      appDataDir: platform.appDataDir,
    );
  }

  bool get available => root != null;

  /// `workdir.json`
  String? get registryPath => root == null ? null : '$root/$dirFileName';

  /// 数据根下的某个 JSON 文件
  String? file(String name) => root == null ? null : '$root/$name';

  /// 系统应用数据目录下的某个 JSON 文件（设置用）
  String? appFile(String name) =>
      appDataDir == null ? null : '$appDataDir/$name';

  String projectManifest(String projectPath) => '$projectPath/$manifestName';

  String projectImagesDir(String projectPath) => '$projectPath/$imagesDirName';

  String storedImage(String projectPath, String storedAs) =>
      '$projectPath/$imagesDirName/$storedAs';
}

/// 目录 / 项目名合法化：去掉路径分隔符等文件系统不允许的字符，按 60 个
/// UTF-16 码元截断（与 V1 的 slice(0, 60) 对齐）
String sanitizeDirName(String raw) => bridge.sanitizeDirName(raw);

/// 平台是否为桌面端：桌面有可执行文件目录与系统回收站，移动端没有
bool get isDesktop =>
    Platform.isMacOS || Platform.isWindows || Platform.isLinux;

/// 移动端没有系统回收站，删除只能直接抹掉
bool get hasSystemTrash => isDesktop;
