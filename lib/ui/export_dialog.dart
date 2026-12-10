// 导出对话框：格式 / 质量 / 长边 / 去向，进度与结果都在同一个面板里。
//
// 真正的导出在 export_store 里（Rust 逐张合成、落盘、按需打 ZIP），这里只负责
// 把选项摆出来、显示进度，并在完成后给出「打开文件夹」。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n/i18n.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/scale.dart';
import '../core/theme/tokens.dart';
import '../state/export_store.dart';
import '../state/images_store.dart';
import 'icons.dart';
import 'primitives/app_button.dart';
import 'primitives/app_dialog.dart';
import 'primitives/app_segment.dart';
import 'primitives/app_slider.dart';

/// 打开导出面板；关闭时清掉上一次的进度与结果
Future<void> showExportDialog(BuildContext context) => showAppDialog<void>(
  context: context,
  title: tr(context, '导出照片'),
  width: 460,
  builder: (ctx) => const _ExportPanel(),
);

class _ExportPanel extends ConsumerWidget {
  const _ExportPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final state = ref.watch(exportProvider);
    final store = ref.read(exportProvider.notifier);
    final count = ref.watch(imagesProvider).count;

    if (state.phase == ExportPhase.running) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: state.progress,
              minHeight: 6,
              backgroundColor: t.hover,
              valueColor: AlwaysStoppedAnimation<Color>(t.accent),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            tr(context, '正在导出 {0} / {1}', [state.done, state.total]),
            style: TextStyle(
              fontSize: context.fs(fsBody),
              fontWeight: FontWeight.w500,
              color: t.text,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            state.current,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: monoStyle(
              context,
              size: context.fs(fsCaption),
            ).copyWith(color: t.text3),
          ),
        ],
      );
    }

    if (state.phase == ExportPhase.done) {
      final path = state.resultPath;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              AppIcon(LucideIcons.circleCheck, size: 18, color: t.ok),
              const SizedBox(width: 8),
              Text(
                tr(context, '已导出 {0} 张照片', [state.total]),
                style: TextStyle(
                  fontSize: context.fs(fsBody),
                  fontWeight: FontWeight.w500,
                  color: t.text,
                ),
              ),
            ],
          ),
          if (path != null) ...[
            const SizedBox(height: 8),
            Text(
              path,
              maxLines: 3,
              style: monoStyle(
                context,
                size: context.fs(fsCaption),
              ).copyWith(color: t.text3),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (path != null)
                AppButton(
                  icon: LucideIcons.folderOpen,
                  onPressed: store.openResult,
                  child: Text(tr(context, '打开文件夹')),
                ),
              const SizedBox(width: 8),
              AppButton(
                variant: AppButtonVariant.primary,
                onPressed: () {
                  store.reset();
                  Navigator.of(context).pop();
                },
                child: Text(tr(context, '完成')),
              ),
            ],
          ),
        ],
      );
    }

    final jpg = state.format == ExportFormat.jpg;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr(context, '将导出当前项目的 {0} 张照片', [count]),
          style: TextStyle(fontSize: context.fs(fsBody), color: t.text2),
        ),
        const SizedBox(height: 16),
        _Label(text: tr(context, '格式')),
        const SizedBox(height: 6),
        AppSegment<ExportFormat>(
          options: [
            AppSegmentOption(
              value: ExportFormat.jpg,
              label: tr(context, 'JPG'),
            ),
            AppSegmentOption(
              value: ExportFormat.png,
              label: tr(context, 'PNG'),
            ),
          ],
          value: state.format,
          onChanged: store.setFormat,
        ),
        const SizedBox(height: 14),
        AppSlider(
          label: tr(context, '质量'),
          value: state.quality.toDouble(),
          min: 60,
          max: 100,
          step: 1,
          disabled: !jpg,
          format: (value) => value.round().toString(),
          onChanged: (value) => store.setQuality(value.round()),
        ),
        const SizedBox(height: 8),
        _Label(text: tr(context, '长边上限')),
        const SizedBox(height: 6),
        AppSegment<int>(
          options: [
            AppSegmentOption(value: 0, label: tr(context, '原图')),
            const AppSegmentOption(value: 2048, label: '2048'),
            const AppSegmentOption(value: 4096, label: '4096'),
          ],
          value: state.longEdge,
          onChanged: store.setLongEdge,
        ),
        const SizedBox(height: 14),
        _Label(text: tr(context, '去向')),
        const SizedBox(height: 6),
        AppSegment<ExportMode>(
          options: [
            AppSegmentOption(
              value: ExportMode.folder,
              label: tr(context, '文件夹'),
            ),
            AppSegmentOption(value: ExportMode.zip, label: tr(context, 'ZIP')),
            AppSegmentOption(value: ExportMode.share, label: tr(context, '分享')),
          ],
          value: state.mode,
          onChanged: store.setMode,
        ),
        const SizedBox(height: 20),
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
              icon: LucideIcons.download,
              onPressed: count == 0 ? null : store.run,
              child: Text(tr(context, '开始导出')),
            ),
          ],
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
