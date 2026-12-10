// 应用外壳：标题栏 + 舞台 + 图库条，设置页压在最上层。
//
// 舞台自己决定显示欢迎页 / 目录页 / 项目页 / 预览页（见 workspace_page.dart），
// 外壳只负责把它们和标题栏、图库条拼起来，并把标题栏的动作接到 store 上。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/models/settings.dart';
import '../core/storage/paths.dart';
import '../core/theme/tokens.dart';
import '../state/history_store.dart';
import '../state/images_store.dart';
import '../state/settings_store.dart';
import '../state/workspace_store.dart';
import '../ui/export_dialog.dart';
import '../ui/image_import.dart';
import '../ui/library_strip.dart';
import '../ui/settings_page.dart';
import '../ui/title_bar.dart';
import '../ui/workspace_page.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  bool _settingsOpen = false;

  @override
  void initState() {
    super.initState();
    // 启动后恢复上次的工作目录并扫描项目（数据根不可用时是空操作）
    Future.microtask(() => ref.read(workspaceProvider.notifier).init());
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final ws = ref.watch(workspaceProvider);
    final images = ref.watch(imagesProvider);
    final settings = ref.watch(settingsProvider);
    final history = ref.watch(historyProvider);

    final inProject = ws.current != null;
    final showStrip =
        inProject &&
        images.items.isNotEmpty &&
        settings.libraryBar == LibraryBarLayout.bottom;

    return Material(
      color: t.bg,
      child: Stack(
        children: [
          Column(
            children: [
              AppTitleBar(
                workspaceLabel: ws.current?.name ?? ws.dir?.name,
                workspaceEmoji: ws.current?.emoji ?? ws.dir?.emoji,
                workspaceTooltip: ws.current?.path ?? ws.dir?.path,
                onOpenWorkspace: _openWorkspace,
                onImport: inProject ? () => importImages(ref) : null,
                canImport: inProject,
                onExport: inProject && images.items.isNotEmpty
                    ? () => showExportDialog(context)
                    : null,
                canExport: inProject && images.items.isNotEmpty,
                onSettings: () => setState(() => _settingsOpen = true),
                canUndo: history.canUndo,
                canRedo: history.canRedo,
                onUndo: () => ref.read(historyProvider.notifier).undo(),
                onRedo: () => ref.read(historyProvider.notifier).redo(),
                undoTooltip: history.undoLabel,
                redoTooltip: history.redoLabel,
              ),
              const Expanded(child: WorkspaceStage()),
              if (showStrip) const LibraryStrip(),
            ],
          ),
          if (_settingsOpen)
            Positioned.fill(
              child: SettingsPage(
                onClose: () => setState(() => _settingsOpen = false),
              ),
            ),
        ],
      ),
    );
  }

  /// 标题栏的「工作区」：项目里退出项目，项目页回目录页，目录页选目录
  void _openWorkspace() {
    final ws = ref.read(workspaceProvider);
    final store = ref.read(workspaceProvider.notifier);
    if (ws.current != null) {
      store.closeProject();
      return;
    }
    if (ws.dir != null && ws.subPage == WorkspaceSubPage.projects) {
      store.gotoSubPage(WorkspaceSubPage.dirs);
      return;
    }
    if (isDesktop) {
      store.addDir();
    }
  }
}
