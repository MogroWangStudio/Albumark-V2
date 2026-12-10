// 底部图库条：当前项目的照片缩略图，横排单行滚动（V1 的 LibraryStrip 底部形态）。
//
// 缩略图由工作区在打开项目后按 240px 长边渐进补齐（见 state/images_store），
// 没补齐前显示占位底色，不阻塞进入项目。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n/i18n.dart';
import '../core/models/image.dart';
import '../core/platform.dart' as platform;
import '../core/theme/scale.dart';
import '../core/theme/tokens.dart';
import '../state/ctx_menu_store.dart';
import '../state/images_store.dart';
import '../state/settings_store.dart';
import '../state/workspace_store.dart';
import 'icons.dart';
import 'primitives/pressable.dart';

/// 图库条总高度（含上下留白）
const double kLibraryStripHeight = 96;

class LibraryStrip extends ConsumerWidget {
  const LibraryStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final images = ref.watch(imagesProvider);
    final settings = ref.watch(settingsProvider);
    final size = settings.libraryThumbSize
        .toDouble()
        .clamp(44.0, 84.0)
        .toDouble();
    final active = images.active;

    return Container(
      height: kLibraryStripHeight,
      decoration: BoxDecoration(
        color: t.bg,
        border: Border(top: BorderSide(color: t.line)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 148,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    tr(context, '{0} 张照片', [images.count]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: context.fs(fsLabel),
                      fontWeight: FontWeight.w500,
                      color: t.text2,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    active?.name ?? '',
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
          ),
          Container(width: 1, height: 52, color: t.line),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              itemCount: images.items.length,
              separatorBuilder: (context, index) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final item = images.items[index];
                return _Thumb(
                  item: item,
                  size: size,
                  active: item.id == images.activeId,
                  onTap: () =>
                      ref.read(imagesProvider.notifier).select(item.id),
                  onMenu: (position) => _openMenu(context, ref, item, position),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _openMenu(
    BuildContext context,
    WidgetRef ref,
    ImageItem item,
    Offset position,
  ) {
    ref.read(ctxMenuProvider.notifier).open(position.dx, position.dy, [
      CtxMenuItem(
        label: tr(context, '在文件夹中显示'),
        icon: LucideIcons.folderOpen,
        action: () => platform.revealInFolder(item.path),
      ),
      const CtxMenuItem.divider(),
      CtxMenuItem(
        label: tr(context, '从项目中移除'),
        icon: LucideIcons.trash2,
        danger: true,
        action: () => ref.read(workspaceProvider.notifier).removeImage(item.id),
      ),
    ]);
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({
    required this.item,
    required this.size,
    required this.active,
    required this.onTap,
    required this.onMenu,
  });

  final ImageItem item;
  final double size;
  final bool active;
  final VoidCallback onTap;
  final ValueChanged<Offset> onMenu;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final thumb = item.thumb;
    return GestureDetector(
      onSecondaryTapDown: (details) => onMenu(details.globalPosition),
      child: Pressable(
        onTap: onTap,
        tooltip: item.name,
        pressedScale: 0.96,
        builder: (context, hovered, _) => AnimatedContainer(
          duration: durHover,
          curve: easeSoft,
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: t.raised,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: active ? t.accent : (hovered ? t.lineStrong : t.line),
              width: active ? 2 : 1,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (thumb != null)
                  Image.memory(
                    thumb,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    filterQuality: FilterQuality.medium,
                  )
                else
                  Center(
                    child: AppIcon(LucideIcons.image, size: 16, color: t.text3),
                  ),
                if (item.missing)
                  ColoredBox(
                    color: const Color(0x99000000),
                    child: Center(
                      child: AppIcon(
                        LucideIcons.imageOff,
                        size: 16,
                        color: t.danger,
                      ),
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
