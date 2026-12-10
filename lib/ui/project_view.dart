// 项目舞台：预览画布 + 照片信息 + 浮动水印面板，空项目时回到导入引导。

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/bridge.dart' as bridge;
import '../core/models/image.dart';
import '../core/models/settings.dart';
import '../core/models/watermark.dart';
import '../core/theme/scale.dart';
import '../core/theme/tokens.dart';
import '../state/adjust_store.dart';
import '../state/images_store.dart';
import '../state/settings_store.dart';
import '../state/watermark_store.dart';
import 'image_import.dart';
import 'import_overlay.dart';
import 'library_strip.dart';
import 'preview_image.dart';
import 'watermark_panel.dart';

class ProjectStage extends ConsumerStatefulWidget {
  const ProjectStage({super.key});

  @override
  ConsumerState<ProjectStage> createState() => _ProjectStageState();
}

class _ProjectStageState extends ConsumerState<ProjectStage> {
  List<({String id, String path})> _assets = const [];
  Timer? _assetTimer;
  String _assetKey = '';

  @override
  void initState() {
    super.initState();
    _scheduleAssets();
  }

  @override
  void dispose() {
    _assetTimer?.cancel();
    super.dispose();
  }

  /// 素材表只随图层 / 背景覆盖变化：其余状态变化靠 key 直接跳过
  void _scheduleAssets() {
    _assetTimer?.cancel();
    _assetTimer = Timer(const Duration(milliseconds: 120), _loadAssets);
  }

  Future<void> _loadAssets() async {
    if (!mounted) return;
    final wm = ref.read(watermarkProvider);
    final activeId = ref.read(imagesProvider).activeId;
    final layers = wm.effectiveLayers(activeId);
    final key = [
      for (final l in layers) l.id,
      wm.assets.length,
      wm.bgOverrides.length,
    ].join(',');
    if (key == _assetKey) return;
    _assetKey = key;
    try {
      final list = await ref
          .read(watermarkProvider.notifier)
          .assetPayloads(layers);
      if (!mounted) return;
      setState(() => _assets = list);
    } catch (_) {
      // 素材读不到只影响图片水印，文字水印照常预览
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(watermarkProvider, (previous, next) => _scheduleAssets());

    final images = ref.watch(imagesProvider);
    final settings = ref.watch(settingsProvider);
    final adjust = ref.watch(adjustProvider);
    final wm = ref.watch(watermarkProvider);
    final item = images.active;

    final stripInset =
        settings.libraryBar == LibraryBarLayout.bottom &&
            images.items.isNotEmpty
        ? kLibraryStripHeight
        : 0.0;

    if (item == null) {
      return ImportOverlay(
        onPick: () => importImages(ref),
        panelBottomInset: stripInset,
      );
    }

    final index = images.items.indexWhere((e) => e.id == item.id) + 1;
    final exifJson = item.exif == null ? null : jsonEncode(item.exif!.toJson());
    final layers = [
      for (final layer in wm.effectiveLayers(item.id))
        if (layer is TextLayer)
          layer.copyWith(
            content: bridge.resolveTokens(
              layer.content,
              exifJson: exifJson,
              fileName: item.baseName,
            ),
          )
        else
          layer,
    ];

    return Stack(
      children: [
        Positioned.fill(
          child: LayoutBuilder(
            builder: (context, box) {
              final dpr = MediaQuery.devicePixelRatioOf(context);
              final maxSize = _previewMaxSize(
                settings.previewQuality,
                settings.previewQualityValue,
                box.maxWidth,
                box.maxHeight - stripInset,
                dpr,
              );
              return Padding(
                padding: EdgeInsets.fromLTRB(24, 16, 24, 16 + stripInset),
                child: PreviewImage(
                  item: item,
                  layers: layers,
                  adjustments: adjust.effectiveFor(item.id),
                  crop: adjust.cropOf(item.id),
                  assets: _assets,
                  maxSize: maxSize,
                ),
              );
            },
          ),
        ),
        Positioned(
          top: 10,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Center(
              child: _ImageInfo(item: item, index: index, total: images.count),
            ),
          ),
        ),
        Positioned(
          top: 12,
          right: 14,
          child: WatermarkPanel(bottomInset: stripInset),
        ),
      ],
    );
  }
}

/// 预览长边：按设置的质量档取上限，再夹到当前视口需要的像素附近
int _previewMaxSize(
  PreviewQuality quality,
  int custom,
  double width,
  double height,
  double dpr,
) {
  final base = switch (quality) {
    PreviewQuality.adaptive => 1400,
    PreviewQuality.ultra => 2400,
    PreviewQuality.high => 1800,
    PreviewQuality.balanced => 1200,
    PreviewQuality.eco => 900,
    PreviewQuality.minimal => 700,
    PreviewQuality.custom => custom,
  };
  final viewport = (math.max(width, height) * dpr).round();
  final target = math.min(base, math.max(viewport, 900));
  return target.clamp(480, 2600).toInt();
}

class _ImageInfo extends StatelessWidget {
  const _ImageInfo({
    required this.item,
    required this.index,
    required this.total,
  });

  final ImageItem item;
  final int index;
  final int total;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final size = item.width > 0 && item.height > 0
        ? '${item.width} × ${item.height}'
        : '';
    final parts = [item.name, if (size.isNotEmpty) size, '$index / $total'];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: t.surfaceSolid.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: t.line),
      ),
      child: Text(
        parts.join('  ·  '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: context.fs(fsCaption),
          color: t.text2,
          height: 1.3,
        ),
      ),
    );
  }
}
