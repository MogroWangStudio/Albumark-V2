// 唯一 id：对应 V1 的 src/core/id.ts（crypto.randomUUID）。
//
// 图层 id、照片 id、项目 id 都用它；随机源用 Random.secure，三个目标平台上都可用。

import 'dart:math';

final Random _random = Random.secure();

/// UUID v4 形态的随机 id
String uid() {
  final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
  // 版本与变体位：与 UUID v4 一致，避免与别的系统对接时格式不符
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
