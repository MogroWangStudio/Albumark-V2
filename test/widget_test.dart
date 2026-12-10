// 冒烟测试：外壳能在没有原生内核的情况下启动并画出舞台。
//
// 真正的启动链路（initCore → 数据根 → 设置）依赖 Rust 动态库，测试环境里没有，
// 所以这里直接注入 provider 的初始值，只验证界面层。
//
// 重点断言「不是一片空白」：欢迎页的品牌标识、标题与主要动作都要真的画出来——
// V2 曾经因为外壳只返回一个空画布，启动后就是一个黑窗口。

import 'package:albumark/app/app.dart';
import 'package:albumark/app/shell.dart';
import 'package:albumark/core/i18n/i18n.dart';
import 'package:albumark/core/models/settings.dart';
import 'package:albumark/core/storage/paths.dart';
import 'package:albumark/state/providers.dart';
import 'package:albumark/state/settings_store.dart';
import 'package:albumark/ui/brand/logo.dart';
import 'package:albumark/ui/title_bar.dart';
import 'package:albumark/ui/workspace_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('外壳启动后显示标题栏与欢迎页', (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appPathsProvider.overrideWithValue(
            const AppPaths(root: null, appDataDir: null),
          ),
          settingsProvider.overrideWith(
            () => SettingsStore(const AppSettings(locale: AppLocale.zhCN)),
          ),
        ],
        child: const AlbumarkApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(AlbumarkApp), findsOneWidget);
    expect(find.byType(AppShell), findsOneWidget);
    expect(find.byType(AppTitleBar), findsOneWidget);
    expect(find.byType(WelcomeView), findsOneWidget);
    expect(find.byType(LogoMark), findsWidgets);
    expect(find.text('辑印 Albumark'), findsOneWidget);
    expect(find.text('新建工作目录'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
