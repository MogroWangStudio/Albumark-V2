// 工作区舞台：欢迎页 / 工作目录页 / 工作项目页。
//
// 三页共用同一个页头（标题 + 说明 + 动作），内容区分别是「没有目录时的引导」、
// 「目录卡片网格」与「项目卡片网格」。所有动作都直接落到 workspace store，
// 界面本身不持有业务状态。

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/bridge.dart' as bridge;
import '../core/i18n/i18n.dart';
import '../core/models/image.dart';
import '../core/models/settings.dart';
import '../core/platform.dart' as platform;
import '../core/storage/paths.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/scale.dart';
import '../core/theme/tokens.dart';
import '../state/ctx_menu_store.dart';
import '../state/providers.dart';
import '../state/settings_store.dart';
import '../state/toast_store.dart';
import '../state/workspace_store.dart';
import 'brand/logo.dart';
import 'icons.dart';
import 'primitives/app_button.dart';
import 'primitives/app_dialog.dart';
import 'primitives/icon_chip.dart';
import 'primitives/pressable.dart';
import 'project_view.dart';

/// 舞台内容：按「是否打开项目 / 是否有工作目录 / 子页面」三档切换
class WorkspaceStage extends ConsumerWidget {
  const WorkspaceStage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final ws = ref.watch(workspaceProvider);

    final Widget child;
    if (ws.current != null) {
      child = const ProjectStage();
    } else if (ws.dir == null) {
      child = const WelcomeView();
    } else if (ws.subPage == WorkspaceSubPage.dirs) {
      child = const DirsView();
    } else {
      child = const ProjectsView();
    }

    return ColoredBox(
      color: t.canvas,
      child: AnimatedSwitcher(
        duration: dur,
        switchInCurve: easeSoft,
        switchOutCurve: easeSoft,
        child: KeyedSubtree(
          key: ValueKey(child.runtimeType.toString()),
          child: child,
        ),
      ),
    );
  }
}

/* ------------------------------------------------------------------ 欢迎页 */

class WelcomeView extends ConsumerWidget {
  const WelcomeView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final paths = ref.watch(appPathsProvider);
    final dirs = ref.watch(workspaceProvider).dirs;

    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 36),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: math.max(0.0, box.maxHeight - 72),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const LogoMark(width: 128),
                  const SizedBox(height: 22),
                  Text(
                    '辑印 Albumark',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: context.fs(fsHero),
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.01 * fsHero,
                      color: t.text,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    tr(context, '轻量、本地优先的图像批量水印与快速辑录工具'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: context.fs(fsBody),
                      color: t.text2,
                      height: 1.6,
                    ),
                  ),
                  const SizedBox(height: 26),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    alignment: WrapAlignment.center,
                    children: [
                      if (isDesktop)
                        AppButton(
                          variant: AppButtonVariant.primary,
                          icon: LucideIcons.folderOpen,
                          onPressed: () =>
                              ref.read(workspaceProvider.notifier).addDir(),
                          child: Text(tr(context, '打开工作目录')),
                        ),
                      AppButton(
                        variant: isDesktop
                            ? AppButtonVariant.secondary
                            : AppButtonVariant.primary,
                        icon: LucideIcons.folderPlus,
                        onPressed: () => createDirFlow(context, ref),
                        child: Text(tr(context, '新建工作目录')),
                      ),
                    ],
                  ),
                  if (dirs.isNotEmpty) ...[
                    const SizedBox(height: 30),
                    Text(
                      tr(context, '最近的工作目录'),
                      style: TextStyle(
                        fontSize: context.fs(fsCaption),
                        color: t.text3,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        for (final dir in dirs)
                          _RecentDirChip(
                            dir: dir,
                            onTap: () async {
                              final store = ref.read(
                                workspaceProvider.notifier,
                              );
                              await store.useDir(dir);
                              store.gotoSubPage(WorkspaceSubPage.projects);
                            },
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 30),
                  _DataRootLine(root: paths.root),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RecentDirChip extends StatelessWidget {
  const _RecentDirChip({required this.dir, required this.onTap});

  final WorkDirMeta dir;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Pressable(
      onTap: onTap,
      tooltip: dir.path,
      pressedScale: 0.98,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: durHover,
        curve: easeSoft,
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: hovered ? t.hover : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: hovered ? t.lineStrong : t.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              dir.emoji?.isNotEmpty == true ? dir.emoji! : '📁',
              style: const TextStyle(fontSize: 12, height: 1),
            ),
            const SizedBox(width: 6),
            Text(
              dir.name,
              style: TextStyle(
                fontSize: context.fs(fsLabel),
                color: hovered ? t.text : t.text2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DataRootLine extends StatelessWidget {
  const _DataRootLine({required this.root});

  final String? root;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final value = root;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        AppIcon(LucideIcons.hardDrive, size: 12, color: t.text3),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            value ?? tr(context, '数据目录不可用，本次改动只在内存里'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: monoStyle(
              context,
              size: context.fs(fsCaption),
            ).copyWith(color: t.text3),
          ),
        ),
      ],
    );
  }
}

/* ------------------------------------------------------------------ 目录页 */

class DirsView extends ConsumerWidget {
  const DirsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ws = ref.watch(workspaceProvider);

    return Column(
      children: [
        _StageHeader(
          title: tr(context, '工作目录'),
          subtitle: tr(context, '选一个目录作为工作区，项目与照片都放在里面'),
          actions: [
            if (isDesktop)
              AppButton(
                size: AppButtonSize.sm,
                icon: LucideIcons.folderOpen,
                onPressed: () => ref.read(workspaceProvider.notifier).addDir(),
                child: Text(tr(context, '添加目录')),
              ),
            AppButton(
              size: AppButtonSize.sm,
              variant: AppButtonVariant.primary,
              icon: LucideIcons.folderPlus,
              onPressed: () => createDirFlow(context, ref),
              child: Text(tr(context, '新建目录')),
            ),
          ],
        ),
        Expanded(
          child: ws.dirs.isEmpty
              ? _EmptyState(
                  icon: LucideIcons.folderOpen,
                  title: tr(context, '还没有工作目录'),
                  hint: tr(context, '工作目录就是一个普通文件夹：里面的每个子文件夹都是一个工作项目。'),
                  actions: [
                    if (isDesktop)
                      AppButton(
                        variant: AppButtonVariant.primary,
                        icon: LucideIcons.folderOpen,
                        onPressed: () =>
                            ref.read(workspaceProvider.notifier).addDir(),
                        child: Text(tr(context, '打开工作目录')),
                      ),
                    AppButton(
                      icon: LucideIcons.folderPlus,
                      onPressed: () => createDirFlow(context, ref),
                      child: Text(tr(context, '新建工作目录')),
                    ),
                  ],
                )
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 320,
                    mainAxisExtent: 118,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 14,
                  ),
                  itemCount: ws.dirs.length,
                  itemBuilder: (context, index) {
                    final dir = ws.dirs[index];
                    return _DirCard(
                      dir: dir,
                      active: ws.dir?.path == dir.path,
                      onOpen: () async {
                        final store = ref.read(workspaceProvider.notifier);
                        await store.useDir(dir);
                        store.gotoSubPage(WorkspaceSubPage.projects);
                      },
                      onMenu: (position) =>
                          _dirMenu(context, ref, dir, position),
                    );
                  },
                ),
        ),
      ],
    );
  }

  void _dirMenu(
    BuildContext context,
    WidgetRef ref,
    WorkDirMeta dir,
    Offset position,
  ) {
    ref.read(ctxMenuProvider.notifier).open(position.dx, position.dy, [
      CtxMenuItem(
        label: tr(context, '打开'),
        icon: LucideIcons.folderOpen,
        action: () async {
          final store = ref.read(workspaceProvider.notifier);
          await store.useDir(dir);
          store.gotoSubPage(WorkspaceSubPage.projects);
        },
      ),
      CtxMenuItem(
        label: tr(context, '在文件夹中显示'),
        icon: LucideIcons.hardDrive,
        action: () => platform.revealInFolder(dir.path),
      ),
      const CtxMenuItem.divider(),
      CtxMenuItem(
        label: tr(context, '从列表中移除'),
        icon: LucideIcons.trash2,
        danger: true,
        action: () => ref.read(workspaceProvider.notifier).removeDir(dir),
      ),
    ]);
  }
}

class _DirCard extends StatelessWidget {
  const _DirCard({
    required this.dir,
    required this.active,
    required this.onOpen,
    required this.onMenu,
  });

  final WorkDirMeta dir;
  final bool active;
  final VoidCallback onOpen;
  final ValueChanged<Offset> onMenu;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final count = dir.projects;
    return GestureDetector(
      onSecondaryTapDown: (details) => onMenu(details.globalPosition),
      child: Pressable(
        onTap: onOpen,
        tooltip: dir.path,
        pressedScale: 0.99,
        builder: (context, hovered, _) => AnimatedContainer(
          duration: durHover,
          curve: easeSoft,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: t.panel,
            borderRadius: BorderRadius.circular(rL),
            border: Border.all(
              color: active ? t.accent : (hovered ? t.lineStrong : t.line),
            ),
            boxShadow: hovered ? t.shadow2 : null,
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: t.accentSoft,
                  borderRadius: BorderRadius.circular(rM),
                ),
                child: dir.emoji?.isNotEmpty == true
                    ? Text(
                        dir.emoji!,
                        style: const TextStyle(fontSize: 20, height: 1),
                      )
                    : AppIcon(
                        LucideIcons.folderOpen,
                        size: 19,
                        color: t.accent,
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      dir.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: context.fs(fsBody),
                        fontWeight: FontWeight.w500,
                        color: t.text,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      dir.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: monoStyle(
                        context,
                        size: context.fs(fsMicroHint),
                      ).copyWith(color: t.text3),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      count == null
                          ? tr(context, '尚未扫描')
                          : tr(context, '{0} 个工作项目', [count]),
                      style: TextStyle(
                        fontSize: context.fs(fsCaption),
                        color: t.text3,
                      ),
                    ),
                  ],
                ),
              ),
              if (hovered)
                AppIcon(LucideIcons.chevronRight, size: 16, color: t.text3),
            ],
          ),
        ),
      ),
    );
  }
}

/* ------------------------------------------------------------------ 项目页 */

class ProjectsView extends ConsumerWidget {
  const ProjectsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ws = ref.watch(workspaceProvider);
    final settings = ref.watch(settingsProvider);
    final dir = ws.dir;

    if (dir == null) return const WelcomeView();

    final cardHeight = settings.projectCardHeight.toDouble();
    final delegate = settings.projectCardFlow == ProjectCardFlow.auto
        ? SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: math.max(
              settings.projectCardMinWidth.toDouble(),
              200.0,
            ),
            mainAxisExtent: cardHeight + 56,
            crossAxisSpacing: 14,
            mainAxisSpacing: 14,
          )
        : SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: settings.projectCardColumns,
            mainAxisExtent: cardHeight + 56,
            crossAxisSpacing: 14,
            mainAxisSpacing: 14,
          );

    return Column(
      children: [
        _StageHeader(
          leading: IconChip(
            icon: LucideIcons.arrowLeft,
            tooltip: tr(context, '返回工作目录'),
            onTap: () => ref
                .read(workspaceProvider.notifier)
                .gotoSubPage(WorkspaceSubPage.dirs),
          ),
          title: dir.name,
          subtitle: dir.path,
          actions: [
            IconChip(
              icon: LucideIcons.refreshCw,
              tooltip: tr(context, '重新扫描'),
              onTap: () => ref.read(workspaceProvider.notifier).scanProjects(),
            ),
            AppButton(
              size: AppButtonSize.sm,
              icon: LucideIcons.folderInput,
              onPressed: () => importProjectFlow(context, ref),
              child: Text(tr(context, '导入项目')),
            ),
            AppButton(
              size: AppButtonSize.sm,
              variant: AppButtonVariant.primary,
              icon: LucideIcons.plus,
              onPressed: () => createProjectFlow(context, ref),
              child: Text(tr(context, '新建项目')),
            ),
          ],
        ),
        Expanded(
          child: ws.projects.isEmpty
              ? _EmptyState(
                  icon: LucideIcons.image,
                  title: tr(context, '这个目录里还没有工作项目'),
                  hint: tr(
                    context,
                    '新建一个项目开始辑录，或把已有的 Albumark 项目文件夹 / ZIP 导入进来。',
                  ),
                  actions: [
                    AppButton(
                      variant: AppButtonVariant.primary,
                      icon: LucideIcons.plus,
                      onPressed: () => createProjectFlow(context, ref),
                      child: Text(tr(context, '新建项目')),
                    ),
                    AppButton(
                      icon: LucideIcons.folderInput,
                      onPressed: () => importProjectFlow(context, ref),
                      child: Text(tr(context, '导入项目')),
                    ),
                  ],
                )
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  gridDelegate: delegate,
                  itemCount: ws.projects.length,
                  itemBuilder: (context, index) {
                    final project = ws.projects[index];
                    return _ProjectCard(
                      project: project,
                      settings: settings,
                      onOpen: () => ref
                          .read(workspaceProvider.notifier)
                          .openProject(project),
                      onMenu: (position) =>
                          _projectMenu(context, ref, project, position),
                    );
                  },
                ),
        ),
      ],
    );
  }

  void _projectMenu(
    BuildContext context,
    WidgetRef ref,
    ProjectMeta project,
    Offset position,
  ) {
    ref.read(ctxMenuProvider.notifier).open(position.dx, position.dy, [
      CtxMenuItem(
        label: tr(context, '打开'),
        icon: LucideIcons.folderOpen,
        action: () => ref.read(workspaceProvider.notifier).openProject(project),
      ),
      CtxMenuItem(
        label: tr(context, '重命名'),
        icon: LucideIcons.pencil,
        action: () async {
          final name = await askText(
            context,
            title: tr(context, '重命名项目'),
            initial: project.name,
          );
          if (name == null) return;
          await ref
              .read(workspaceProvider.notifier)
              .renameProject(project, name);
        },
      ),
      CtxMenuItem(
        label: tr(context, '在文件夹中显示'),
        icon: LucideIcons.hardDrive,
        action: () => platform.revealInFolder(project.path),
      ),
      const CtxMenuItem.divider(),
      CtxMenuItem(
        label: tr(context, '删除项目'),
        icon: LucideIcons.trash2,
        danger: true,
        action: () async {
          final ok = await confirmDialog(
            context,
            title: tr(context, '删除项目'),
            message: tr(context, '「{0}」会连同其中的照片一起移入系统回收站。', [project.name]),
            okLabel: tr(context, '删除'),
            danger: true,
          );
          if (!ok) return;
          await ref.read(workspaceProvider.notifier).removeProject(project);
        },
      ),
    ]);
  }
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({
    required this.project,
    required this.settings,
    required this.onOpen,
    required this.onMenu,
  });

  final ProjectMeta project;
  final AppSettings settings;
  final VoidCallback onOpen;
  final ValueChanged<Offset> onMenu;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final radius = settings.projectCardRadius.toDouble();
    final thumb = settings.projectCardStyle == ProjectCardStyle.thumbnail;

    return GestureDetector(
      onSecondaryTapDown: (details) => onMenu(details.globalPosition),
      child: Pressable(
        onTap: onOpen,
        tooltip: project.path,
        pressedScale: 0.99,
        builder: (context, hovered, _) => AnimatedContainer(
          duration: durHover,
          curve: easeSoft,
          decoration: BoxDecoration(
            color: t.panel,
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: hovered ? t.lineStrong : t.line),
            boxShadow: hovered ? t.shadow2 : null,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: Column(
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (thumb)
                        _ProjectCover(path: _coverPathOf(project))
                      else
                        ColoredBox(
                          color: t.raised,
                          child: Center(
                            child: project.emoji?.isNotEmpty == true
                                ? Text(
                                    project.emoji!,
                                    style: const TextStyle(
                                      fontSize: 30,
                                      height: 1,
                                    ),
                                  )
                                : Opacity(
                                    opacity: 0.18,
                                    child: const LogoMark(height: 30),
                                  ),
                          ),
                        ),
                      if (thumb)
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0x00000000), Color(0x66000000)],
                            ),
                          ),
                        ),
                      if (thumb && project.emoji?.isNotEmpty == true)
                        Positioned(
                          left: 8,
                          top: 8,
                          child: Container(
                            width: 26,
                            height: 26,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: const Color(0x66000000),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              project.emoji!,
                              style: const TextStyle(fontSize: 14, height: 1),
                            ),
                          ),
                        ),
                      Positioned(
                        right: 8,
                        top: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x66000000),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${project.count}',
                            style: TextStyle(
                              fontSize: context.fs(fsCaption),
                              color: const Color(0xFFF0EDE8),
                              height: 1.4,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  height: 56,
                  padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
                  decoration: BoxDecoration(
                    color: t.panel,
                    border: Border(top: BorderSide(color: t.line)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              project.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: context.fs(fsBody),
                                fontWeight: FontWeight.w500,
                                color: t.text,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              [
                                tr(context, '{0} 张', [project.count]),
                                _formatDate(project.createdAt),
                              ].where((e) => e.isNotEmpty).join('  ·  '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: context.fs(fsCaption),
                                color: t.text3,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (hovered)
                        AppIcon(
                          LucideIcons.chevronRight,
                          size: 16,
                          color: t.text3,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProjectCover extends StatelessWidget {
  const _ProjectCover({required this.path});

  final String? path;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final value = path;
    if (value == null) {
      return ColoredBox(
        color: t.raised,
        child: Center(
          child: Opacity(opacity: 0.18, child: const LogoMark(height: 30)),
        ),
      );
    }
    return FutureBuilder<Uint8List?>(
      future: _coverOf(value),
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) {
          return ColoredBox(
            color: t.raised,
            child: Center(
              child: Opacity(opacity: 0.18, child: const LogoMark(height: 30)),
            ),
          );
        }
        return Image.memory(
          bytes,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
        );
      },
    );
  }
}

/* ------------------------------------------------------------------ 通用块 */

class _StageHeader extends StatelessWidget {
  const _StageHeader({
    required this.title,
    this.subtitle,
    this.leading,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final sub = subtitle;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 10)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: context.fs(fsHeading),
                    fontWeight: FontWeight.w600,
                    color: t.text,
                  ),
                ),
                if (sub != null && sub.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: context.fs(fsCaption),
                      color: t.text3,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(width: 12),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < actions.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  actions[i],
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.hint,
    this.actions = const [],
  });

  final IconData icon;
  final String title;
  final String hint;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 54,
                height: 54,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: t.raised,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: t.line),
                ),
                child: AppIcon(icon, size: 24, color: t.text3),
              ),
              const SizedBox(height: 16),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: context.fs(fsSub),
                  fontWeight: FontWeight.w500,
                  color: t.text,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                hint,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: context.fs(fsLabel),
                  color: t.text3,
                  height: 1.6,
                ),
              ),
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 18),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: actions,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/* ------------------------------------------------------------------ 流程 */

/// 新建工作目录：输入名称 → 在数据根下建目录并切换过去
Future<void> createDirFlow(BuildContext context, WidgetRef ref) async {
  final name = await askText(
    context,
    title: tr(context, '新建工作目录'),
    hint: tr(context, '例如：2026 春季辑录'),
  );
  if (name == null || !context.mounted) return;
  final ok = await ref.read(workspaceProvider.notifier).createDir(name);
  if (!ok) return;
  ref.read(workspaceProvider.notifier).gotoSubPage(WorkspaceSubPage.projects);
}

/// 新建项目：建好后直接打开，省掉一次点击
Future<void> createProjectFlow(BuildContext context, WidgetRef ref) async {
  final name = await askText(
    context,
    title: tr(context, '新建工作项目'),
    hint: tr(context, '例如：城市夜景'),
  );
  if (name == null || !context.mounted) return;
  final store = ref.read(workspaceProvider.notifier);
  final ok = await store.createProject(name);
  if (!ok) return;
  final projects = [...ref.read(workspaceProvider).projects]
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  if (projects.isNotEmpty) await store.openProject(projects.first);
}

/// 导入项目：从文件夹或 ZIP
Future<void> importProjectFlow(BuildContext context, WidgetRef ref) async {
  final choice = await showAppDialog<String>(
    context: context,
    title: tr(context, '导入工作项目'),
    width: 400,
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppButton(
          icon: LucideIcons.folderOpen,
          expand: true,
          onPressed: () => Navigator.of(ctx).pop('folder'),
          child: Text(tr(ctx, '从文件夹导入')),
        ),
        const SizedBox(height: 8),
        AppButton(
          icon: LucideIcons.fileArchive,
          expand: true,
          onPressed: () => Navigator.of(ctx).pop('zip'),
          child: Text(tr(ctx, '从 ZIP 导入')),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return;

  final store = ref.read(workspaceProvider.notifier);
  final toast = ref.read(toastProvider.notifier);
  try {
    if (choice == 'folder') {
      final dir = await platform.pickDirectory(
        confirmLabel: tr(context, '选择工作项目文件夹'),
      );
      if (dir == null) return;
      final project = await store.importProjectFolder(dir);
      await store.openProject(project);
    } else {
      final files = await platform.pickFiles(
        filters: [
          platform.PickFilter(label: 'ZIP', extensions: const ['zip']),
        ],
        multiple: false,
        confirmLabel: tr(context, '选择项目 ZIP'),
      );
      if (files.isEmpty) return;
      final list = await store.importProjectsZip(files.first, '导入项目');
      if (list.isNotEmpty) await store.openProject(list.first);
    }
  } catch (e) {
    toast.error(t('导入失败：{0}', ['$e']));
  }
}

/// 单行输入对话框；取消或空串返回 null
Future<String?> askText(
  BuildContext context, {
  required String title,
  String hint = '',
  String initial = '',
  String confirmLabel = '确定',
}) async {
  final result = await showAppDialog<String>(
    context: context,
    title: title,
    width: 400,
    builder: (ctx) =>
        _TextPrompt(hint: hint, initial: initial, confirmLabel: confirmLabel),
  );
  final value = result?.trim();
  return (value == null || value.isEmpty) ? null : value;
}

class _TextPrompt extends StatefulWidget {
  const _TextPrompt({
    required this.hint,
    required this.initial,
    required this.confirmLabel,
  });

  final String hint;
  final String initial;
  final String confirmLabel;

  @override
  State<_TextPrompt> createState() => _TextPromptState();
}

class _TextPromptState extends State<_TextPrompt> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _controller,
          autofocus: true,
          style: TextStyle(fontSize: context.fs(fsBody), color: t.text),
          onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
          decoration: InputDecoration(
            isDense: true,
            hintText: widget.hint,
            hintStyle: TextStyle(fontSize: context.fs(fsBody), color: t.text3),
            filled: true,
            fillColor: t.raised,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 10,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(rM),
              borderSide: BorderSide(color: t.line),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(rM),
              borderSide: BorderSide(color: t.line),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(rM),
              borderSide: BorderSide(color: t.accent),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            AppButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr(context, '取消')),
            ),
            const SizedBox(width: 8),
            AppButton(
              variant: AppButtonVariant.primary,
              onPressed: () =>
                  Navigator.of(context).pop(_controller.text.trim()),
              child: Text(tr(context, widget.confirmLabel)),
            ),
          ],
        ),
      ],
    );
  }
}

/// 危险操作确认
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String okLabel,
  bool danger = false,
}) async {
  final result = await showAppDialog<bool>(
    context: context,
    title: title,
    width: 420,
    builder: (ctx) {
      final t = ThemeTokens.of(ctx);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            message,
            style: TextStyle(
              fontSize: ctx.fs(fsBody),
              color: t.text2,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              AppButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(tr(ctx, '取消')),
              ),
              const SizedBox(width: 8),
              AppButton(
                variant: danger
                    ? AppButtonVariant.danger
                    : AppButtonVariant.primary,
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(okLabel),
              ),
            ],
          ),
        ],
      );
    },
  );
  return result ?? false;
}

/* ------------------------------------------------------------------ 工具 */

final Map<String, Future<Uint8List?>> _coverCache = {};

Future<Uint8List?> _coverOf(String path) =>
    _coverCache.putIfAbsent(path, () async {
      try {
        return await bridge.cover(path, 640);
      } catch (_) {
        return null;
      }
    });

String? _coverPathOf(ProjectMeta project) {
  final stored = project.coverStoredAs;
  if (stored != null && stored.isNotEmpty) {
    return '${project.path}/$imagesDirName/$stored';
  }
  final source = project.coverSourcePath;
  if (source != null && source.isNotEmpty) return source;
  return null;
}

String _formatDate(int milliseconds) {
  if (milliseconds <= 0) return '';
  final date = DateTime.fromMillisecondsSinceEpoch(milliseconds);
  String two(int value) => value.toString().padLeft(2, '0');
  return '${date.year}-${two(date.month)}-${two(date.day)}';
}
