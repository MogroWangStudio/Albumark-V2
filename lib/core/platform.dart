// 平台能力：文件对话框、系统分享、在文件夹中显示。
//
// 对话框统一走 file_selector，分享走 share_plus。移动端没有「另存为」和
// 「在文件夹中显示」这两个概念：前者降级为「选一个文件夹 + 拼上文件名」，
// 后者降级为系统分享。
//
// 安卓上 file_selector 把 SAF 树解析成真实文件路径，所以返回的东西能直接喂给
// dart:io；解析不了的提供方会抛异常，调用方按「用户取消」处理即可。

import 'dart:io';
import 'dart:ui' show Rect;

import 'package:file_selector/file_selector.dart' as selector;
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import 'storage/paths.dart' show isDesktop;

/// 对话框里的一个类型分组
class PickFilter {
  const PickFilter({
    required this.label,
    this.extensions = const [],
    this.mimeTypes = const [],
  });

  final String label;
  final List<String> extensions;
  final List<String> mimeTypes;

  selector.XTypeGroup toGroup() => selector.XTypeGroup(
    label: label,
    extensions: extensions.isEmpty ? null : extensions,
    mimeTypes: mimeTypes.isEmpty ? null : mimeTypes,
  );
}

List<selector.XTypeGroup> _groups(List<PickFilter> filters) => [
  for (final f in filters) f.toGroup(),
];

/* ------------------------------------------------------------------ 对话框 */

/// 选一个文件夹；用户取消返回 null
Future<String?> pickDirectory({
  String? initialDirectory,
  String? confirmLabel,
}) => selector.getDirectoryPath(
  initialDirectory: initialDirectory,
  confirmButtonText: confirmLabel,
);

/// 选文件；用户取消返回空列表
Future<List<String>> pickFiles({
  List<PickFilter> filters = const [],
  bool multiple = true,
  String? initialDirectory,
  String? confirmLabel,
}) async {
  final groups = _groups(filters);
  if (multiple) {
    final files = await selector.openFiles(
      acceptedTypeGroups: groups,
      initialDirectory: initialDirectory,
      confirmButtonText: confirmLabel,
    );
    return [for (final f in files) f.path];
  }
  final file = await selector.openFile(
    acceptedTypeGroups: groups,
    initialDirectory: initialDirectory,
    confirmButtonText: confirmLabel,
  );
  return file == null ? const [] : [file.path];
}

/// 选一个保存位置，返回完整路径；用户取消返回 null。
///
/// 桌面端是系统的「另存为」对话框；移动端没有保存对话框，改成选文件夹。
Future<String?> pickSavePath({
  required String suggestedName,
  List<PickFilter> filters = const [],
  String? initialDirectory,
  String? confirmLabel,
}) async {
  final groups = _groups(filters);
  if (isDesktop) {
    final location = await selector.getSaveLocation(
      suggestedName: suggestedName,
      acceptedTypeGroups: groups,
      initialDirectory: initialDirectory,
      confirmButtonText: confirmLabel,
    );
    return location?.path;
  }
  final dir = await selector.getDirectoryPath(
    initialDirectory: initialDirectory,
  );
  if (dir == null) return null;
  return p.join(dir, suggestedName);
}

/* ------------------------------------------------------------------ 分享 */

/// 调起系统分享面板。[origin] 是分享按钮在屏幕上的位置（iPad / macOS 的气泡
/// 箭头需要它），传 null 时由插件取默认值。
Future<void> sharePaths(
  List<String> paths, {
  String? text,
  String? subject,
  Rect? origin,
}) async {
  if (paths.isEmpty) return;
  await SharePlus.instance.share(
    ShareParams(
      files: [for (final path in paths) XFile(path)],
      text: text,
      subject: subject,
      sharePositionOrigin: origin,
    ),
  );
}

/// 只分享一段文字 / 链接
Future<void> shareText(String text, {String? subject, Rect? origin}) async {
  await SharePlus.instance.share(
    ShareParams(text: text, subject: subject, sharePositionOrigin: origin),
  );
}

/* ------------------------------------------------------------------ 定位 */

/// 在系统文件管理器里显示这个文件 / 文件夹。
///
/// 只有桌面端有「显示」这个动作；移动端返回 false，调用方改用分享。
Future<bool> revealInFolder(String path) async {
  if (!isDesktop) return false;
  try {
    if (Platform.isMacOS) {
      // -R = 在访达里选中而不是直接打开
      await Process.run('open', ['-R', path]);
    } else if (Platform.isWindows) {
      await Process.run('explorer', ['/select,', path]);
    } else {
      await Process.run('xdg-open', [p.dirname(path)]);
    }
    return true;
  } catch (_) {
    return false;
  }
}

/// 用系统默认程序打开这个文件（图片看图器 / 浏览器等）
Future<bool> openWithSystemApp(String path) async {
  if (!isDesktop) return false;
  try {
    if (Platform.isMacOS) {
      await Process.run('open', [path]);
    } else if (Platform.isWindows) {
      await Process.run('cmd', ['/c', 'start', '', path]);
    } else {
      await Process.run('xdg-open', [path]);
    }
    return true;
  } catch (_) {
    return false;
  }
}
