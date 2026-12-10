// 文件系统薄封装。
//
// V2 的目标平台都能直接用 dart:io，所以只有这一层，不做平台分支。
// 删除分两条路：永久删除走这里，进系统回收站走 bridge.deletePath（仅桌面）。

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// 目录里的一项
class DirEntry {
  const DirEntry({required this.name, required this.path, required this.isDir});

  final String name;
  final String path;
  final bool isDir;
}

/* ------------------------------------------------------------------ 路径 */

String joinPath(String a, String b) => p.join(a, b);

String baseName(String path) => p.basename(path);

String dirName(String path) => p.dirname(path);

String extName(String path) => p.extension(path);

/// 去掉扩展名的文件名：`IMG_001.jpg` → `IMG_001`
String stemName(String path) => p.basenameWithoutExtension(path);

/// 目标路径已存在时追加 ` (2)`、` (3)`……直到不冲突。
///
/// 用于导出 / 解压 / 导入这类「不覆盖用户已有文件」的场景。
String uniquePath(String desired) {
  if (!File(desired).existsSync() && !Directory(desired).existsSync()) {
    return desired;
  }
  final dir = p.dirname(desired);
  final ext = p.extension(desired);
  final stem = p.basenameWithoutExtension(desired);
  for (var i = 2; i < 1000; i++) {
    final candidate = p.join(dir, '$stem ($i)$ext');
    if (!File(candidate).existsSync() && !Directory(candidate).existsSync()) {
      return candidate;
    }
  }
  return p.join(dir, '$stem-${DateTime.now().millisecondsSinceEpoch}$ext');
}

/* ------------------------------------------------------------------ 查询 */

Future<bool> pathExists(String path) async =>
    await File(path).exists() || await Directory(path).exists();

Future<bool> isDirectory(String path) => Directory(path).exists();

Future<int> fileSize(String path) async => (await File(path).length());

Future<DateTime?> modifiedAt(String path) async {
  try {
    return (await FileStat.stat(path)).modified;
  } catch (_) {
    return null;
  }
}

/// 列目录；目录不存在返回空列表（调用方不必先判断存在）
Future<List<DirEntry>> listDir(String path) async {
  final dir = Directory(path);
  if (!await dir.exists()) return const [];
  final out = <DirEntry>[];
  await for (final entity in dir.list(followLinks: false)) {
    out.add(
      DirEntry(
        name: p.basename(entity.path),
        path: entity.path,
        isDir: entity is Directory,
      ),
    );
  }
  return out;
}

/* ------------------------------------------------------------------ 读写 */

Future<void> ensureDir(String path) => Directory(path).create(recursive: true);

Future<Uint8List> readBytes(String path) => File(path).readAsBytes();

Future<void> writeBytes(String path, List<int> bytes) async {
  final file = File(path);
  await file.parent.create(recursive: true);
  await file.writeAsBytes(bytes, flush: true);
}

Future<String> readText(String path) => File(path).readAsString();

Future<void> writeText(String path, String text) async {
  final file = File(path);
  await file.parent.create(recursive: true);
  await file.writeAsString(text, flush: true);
}

/// 流式读大文件（导出 / 分享前不必整块进内存）
Stream<List<int>> openRead(String path) => File(path).openRead();

/// 流式写大文件：调用方负责 close
IOSink openWrite(String path) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  return file.openWrite();
}

/* ------------------------------------------------------------------ 复制 / 移动 */

Future<void> copyFile(String from, String to) async {
  await File(to).parent.create(recursive: true);
  await File(from).copy(to);
}

/// 递归复制整个目录。[to] 不存在时会创建，已存在则并入。
Future<void> copyDir(String from, String to) async {
  final src = Directory(from);
  if (!await src.exists()) return;
  await ensureDir(to);
  await for (final entity in src.list(followLinks: false)) {
    final target = p.join(to, p.basename(entity.path));
    if (entity is Directory) {
      await copyDir(entity.path, target);
    } else if (entity is File) {
      await copyFile(entity.path, target);
    }
  }
}

/// 移动文件或目录。
///
/// 跨磁盘 / 跨卷时 rename 会失败，此时退化成「复制 + 删除」。
Future<void> movePath(String from, String to) async {
  final isDir = await Directory(from).exists();
  try {
    if (isDir) {
      await Directory(from).rename(to);
    } else {
      await File(to).parent.create(recursive: true);
      await File(from).rename(to);
    }
    return;
  } on FileSystemException {
    // 落到下面的复制路径
  }
  if (isDir) {
    await copyDir(from, to);
    await Directory(from).delete(recursive: true);
  } else {
    await copyFile(from, to);
    await File(from).delete();
  }
}

/* ------------------------------------------------------------------ 删除 */

/// 永久删除（文件或目录），不存在时静默返回。
Future<void> removePath(String path) async {
  final dir = Directory(path);
  if (await dir.exists()) {
    await dir.delete(recursive: true);
    return;
  }
  final file = File(path);
  if (await file.exists()) await file.delete();
}

/// 临时目录（导出 / 解压的中转站）
Future<String> createTempDir(String prefix) async {
  final dir = await Directory.systemTemp.createTemp(prefix);
  return dir.path;
}
