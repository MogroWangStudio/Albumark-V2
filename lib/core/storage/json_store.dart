// 数据根下的 JSON 文件读写与防抖保存。
//
// V1 用 localStorage（容量小、且与数据目录无关），V2 换成数据根下的 JSON 文件：
// 容量不受限、备份数据目录即备份全部设置。各 store 的持久化 / 迁移逻辑各不
// 相同，这里只收敛读写与计时骨架。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 读 JSON：文件不存在或解析失败返回 null（调用方决定回落值）
Future<Map<String, Object?>?> readJsonFile(String? path) async {
  if (path == null) return null;
  try {
    final raw = await File(path).readAsString();
    if (raw.trim().isEmpty) return null;
    final decoded = jsonDecode(raw);
    return decoded is Map ? decoded.cast<String, Object?>() : null;
  } catch (_) {
    // 损坏数据按「没有存档」处理，不让界面崩在启动阶段
    return null;
  }
}

/// 写 JSON：返回是否成功（失败多为权限 / 空间不足，提示方式由调用方决定）
Future<bool> writeJsonFile(String? path, Object? value) async {
  if (path == null) return false;
  try {
    final file = File(path);
    await file.parent.create(recursive: true);
    // 先写临时文件再改名：中途被杀掉也不会留下半截 JSON
    final tmp = File('$path.tmp');
    await tmp.writeAsString(jsonEncode(value), flush: true);
    await tmp.rename(path);
    return true;
  } catch (_) {
    return false;
  }
}

/// 防抖保存器：schedule 重置计时器，ms 静默后执行 fn。
///
/// flush 只在有待执行任务时立即执行并返回 fn 的 Future（调用方可以 await
/// 保证落盘后再继续）；cancel 只取消待执行任务不执行 fn。
class DebouncedSaver {
  DebouncedSaver(this._fn, this._ms);

  final Future<void> Function() _fn;
  final Duration _ms;
  Timer? _timer;

  void schedule() {
    _timer?.cancel();
    _timer = Timer(_ms, () {
      _timer = null;
      unawaited(_fn());
    });
  }

  Future<void>? flush() {
    if (_timer == null) return null;
    _timer!.cancel();
    _timer = null;
    return _fn();
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }

  bool get pending => _timer != null;
}
