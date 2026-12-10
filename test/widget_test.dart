// 冒烟测试：外壳能在没有原生内核的情况下启动并画出舞台。
//
// 真正的启动链路（initCore → 数据根 → 设置）依赖 Rust 动态库，测试环境里没有，
// 所以这里直接注入 provider 的初始值，只验证界面层。
//
// 重点断言「不是一片空白」：欢迎页与项目页都要真的画出内容——V2 曾经因为外壳
// 只返回一个空画布，启动后就是一个黑窗口。

import 'package:albumark/app/app.dart';
import 'package:albumark/app/shell.dart';
import 'package:albumark/core/i18n/i18n.dart';
import 'package:albumark/core/models/image.dart';
import 'package:albumark/core/models/settings.dart';
import 'package:albumark/core/storage/paths.dart';
import 'package:albumark/state/providers.dart';
import 'package:albumark/state/settings_store.dart';
import 'package:albumark/state/workspace_store.dart';
import 'package:albumark/ui/brand/logo.dart';
import 'package:albumark/ui/title_bar.dart';
import 'package:albumark/ui/workspace_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('外壳启动后显示标题栏与欢迎页', (WidgetTester tester) async {
    await tester.pumpWidget(_app());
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

  testWidgets('恢复工作目录后显示项目卡片', (WidgetTester tester) async {
    await tester.pumpWidget(_app(workspace: _FakeWorkspace.new));
    await tester.pumpAndSettle();

    expect(find.byType(ProjectsView), findsOneWidget);
    expect(find.text('示例项目'), findsOneWidget);
    expect(find.text('这个目录里还没有工作项目'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

ProviderScope _app({WorkspaceStore Function()? workspace}) => ProviderScope(
  overrides: [
    // 数据根为空：init() 直接返回，不会去碰原生内核
    appPathsProvider.overrideWithValue(
      const AppPaths(root: null, appDataDir: null),
    ),
    settingsProvider.overrideWith(
      () => SettingsStore(const AppSettings(locale: AppLocale.zhCN)),
    ),
    if (workspace != null) workspaceProvider.overrideWith(workspace),
  ],
  child: const AlbumarkApp(),
);

/// 假的工作区：直接给出「已经打开目录、目录里有一个项目」的状态
class _FakeWorkspace extends WorkspaceStore {
  @override
  WorkspaceState build() {
    const dir = WorkDirMeta(path: '/tmp/work', name: 'work');
    return WorkspaceState(
      dirs: const [dir],
      dir: dir,
      projects: [
        ProjectMeta(
          id: 'p1',
          name: '示例项目',
          path: '/tmp/work/示例项目',
          createdAt: DateTime(2026, 1, 1).millisecondsSinceEpoch,
          count: 0,
        ),
      ],
      subPage: WorkspaceSubPage.projects,
    );
  }
}
