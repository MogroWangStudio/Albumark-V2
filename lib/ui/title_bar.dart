// 标题栏：对应 V1 的 AppTitleBar.vue。
//
// 左侧品牌标识 + 当前工作区胶囊；右侧撤销 / 重做胶囊与主工具胶囊。
// 纯展示组件——数据与动作都由外壳从 store 接线进来。

import 'package:material_ui/material_ui.dart';

import '../core/i18n/i18n.dart';
import '../core/theme/scale.dart';
import '../core/theme/tokens.dart';
import 'blur_material.dart';
import 'brand/logo.dart';
import 'icons.dart';
import 'primitives/pressable.dart';

class AppTitleBar extends StatelessWidget {
  const AppTitleBar({
    super.key,
    this.workspaceLabel,
    this.workspaceEmoji,
    this.workspaceTooltip,
    this.onOpenWorkspace,
    this.onImport,
    this.canImport = false,
    this.onExport,
    this.canExport = false,
    this.onStudio,
    this.onSettings,
    this.canUndo = false,
    this.canRedo = false,
    this.onUndo,
    this.onRedo,
    this.undoTooltip,
    this.redoTooltip,
  });

  /// 当前项目 / 工作目录名；为空则不显示胶囊
  final String? workspaceLabel;
  final String? workspaceEmoji;
  final String? workspaceTooltip;

  final VoidCallback? onOpenWorkspace;
  final VoidCallback? onImport;
  final bool canImport;
  final VoidCallback? onExport;
  final bool canExport;
  final VoidCallback? onStudio;
  final VoidCallback? onSettings;

  final bool canUndo;
  final bool canRedo;
  final VoidCallback? onUndo;
  final VoidCallback? onRedo;
  final String? undoTooltip;
  final String? redoTooltip;

  @override
  Widget build(BuildContext context) {
    final label = workspaceLabel;
    return BlurMaterial(
      child: SizedBox(
        height: 46,
        child: LayoutBuilder(
          builder: (context, box) {
            // 窄窗口（手机 / 小窗）只留图标，文字标签会挤爆标题栏
            final compact = box.maxWidth < 760;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        const _LogoButton(),
                        if (label != null && label.isNotEmpty) ...[
                          const SizedBox(width: 10),
                          Flexible(
                            child: _WorkspaceChip(
                              label: label,
                              emoji: workspaceEmoji,
                              tooltip: workspaceTooltip,
                              onTap: onOpenWorkspace,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Semantics(
                    container: true,
                    label: tr(context, '撤销与重做'),
                    child: _HistoryCapsule(
                      canUndo: canUndo,
                      canRedo: canRedo,
                      onUndo: onUndo,
                      onRedo: onRedo,
                      undoTooltip: undoTooltip,
                      redoTooltip: redoTooltip,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Semantics(
                    container: true,
                    label: tr(context, '主工具'),
                    child: _ToolPill(
                      compact: compact,
                      onOpenWorkspace: onOpenWorkspace,
                      onImport: onImport,
                      canImport: canImport,
                      onExport: onExport,
                      canExport: canExport,
                      onStudio: onStudio,
                      onSettings: onSettings,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _LogoButton extends StatelessWidget {
  const _LogoButton();

  @override
  Widget build(BuildContext context) => Pressable(
    pressedScale: 0.95,
    pressedDuration: const Duration(milliseconds: 90),
    semanticLabel: 'Albumark',
    builder: (context, hovered, pressed) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      child: AnimatedScale(
        scale: hovered ? 1.045 : 1,
        duration: const Duration(milliseconds: 200),
        curve: easeSoft,
        alignment: Alignment.centerLeft,
        child: ColorFiltered(
          // V1 的 filter: brightness(1.1) / 按下 0.9
          colorFilter: ColorFilter.matrix(<double>[
            if (pressed) 0.9 else 1.1, 0, 0, 0, 0, //
            0, if (pressed) 0.9 else 1.1, 0, 0, 0, //
            0, 0, if (pressed) 0.9 else 1.1, 0, 0, //
            0, 0, 0, 1, 0, //
          ]),
          child: const LogoText(height: 18),
        ),
      ),
    ),
  );
}

class _WorkspaceChip extends StatelessWidget {
  const _WorkspaceChip({
    required this.label,
    this.emoji,
    this.tooltip,
    this.onTap,
  });

  final String label;
  final String? emoji;
  final String? tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final size = fsLabel * context.uiZoom;
    return Pressable(
      onTap: onTap,
      tooltip: tooltip,
      pressedScale: 1,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: durHover,
        curve: easeSoft,
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        constraints: const BoxConstraints(maxWidth: 220),
        decoration: BoxDecoration(
          color: hovered ? t.hover : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: t.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (emoji != null && emoji!.isNotEmpty)
              Text(emoji!, style: TextStyle(fontSize: size, height: 1))
            else
              AppIcon(
                LucideIcons.folderOpen,
                size: 12,
                color: hovered ? t.text : t.text2,
              ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: size,
                  color: hovered ? t.text : t.text2,
                  height: 1.2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HistoryCapsule extends StatelessWidget {
  const _HistoryCapsule({
    required this.canUndo,
    required this.canRedo,
    this.onUndo,
    this.onRedo,
    this.undoTooltip,
    this.redoTooltip,
  });

  final bool canUndo;
  final bool canRedo;
  final VoidCallback? onUndo;
  final VoidCallback? onRedo;
  final String? undoTooltip;
  final String? redoTooltip;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(
        color: t.hover,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: t.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _CapsuleIconButton(
            icon: LucideIcons.undo2,
            enabled: canUndo,
            tooltip: undoTooltip,
            semanticLabel: tr(context, '撤销'),
            onTap: onUndo,
          ),
          const SizedBox(width: 2),
          _CapsuleIconButton(
            icon: LucideIcons.redo2,
            enabled: canRedo,
            tooltip: redoTooltip,
            semanticLabel: tr(context, '重做'),
            onTap: onRedo,
          ),
        ],
      ),
    );
  }
}

class _CapsuleIconButton extends StatelessWidget {
  const _CapsuleIconButton({
    required this.icon,
    required this.enabled,
    this.tooltip,
    this.semanticLabel,
    this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final String? tooltip;
  final String? semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Opacity(
      opacity: enabled ? 1 : 0.32,
      child: Pressable(
        enabled: enabled,
        onTap: onTap,
        tooltip: tooltip,
        semanticLabel: semanticLabel,
        pressedScale: 0.94,
        builder: (context, hovered, _) => AnimatedContainer(
          duration: durHover,
          curve: easeSoft,
          width: 30,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: hovered ? t.active : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: AppIcon(icon, size: 15, color: hovered ? t.text : t.text2),
        ),
      ),
    );
  }
}

class _ToolPill extends StatelessWidget {
  const _ToolPill({
    this.compact = false,
    this.onOpenWorkspace,
    this.onImport,
    this.canImport = false,
    this.onExport,
    this.canExport = false,
    this.onStudio,
    this.onSettings,
  });

  /// 窄窗口：只显示图标
  final bool compact;
  final VoidCallback? onOpenWorkspace;
  final VoidCallback? onImport;
  final bool canImport;
  final VoidCallback? onExport;
  final bool canExport;
  final VoidCallback? onStudio;
  final VoidCallback? onSettings;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final importLabel = tr(context, '导入图片');
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: t.hover,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: t.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _PillItem(
            icon: LucideIcons.folderOpen,
            label: tr(context, '工作区'),
            compact: compact,
            onTap: onOpenWorkspace,
          ),
          const _PillSeparator(),
          _PillItem(
            icon: LucideIcons.imagePlus,
            label: importLabel,
            compact: compact,
            enabled: canImport,
            tooltip: canImport ? importLabel : tr(context, '先进入工作区后才能导入'),
            onTap: onImport,
          ),
          if (onExport != null) ...[
            const _PillSeparator(),
            _PillItem(
              icon: LucideIcons.download,
              label: tr(context, '导出'),
              compact: compact,
              enabled: canExport,
              tooltip: tr(context, '导出照片'),
              onTap: onExport,
            ),
          ],
          // 水印工作室还没接入时（onStudio 为空）不显示入口，避免点开一片空白
          if (onStudio != null) ...[
            const _PillSeparator(),
            _PillItem(
              icon: LucideIcons.brush,
              label: tr(context, '水印工作室'),
              compact: compact,
              tooltip: tr(context, '水印工作室'),
              onTap: onStudio,
            ),
          ],
          const _PillSeparator(),
          _PillItem(
            icon: LucideIcons.settings,
            label: tr(context, '设置'),
            compact: compact,
            onTap: onSettings,
          ),
        ],
      ),
    );
  }
}

class _PillItem extends StatelessWidget {
  const _PillItem({
    required this.icon,
    required this.label,
    this.compact = false,
    this.enabled = true,
    this.tooltip,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final bool compact;
  final bool enabled;
  final String? tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Opacity(
      opacity: enabled ? 1 : 0.4,
      child: Pressable(
        enabled: enabled,
        onTap: onTap,
        tooltip: tooltip,
        pressedScale: 0.96,
        builder: (context, hovered, _) => AnimatedContainer(
          duration: durHover,
          curve: easeSoft,
          height: 26,
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 11),
          decoration: BoxDecoration(
            color: hovered ? t.active : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(icon, size: 15, color: hovered ? t.text : t.text2),
              if (!compact) ...[
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: fsControl * context.uiZoom,
                    color: hovered ? t.text : t.text2,
                    height: 1.2,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PillSeparator extends StatelessWidget {
  const _PillSeparator();

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 14,
    margin: const EdgeInsets.symmetric(horizontal: 2),
    color: ThemeTokens.of(context).lineStrong,
  );
}
