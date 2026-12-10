// 设置 store：对应 V1 的 src/stores/settings.ts。
//
// 只负责「持有 + 夹取 + 落盘」；主题 / 语言 / 字体的生效由界面层监听 state 完成，
// 这样设置页改任何一项都走同一条路径。

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge.dart' as bridge;
import '../core/i18n/i18n.dart';
import '../core/models/settings.dart';
import '../core/storage/json_store.dart';
import '../core/storage/paths.dart';
import 'providers.dart';

/// 设置文件：放在系统应用数据目录，不在数据根里（见 [AppPaths] 的说明）
const String settingsFileName = 'settings.json';

final settingsProvider = NotifierProvider<SettingsStore, AppSettings>(
  SettingsStore.new,
);

class SettingsStore extends Notifier<AppSettings> {
  SettingsStore([this._seed]);

  final AppSettings? _seed;
  DebouncedSaver? _saver;

  @override
  AppSettings build() {
    final paths = ref.watch(appPathsProvider);
    _saver = DebouncedSaver(() async {
      await writeJsonFile(paths.appFile(settingsFileName), state.toJson());
    }, const Duration(milliseconds: 400));
    ref.onDispose(() => _saver?.cancel());
    final initial = _seed ?? const AppSettings(locale: AppLocale.zhCN);
    currentLocale.value = initial.locale;
    return initial;
  }

  /// 改设置：夹回范围后写入并防抖落盘
  void update(AppSettings Function(AppSettings current) patch) {
    final next = patch(state)._clampedForUi();
    if (next == state) return;
    state = next;
    currentLocale.value = next.locale;
    _saver?.schedule();
  }

  /// 立刻落盘（退出前 / 切数据目录前）
  Future<void> flush() async => await _saver?.flush();
}

extension on AppSettings {
  /// 界面写回前的兜底夹取（滑杆本身已经限幅，这里只防存档 / 迁移路径）
  AppSettings _clampedForUi() => copyWith(
    uiZoom: uiZoom.isFinite ? uiZoom : 1,
    minZoom: minZoom.isFinite ? minZoom.clamp(0.3, 1) : 1,
    defaultZoom: defaultZoom.clamp(30, 300),
    bootDuration: bootDuration.clamp(bootDurationMin, bootDurationMax),
    previewQualityValue: previewQualityValue.clamp(
      previewCustomMin,
      previewCustomMax,
    ),
  );
}

/// 启动第一步：先只为了拿 `dataDir` 而读一次设置文件，再据此解析数据根。
///
/// 设置文件不在数据根里，所以这个顺序不会成环。
Future<AppPaths> bootstrapPaths() async {
  final platform = await bridge.platformPaths();
  final probe = AppPaths(root: null, appDataDir: platform.appDataDir);
  final json = await readJsonFile(probe.appFile(settingsFileName));
  final dataDir = (json?['dataDir'] as String?)?.trim();
  return AppPaths.resolve(
    settingsDataDir: (dataDir == null || dataDir.isEmpty) ? null : dataDir,
  );
}

/// 启动时读设置：文件不存在时用默认值（语言按系统语言）
Future<AppSettings> loadSettings(
  AppPaths paths, {
  required AppLocale fallbackLocale,
  required bool defaultOobeDone,
}) async {
  final json = await readJsonFile(paths.appFile(settingsFileName));
  if (json == null) {
    return AppSettings(locale: fallbackLocale, oobeDone: defaultOobeDone);
  }
  return AppSettings.fromJson(
    json,
    fallbackLocale: fallbackLocale,
    defaultOobeDone: defaultOobeDone,
  );
}
