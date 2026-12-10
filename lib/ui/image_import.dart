// 导入照片：选文件对话框 + 交给工作区落盘。
//
// 项目只接受 JPG / PNG（见 Rust 侧 is_importable_image）：对话框里先按扩展名
// 过滤，真正落盘前工作区还会按文件头再核一次格式。

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/i18n/i18n.dart';
import '../core/platform.dart' as platform;
import '../state/workspace_store.dart';

/// 文件对话框里允许选择的扩展名
const List<String> importableExtensions = ['jpg', 'jpeg', 'png'];

/// 选照片并导入当前项目（复制 / 链接按项目的导入方式）
Future<void> importImages(WidgetRef ref) async {
  final files = await platform.pickFiles(
    filters: [
      platform.PickFilter(label: 'JPG / PNG', extensions: importableExtensions),
    ],
    confirmLabel: t('导入照片'),
  );
  if (files.isEmpty) return;
  await ref.read(workspaceProvider.notifier).addFromPaths(files);
}
