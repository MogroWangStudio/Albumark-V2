// 预览渲染：把「源照片 + 裁剪 + 调色 + 水印图层」交给 Rust 合成，拿回 RGBA 位图。
//
// 合成在 Rust 侧带缓存（解码 / 几何取样 / 调色结果按输入键复用），这里只做两件事：
// 状态变化时防抖重渲染，以及把 RGBA 转成 dart:ui 的图片交给 RawImage 绘制。

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../core/bridge.dart' as bridge;
import '../core/models/adjustments.dart';
import '../core/models/crop.dart';
import '../core/models/image.dart';
import '../core/models/watermark.dart' hide TextAlign;
import '../core/theme/scale.dart';
import '../core/theme/tokens.dart';
import '../ui/icons.dart';

/// 渲染防抖：拖滑杆时每帧都发请求会把 Rust 侧的缓存打穿
const Duration previewDebounce = Duration(milliseconds: 90);

class PreviewImage extends StatefulWidget {
  const PreviewImage({
    super.key,
    required this.item,
    required this.layers,
    required this.adjustments,
    required this.crop,
    required this.assets,
    required this.maxSize,
  });

  final ImageItem item;
  final List<WatermarkLayer> layers;
  final Adjustments adjustments;
  final Crop? crop;

  /// 图片水印 / 自定义背景用到的素材：id → 渲染用的真实文件
  final List<({String id, String path})> assets;

  /// 长边上限（像素）
  final int maxSize;

  @override
  State<PreviewImage> createState() => _PreviewImageState();
}

class _PreviewImageState extends State<PreviewImage> {
  ui.Image? _image;
  Object? _error;
  bool _loading = false;
  Timer? _debounce;
  int _seq = 0;
  String _key = '';

  @override
  void initState() {
    super.initState();
    _key = _keyOf(widget);
    _schedule();
  }

  @override
  void didUpdateWidget(covariant PreviewImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _keyOf(widget);
    if (next == _key) return;
    _key = next;
    _schedule();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _image?.dispose();
    super.dispose();
  }

  /// 参与渲染的全部输入：变了才重渲染
  String _keyOf(PreviewImage w) {
    final crop = w.crop;
    return [
      w.item.path,
      w.maxSize,
      crop == null ? '' : jsonEncode(crop.toJson()),
      jsonEncode(w.adjustments.toJson()),
      jsonEncode([for (final l in w.layers) l.toJson()]),
      [for (final a in w.assets) '${a.id}:${a.path}'].join(','),
    ].join('|');
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(previewDebounce, _render);
  }

  Future<void> _render() async {
    final seq = ++_seq;
    setState(() => _loading = true);
    try {
      final payload = await bridge.renderPreview(
        jsonEncode({
          'source': widget.item.path,
          'crop': widget.crop?.toJson(),
          'adjustments': widget.adjustments.toJson(),
          'layers': [for (final l in widget.layers) l.toJson()],
          'assets': [
            for (final a in widget.assets) {'id': a.id, 'path': a.path},
          ],
          'maxSize': widget.maxSize,
        }),
      );
      final image = await _decodeRgba(
        payload.rgba,
        payload.width,
        payload.height,
      );
      if (!mounted || seq != _seq) {
        image.dispose();
        return;
      }
      final old = _image;
      setState(() {
        _image = image;
        _error = null;
        _loading = false;
      });
      // 旧图要等这一帧画完再释放，否则画布可能拿到已销毁的句柄
      if (old != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      }
    } catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<ui.Image> _decodeRgba(Uint8List rgba, int width, int height) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      width,
      height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final image = _image;

    if (image == null) {
      if (_error != null) return _ErrorPanel(error: _error!);
      return Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2, color: t.text3),
        ),
      );
    }

    return Stack(
      children: [
        Positioned.fill(
          child: Center(
            child: FittedBox(
              fit: BoxFit.contain,
              child: DecoratedBox(
                decoration: BoxDecoration(boxShadow: t.shadow3),
                child: SizedBox(
                  width: image.width.toDouble(),
                  height: image.height.toDouble(),
                  child: RawImage(
                    image: image,
                    fit: BoxFit.fill,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (_loading)
          Positioned(
            right: 10,
            bottom: 10,
            child: Container(
              width: 18,
              height: 18,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: t.surfaceSolid,
                shape: BoxShape.circle,
                border: Border.all(color: t.line),
              ),
              child: CircularProgressIndicator(
                strokeWidth: 1.6,
                color: t.text3,
              ),
            ),
          ),
      ],
    );
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(LucideIcons.imageOff, size: 26, color: t.text3),
              const SizedBox(height: 10),
              Text(
                '无法预览这张照片',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: context.fs(fsBody),
                  fontWeight: FontWeight.w500,
                  color: t.text,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '$error',
                textAlign: TextAlign.center,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: context.fs(fsCaption),
                  color: t.text3,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
