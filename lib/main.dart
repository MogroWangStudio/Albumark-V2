// 入口：先让 Rust 内核就绪，再解析数据根、读设置，最后把两者注入 widget 树。
//
// 顺序不能换：数据根由设置里的 dataDir 决定，而设置文件本身放在系统应用数据
// 目录（见 core/storage/paths.dart），所以先探一次设置文件拿到 dataDir，再解析
// 数据根，然后才完整读一遍设置。

import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'core/bridge.dart';
import 'core/i18n/i18n.dart';
import 'core/storage/paths.dart';
import 'state/providers.dart';
import 'state/settings_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    await initCore();
  } catch (e) {
    runApp(_CoreUnavailable(error: '$e'));
    return;
  }

  final paths = await bootstrapPaths();
  final settings = await loadSettings(
    paths,
    fallbackLocale: detectLocale(PlatformDispatcher.instance.locales),
    defaultOobeDone: !isDesktop,
  );

  runApp(
    ProviderScope(
      overrides: [
        appPathsProvider.overrideWithValue(paths),
        settingsProvider.overrideWith(() => SettingsStore(settings)),
      ],
      child: const AlbumarkApp(),
    ),
  );
}

/// 原生内核加载失败：只可能是构建产物缺失或架构不匹配，给一句看得懂的话
class _CoreUnavailable extends StatelessWidget {
  const _CoreUnavailable({required this.error});

  final String error;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: ColoredBox(
      color: const Color(0xFF000000),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            'Albumark 内核加载失败\n\n$error',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFFF0EDE8),
              fontSize: 13,
              height: 1.6,
            ),
          ),
        ),
      ),
    ),
  );
}
