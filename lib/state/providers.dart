// 全局基础设施 provider：数据根等由 main 在启动时注入。

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/storage/paths.dart';

/// 数据根与派生路径。main 启动时 override 成解析出的真实值。
final appPathsProvider = Provider<AppPaths>(
  (ref) => const AppPaths(root: null, appDataDir: null),
);
