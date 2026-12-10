// 设置页：外观 / 语言 / 工作区 / 关于。
//
// 全屏页压在舞台上（对应 V1 的 SettingsPage），改任何一项都即时生效：主题、
// 语言、缩放都由 AlbumarkApp 监听 settings 重建整棵树。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/bridge.dart' as bridge;
import '../core/i18n/i18n.dart';
import '../core/models/settings.dart';
import '../core/platform.dart' as platform;
import '../core/theme/app_theme.dart';
import '../core/theme/scale.dart';
import '../core/theme/tokens.dart';
import '../core/version.dart';
import '../state/providers.dart';
import '../state/settings_store.dart';
import 'icons.dart';
import 'primitives/app_button.dart';
import 'primitives/app_segment.dart';
import 'primitives/icon_chip.dart';
import 'primitives/pressable.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final settings = ref.watch(settingsProvider);
    final paths = ref.watch(appPathsProvider);
    final store = ref.read(settingsProvider.notifier);

    return Material(
      color: t.bg,
      child: Column(
        children: [
          Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: t.line)),
            ),
            child: Row(
              children: [
                IconChip(
                  icon: LucideIcons.arrowLeft,
                  tooltip: tr(context, '返回'),
                  onTap: onClose,
                ),
                const SizedBox(width: 10),
                Text(
                  tr(context, '设置'),
                  style: TextStyle(
                    fontSize: context.fs(fsHeading),
                    fontWeight: FontWeight.w600,
                    color: t.text,
                  ),
                ),
                const Spacer(),
                IconChip(
                  icon: LucideIcons.x,
                  tooltip: tr(context, '关闭'),
                  onTap: onClose,
                ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 40),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Section(
                        title: tr(context, '外观'),
                        children: [
                          _ThemeGrid(
                            value: settings.theme,
                            onChanged: (id) => store.update(
                              (current) => current.copyWith(theme: id),
                            ),
                          ),
                          _RowLabel(
                            label: tr(context, '界面缩放'),
                            child: AppSegment<double>(
                              options: [
                                for (final zoom in uiZoomLevels)
                                  AppSegmentOption(
                                    value: zoom,
                                    label: '${(zoom * 100).round()}%',
                                  ),
                              ],
                              value: settings.uiZoom,
                              onChanged: (value) => store.update(
                                (current) => current.copyWith(uiZoom: value),
                              ),
                            ),
                          ),
                          _RowLabel(
                            label: tr(context, '预览质量'),
                            child: AppSegment<PreviewQuality>(
                              wrap: true,
                              small: true,
                              options: [
                                AppSegmentOption(
                                  value: PreviewQuality.adaptive,
                                  label: tr(context, '自适应'),
                                ),
                                AppSegmentOption(
                                  value: PreviewQuality.high,
                                  label: tr(context, '高质量'),
                                ),
                                AppSegmentOption(
                                  value: PreviewQuality.balanced,
                                  label: tr(context, '均衡'),
                                ),
                                AppSegmentOption(
                                  value: PreviewQuality.eco,
                                  label: tr(context, '省电'),
                                ),
                              ],
                              value: settings.previewQuality,
                              onChanged: (value) => store.update(
                                (current) =>
                                    current.copyWith(previewQuality: value),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      _Section(
                        title: tr(context, '语言'),
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final locale in AppLocale.values)
                                _LocaleChip(
                                  label: locale.label,
                                  selected: settings.locale == locale,
                                  onTap: () => store.update(
                                    (current) =>
                                        current.copyWith(locale: locale),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      _Section(
                        title: tr(context, '工作区'),
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      tr(context, '数据根目录'),
                                      style: TextStyle(
                                        fontSize: context.fs(fsLabel),
                                        color: t.text2,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      paths.root ?? tr(context, '不可用（改动只在内存里）'),
                                      maxLines: 2,
                                      style: monoStyle(
                                        context,
                                        size: context.fs(fsCaption),
                                      ).copyWith(color: t.text3),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              AppButton(
                                size: AppButtonSize.sm,
                                icon: LucideIcons.folderOpen,
                                onPressed: paths.root == null
                                    ? null
                                    : () =>
                                          platform.revealInFolder(paths.root!),
                                child: Text(tr(context, '打开文件夹')),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      _Section(
                        title: tr(context, '关于'),
                        children: [
                          _InfoRow(
                            label: tr(context, '版本'),
                            value: 'Albumark V2 · $kVersion',
                          ),
                          FutureBuilder<String>(
                            future: bridge.coreVersion(),
                            builder: (context, snapshot) => _InfoRow(
                              label: tr(context, '内核'),
                              value: snapshot.data ?? '…',
                            ),
                          ),
                          _InfoRow(
                            label: tr(context, '项目'),
                            value: tr(context, '本地优先：照片与清单都存在你自己的文件夹里'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 8),
          child: Text(
            title,
            style: TextStyle(
              fontSize: context.fs(fsCaption),
              color: t.text3,
              fontWeight: FontWeight.w500,
              letterSpacing: 0.04,
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: t.panel,
            borderRadius: BorderRadius.circular(rL),
            border: Border.all(color: t.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const SizedBox(height: 16),
                children[i],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _RowLabel extends StatelessWidget {
  const _RowLabel({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Row(
      children: [
        SizedBox(
          width: 96,
          child: Text(
            label,
            style: TextStyle(fontSize: context.fs(fsLabel), color: t.text2),
          ),
        ),
        Expanded(
          child: Align(alignment: Alignment.centerLeft, child: child),
        ),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 96,
          child: Text(
            label,
            style: TextStyle(fontSize: context.fs(fsLabel), color: t.text2),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: context.fs(fsLabel),
              color: t.text3,
              height: 1.5,
            ),
          ),
        ),
      ],
    );
  }
}

class _ThemeGrid extends StatelessWidget {
  const _ThemeGrid({required this.value, required this.onChanged});

  final AppThemeId value;
  final ValueChanged<AppThemeId> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final id in AppThemeId.values)
          _ThemeCard(id: id, selected: id == value, onTap: () => onChanged(id)),
      ],
    );
  }
}

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({
    required this.id,
    required this.selected,
    required this.onTap,
  });

  final AppThemeId id;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final dark = tokensOf(AppThemeId.dark);
    final light = tokensOf(AppThemeId.light);
    final single = tokensOf(id == AppThemeId.auto ? AppThemeId.dark : id);

    return Pressable(
      onTap: onTap,
      tooltip: tr(context, id.hint),
      pressedScale: 0.98,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: durHover,
        curve: easeSoft,
        width: 148,
        height: 76,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: t.raised,
          borderRadius: BorderRadius.circular(rM),
          border: Border.all(
            color: selected ? t.accent : (hovered ? t.lineStrong : t.line),
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: id == AppThemeId.auto
                    ? Row(
                        children: [
                          Expanded(child: _Swatch(tokens: dark)),
                          Expanded(child: _Swatch(tokens: light)),
                        ],
                      )
                    : _Swatch(tokens: single),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              tr(context, id.label),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: context.fs(fsCaption),
                color: selected ? t.text : t.text2,
                fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.tokens});

  final ThemeTokens tokens;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: tokens.bg,
    child: Padding(
      padding: const EdgeInsets.all(7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 24,
            height: 4,
            decoration: BoxDecoration(
              color: tokens.accent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 5),
          Container(
            width: 38,
            height: 3,
            decoration: BoxDecoration(
              color: tokens.text.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
      ),
    ),
  );
}

class _LocaleChip extends StatelessWidget {
  const _LocaleChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Pressable(
      onTap: onTap,
      pressedScale: 0.98,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: durHover,
        curve: easeSoft,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? t.accentSoft
              : (hovered ? t.hover : Colors.transparent),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? t.accent : (hovered ? t.lineStrong : t.line),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: context.fs(fsLabel),
            color: selected ? t.accent : t.text2,
            fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}
