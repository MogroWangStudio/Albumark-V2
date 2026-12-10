// 浮动水印面板：项目级水印的常用项（文字 / 位置 / 字号 / 不透明度 / 颜色）。
//
// 只编辑「第一个文本图层」——V2 的完整图层面板（多图层、边框、背景、图片水印）
// 还在迁移中，这里先把最常用的一条链路打通：改文字，画布立即重渲染。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n/i18n.dart';
import '../core/models/watermark.dart';
import '../core/theme/scale.dart';
import '../core/theme/tokens.dart';
import '../state/images_store.dart';
import '../state/watermark_store.dart';
import 'icons.dart';
import 'primitives/app_button.dart';
import 'primitives/app_slider.dart';
import 'primitives/app_switch.dart';
import 'primitives/pressable.dart';

/// 颜色预设：白 / 黑 / 品牌橙 / 红 / 绿 / 蓝
const List<String> watermarkColors = [
  '#FFFFFF',
  '#000000',
  '#FFA72F',
  '#E5604A',
  '#8FBF6F',
  '#6FA8DC',
];

class WatermarkPanel extends ConsumerStatefulWidget {
  const WatermarkPanel({super.key, this.bottomInset = 0});

  /// 底部图库条让出的高度
  final double bottomInset;

  @override
  ConsumerState<WatermarkPanel> createState() => _WatermarkPanelState();
}

class _WatermarkPanelState extends ConsumerState<WatermarkPanel> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode();

  /// 当前绑定的图层 id：换图层时才把内容写回输入框
  String? _boundId;

  @override
  void initState() {
    super.initState();
    // 首帧后再灌内容：build 期间改 controller 会触发「setState during build」
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncFromState());
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// 输入框跟随图层内容：自己打字时不动光标，外部改动（撤销 / 换项目 / 换照片）才覆盖
  void _syncFromState() {
    if (!mounted) return;
    final layers = ref
        .read(watermarkProvider)
        .effectiveLayers(ref.read(imagesProvider).activeId);
    TextLayer? text;
    for (final layer in layers) {
      if (layer is TextLayer) {
        text = layer;
        break;
      }
    }
    if (text == null) {
      _boundId = null;
      return;
    }
    if (_focus.hasFocus && _boundId == text.id) return;
    if (_boundId == text.id && _text.text == text.content) return;
    _boundId = text.id;
    _text.value = TextEditingValue(
      text: text.content,
      selection: TextSelection.collapsed(offset: text.content.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(watermarkProvider, (previous, next) => _syncFromState());
    ref.listen(imagesProvider, (previous, next) => _syncFromState());

    final t = ThemeTokens.of(context);
    final wm = ref.watch(watermarkProvider);
    final activeId = ref.watch(imagesProvider).activeId;
    final layers = wm.effectiveLayers(activeId);

    TextLayer? text;
    for (final layer in layers) {
      if (layer is TextLayer) {
        text = layer;
        break;
      }
    }

    final layer = text;

    final maxHeight =
        MediaQuery.sizeOf(context).height - widget.bottomInset - 96;

    return Container(
      width: 272,
      constraints: BoxConstraints(
        maxHeight: maxHeight.clamp(220.0, 620.0).toDouble(),
      ),
      decoration: BoxDecoration(
        color: t.panel,
        borderRadius: BorderRadius.circular(rL),
        border: Border.all(color: t.line),
        boxShadow: t.shadowPanel,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 8),
            child: Row(
              children: [
                AppIcon(LucideIcons.brush, size: 15, color: t.accent),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    tr(context, '水印'),
                    style: TextStyle(
                      fontSize: context.fs(fsStudioTitle),
                      fontWeight: FontWeight.w600,
                      color: t.text,
                    ),
                  ),
                ),
                if (layer != null)
                  AppSwitch(
                    value: layer.visible,
                    semanticLabel: tr(context, '显示水印'),
                    onChanged: (on) => ref
                        .read(watermarkProvider.notifier)
                        .update(
                          layer.id,
                          (l) => l is TextLayer ? l.copyWith(visible: on) : l,
                        ),
                  ),
              ],
            ),
          ),
          Container(height: 1, color: t.line),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
              child: layer == null
                  ? _EmptyWatermark(
                      onAdd: () =>
                          ref.read(watermarkProvider.notifier).addText(),
                    )
                  : _Editor(
                      layer: layer,
                      controller: _text,
                      focusNode: _focus,
                      onContent: (value) => ref
                          .read(watermarkProvider.notifier)
                          .update(
                            layer.id,
                            (l) =>
                                l is TextLayer ? l.copyWith(content: value) : l,
                          ),
                      onAnchor: (anchor) {
                        final store = ref.read(watermarkProvider.notifier);
                        store.selectOnly(layer.id);
                        store.positionPreset(anchor);
                      },
                      onScale: (value) => ref
                          .read(watermarkProvider.notifier)
                          .update(
                            layer.id,
                            (l) =>
                                l is TextLayer ? l.copyWith(scale: value) : l,
                          ),
                      onOpacity: (value) => ref
                          .read(watermarkProvider.notifier)
                          .update(
                            layer.id,
                            (l) =>
                                l is TextLayer ? l.copyWith(opacity: value) : l,
                          ),
                      onColor: (value) => ref
                          .read(watermarkProvider.notifier)
                          .update(
                            layer.id,
                            (l) =>
                                l is TextLayer ? l.copyWith(color: value) : l,
                          ),
                      onRemove: () =>
                          ref.read(watermarkProvider.notifier).remove(layer.id),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyWatermark extends StatelessWidget {
  const _EmptyWatermark({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr(context, '这个项目还没有水印。添加一条文字水印后，导出时会自动合成到每张照片上。'),
          style: TextStyle(
            fontSize: context.fs(fsCaption),
            color: t.text3,
            height: 1.6,
          ),
        ),
        const SizedBox(height: 12),
        AppButton(
          variant: AppButtonVariant.primary,
          icon: LucideIcons.plus,
          expand: true,
          onPressed: onAdd,
          child: Text(tr(context, '添加文字水印')),
        ),
      ],
    );
  }
}

class _Editor extends StatelessWidget {
  const _Editor({
    required this.layer,
    required this.controller,
    required this.focusNode,
    required this.onContent,
    required this.onAnchor,
    required this.onScale,
    required this.onOpacity,
    required this.onColor,
    required this.onRemove,
  });

  final TextLayer layer;
  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onContent;
  final ValueChanged<AnchorPreset> onAnchor;
  final ValueChanged<double> onScale;
  final ValueChanged<double> onOpacity;
  final ValueChanged<String> onColor;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: controller,
          focusNode: focusNode,
          minLines: 1,
          maxLines: 3,
          onChanged: onContent,
          style: TextStyle(fontSize: context.fs(fsBody), color: t.text),
          decoration: InputDecoration(
            isDense: true,
            hintText: tr(context, '水印文字'),
            hintStyle: TextStyle(fontSize: context.fs(fsBody), color: t.text3),
            filled: true,
            fillColor: t.raised,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 9,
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
        const SizedBox(height: 14),
        _Label(text: tr(context, '位置')),
        const SizedBox(height: 6),
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 4,
          crossAxisSpacing: 4,
          childAspectRatio: 1.9,
          children: [
            for (final anchor in AnchorPreset.values)
              _AnchorCell(
                anchor: anchor,
                selected: layer.anchor == anchor,
                onTap: () => onAnchor(anchor),
              ),
          ],
        ),
        const SizedBox(height: 14),
        AppSlider(
          label: tr(context, '字号'),
          value: layer.scale,
          min: 1,
          max: 16,
          step: 0.1,
          defaultValue: 3.6,
          format: (value) => value.toStringAsFixed(1),
          onChanged: onScale,
        ),
        const SizedBox(height: 8),
        AppSlider(
          label: tr(context, '不透明度'),
          value: layer.opacity,
          min: 0,
          max: 100,
          step: 1,
          defaultValue: 100,
          format: (value) => '${value.round()}%',
          onChanged: onOpacity,
        ),
        const SizedBox(height: 14),
        _Label(text: tr(context, '颜色')),
        const SizedBox(height: 6),
        Row(
          children: [
            for (final color in watermarkColors) ...[
              _ColorDot(
                color: color,
                selected: layer.color.toUpperCase() == color,
                onTap: () => onColor(color),
              ),
              const SizedBox(width: 8),
            ],
          ],
        ),
        const SizedBox(height: 16),
        AppButton(
          variant: AppButtonVariant.danger,
          size: AppButtonSize.sm,
          icon: LucideIcons.trash2,
          expand: true,
          onPressed: onRemove,
          child: Text(tr(context, '删除这个水印')),
        ),
      ],
    );
  }
}

class _Label extends StatelessWidget {
  const _Label({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Text(
      text,
      style: TextStyle(
        fontSize: context.fs(fsCaption),
        color: t.text3,
        fontWeight: FontWeight.w500,
      ),
    );
  }
}

class _AnchorCell extends StatelessWidget {
  const _AnchorCell({
    required this.anchor,
    required this.selected,
    required this.onTap,
  });

  final AnchorPreset anchor;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Pressable(
      onTap: onTap,
      pressedScale: 0.96,
      semanticLabel: anchor.value,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: durHover,
        curve: easeSoft,
        decoration: BoxDecoration(
          color: selected ? t.accentSoft : (hovered ? t.hover : t.raised),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: selected ? t.accent : t.line),
        ),
        child: Align(
          alignment: Alignment(anchor.col - 1, anchor.row - 1),
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: selected ? t.accent : t.text3,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final value =
        int.tryParse(color.replaceFirst('#', ''), radix: 16) ?? 0xFFFFFF;
    return Pressable(
      onTap: onTap,
      pressedScale: 0.92,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: durHover,
        curve: easeSoft,
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          color: Color(0xFF000000 | value),
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? t.accent : (hovered ? t.lineStrong : t.line),
            width: selected ? 2 : 1,
          ),
        ),
      ),
    );
  }
}
