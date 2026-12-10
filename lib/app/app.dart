// 应用外壳的根：主题、语言、缩放都从设置里读，改设置即时生效。
//
// 主题 id 为 auto 时按系统明暗解析成 light / dark（V1 也是这么做的：auto 不是
// 一套独立配色，只是跟随系统）。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n/i18n.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/scale.dart';
import '../core/theme/tokens.dart';
import '../state/ctx_menu_store.dart';
import '../state/settings_store.dart';
import '../ui/overlays/ctx_menu_host.dart';
import '../ui/overlays/toast_host.dart';
import 'shell.dart';

class AlbumarkApp extends ConsumerStatefulWidget {
  const AlbumarkApp({super.key});

  @override
  ConsumerState<AlbumarkApp> createState() => _AlbumarkAppState();
}

class _AlbumarkAppState extends ConsumerState<AlbumarkApp>
    with WidgetsBindingObserver {
  late Brightness _platformBrightness;

  @override
  void initState() {
    super.initState();
    _platformBrightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    final next = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    if (next != _platformBrightness) setState(() => _platformBrightness = next);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final themeId = settings.theme == AppThemeId.auto
        ? (_platformBrightness == Brightness.dark
              ? AppThemeId.dark
              : AppThemeId.light)
        : settings.theme;

    // 语言与缩放放在 MaterialApp.builder 里（包住 Navigator）：这样弹窗、浮层菜单
    // 这些压在 Navigator 上的路由同样能读到 uiZoom 与当前语言
    return MaterialApp(
      title: 'Albumark V2',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(
        id: themeId,
        uiZoom: settings.uiZoom,
        fontFamily: settings.fontFamily,
      ),
      locale: settings.locale.locale,
      supportedLocales: [for (final l in AppLocale.values) l.locale],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => I18nScope(
        locale: settings.locale,
        child: UiScale(
          zoom: settings.uiZoom,
          child: _Overlays(child: child ?? const SizedBox.shrink()),
        ),
      ),
      home: const AppShell(),
    );
  }
}

/// 压在 Navigator 之上的全局覆盖层：提示与右键菜单（对应 V1 的 Teleport to body）
class _Overlays extends ConsumerWidget {
  const _Overlays({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      NotificationListener<ScrollNotification>(
        // 页面滚动时收起右键菜单（V1 监听 wheel / resize 的等效处理）
        onNotification: (_) {
          ref.read(ctxMenuProvider.notifier).close();
          return false;
        },
        child: Stack(
          children: [
            Positioned.fill(child: child),
            const ToastHost(),
            const CtxMenuHost(),
          ],
        ),
      );
}
