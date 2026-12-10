// 导出：对应 V1 的 src/stores/export.ts + src/core/exporter.ts。
//
// V1 在 Worker 池里并行渲染、结果攒成「文件名 → 字节」的 Map，最后在内存里
// 打成 ZIP。V2 的合成在 Rust 里做，成片逐张落盘后就把字节丢掉——50MP 的照片
// 攒在内存里等打包，安卓上必崩。

import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/bridge.dart' as bridge;
import '../core/fs.dart' as fs;
import '../core/i18n/i18n.dart';
import '../core/models/adjustments.dart';
import '../core/models/crop.dart';
import '../core/models/image.dart';
import '../core/models/watermark.dart';
import '../core/platform.dart' as platform;
import 'adjust_store.dart';
import 'images_store.dart';
import 'toast_store.dart';
import 'watermark_store.dart';

/// 输出格式：JPG（有损，质量生效）或 PNG（无损）
enum ExportFormat { jpg, png }

/// 导出方式
enum ExportMode { zip, folder, share }

/// 导出范围：全部照片 / 手动勾选的子集
enum ExportScope { all, picked }

enum ExportPhase { idle, running, done }

/// 大小预估的抽样张数
const int exportSampleCount = 5;

class ExportState {
  const ExportState({
    this.quality = 90,
    this.longEdge = 0,
    this.pattern = '{name}',
    this.format = ExportFormat.jpg,
    this.mode = ExportMode.zip,
    this.keepExif = true,
    this.scope = ExportScope.all,
    this.picked = const {},
    this.phase = ExportPhase.idle,
    this.done = 0,
    this.total = 0,
    this.current = '',
    this.errors = const [],
    this.resultPath,
    this.sharePaths = const [],
    this.estimate,
    this.estimating = false,
  });

  final int quality;

  /// 照片长边上限（像素）；0 = 原始尺寸
  final int longEdge;

  /// 文件名模板：`{name}` / `{index}` / `{date}` + EXIF 令牌
  final String pattern;
  final ExportFormat format;
  final ExportMode mode;

  /// JPG 导出保留源照片 EXIF（方向、尺寸已按导出结果校正；缩略图不带出）
  final bool keepExif;

  final ExportScope scope;

  /// 自选勾选的照片 id（scope = picked 时生效；会话级状态，不持久化）
  final Set<String> picked;

  final ExportPhase phase;
  final int done;
  final int total;

  /// 正在处理的文件名
  final String current;
  final List<String> errors;

  /// 导出结果的位置：ZIP 文件路径 / 目标文件夹
  final String? resultPath;

  /// 分享模式导出结果的文件路径，完成后可再次调起分享面板
  final List<String> sharePaths;

  /// 预估总字节数；null = 估不出来
  final int? estimate;
  final bool estimating;

  double get progress => total == 0 ? 0 : done / total;

  int get pickedCount => picked.length;

  ExportState copyWith({
    int? quality,
    int? longEdge,
    String? pattern,
    ExportFormat? format,
    ExportMode? mode,
    bool? keepExif,
    ExportScope? scope,
    Set<String>? picked,
    ExportPhase? phase,
    int? done,
    int? total,
    String? current,
    List<String>? errors,
    String? resultPath,
    List<String>? sharePaths,
    int? estimate,
    bool? estimating,
    bool clearResultPath = false,
    bool clearEstimate = false,
  }) => ExportState(
    quality: quality ?? this.quality,
    longEdge: longEdge ?? this.longEdge,
    pattern: pattern ?? this.pattern,
    format: format ?? this.format,
    mode: mode ?? this.mode,
    keepExif: keepExif ?? this.keepExif,
    scope: scope ?? this.scope,
    picked: picked ?? this.picked,
    phase: phase ?? this.phase,
    done: done ?? this.done,
    total: total ?? this.total,
    current: current ?? this.current,
    errors: errors ?? this.errors,
    resultPath: clearResultPath ? null : (resultPath ?? this.resultPath),
    sharePaths: sharePaths ?? this.sharePaths,
    estimate: clearEstimate ? null : (estimate ?? this.estimate),
    estimating: estimating ?? this.estimating,
  );
}

/// 一次导出用到的全部配置（真实导出与大小估算共用同一份）
typedef _Payload = ({
  List<WatermarkLayer> layers,
  Adjustments adjustments,
  Map<String, Adjustments> perImage,
  Map<String, Crop> crops,
  Map<String, List<WatermarkLayer>> perImageLayers,
  List<({String id, String path})> assets,
  int quality,
  int longEdge,
  String pattern,
  ExportFormat format,
  bool keepExif,
});

final exportProvider = NotifierProvider<ExportStore, ExportState>(
  ExportStore.new,
);

class ExportStore extends Notifier<ExportState> {
  /// 预估序号：设置连改时晚到的旧结果不再写回
  int _estimateSeq = 0;

  @override
  ExportState build() => const ExportState();

  /* ---------- 设置 ---------- */

  void setQuality(int value) =>
      state = state.copyWith(quality: value.clamp(1, 100));

  void setLongEdge(int value) =>
      state = state.copyWith(longEdge: value < 0 ? 0 : value);

  void setPattern(String value) => state = state.copyWith(pattern: value);

  void setFormat(ExportFormat value) => state = state.copyWith(format: value);

  void setMode(ExportMode value) => state = state.copyWith(mode: value);

  void setKeepExif(bool value) => state = state.copyWith(keepExif: value);

  void setScope(ExportScope value) => state = state.copyWith(scope: value);

  /* ---------- 自选范围 ---------- */

  /// 勾选 / 取消一张照片
  void togglePick(String id) {
    final next = {...state.picked};
    if (!next.remove(id)) next.add(id);
    state = state.copyWith(picked: next);
  }

  /// 切到自选时的默认：先全选，用户再取消不要的，比从零勾选省力
  void pickAll() {
    state = state.copyWith(
      picked: {for (final i in ref.read(imagesProvider).items) i.id},
    );
  }

  /// 清空自选勾选（取消全选按钮；框选弹窗的替换式应用也走这里）
  void clearPick() => state = state.copyWith(picked: const {});

  /// 整批替换自选集合：框选弹窗确认后应用
  void setPicked(Set<String> ids) => state = state.copyWith(picked: {...ids});

  /// 范围内的照片列表（自选时按勾选过滤）
  List<ImageItem> _scopedItems() {
    final items = ref.read(imagesProvider).items;
    if (state.scope != ExportScope.picked) return items;
    return [
      for (final i in items)
        if (state.picked.contains(i.id)) i,
    ];
  }

  /* ---------- 载荷 ---------- */

  Future<_Payload> _buildPayload() async {
    final wm = ref.read(watermarkProvider.notifier);
    final adjust = ref.read(adjustProvider);
    // 素材按「全局 + 各照片独立水印」引用的并集收集
    final perImageLayers = wm.perImageSnapshot();
    final layers = wm.plainLayers();
    final assets = await wm.assetPayloads([
      ...layers,
      ...perImageLayers.values.expand((list) => list),
    ]);
    // 设置一并拍平：导出途中再改设置不应该让前后几张照片用不同参数
    return (
      layers: layers,
      adjustments: adjust.values,
      perImage: adjust.perImage,
      crops: adjust.crops,
      perImageLayers: perImageLayers,
      assets: assets,
      quality: state.quality,
      longEdge: state.longEdge,
      pattern: state.pattern,
      format: state.format,
      keepExif: state.keepExif,
    );
  }

  /// 渲染一张成片（令牌按这张照片的实际 EXIF 解析）
  Future<Uint8List> _renderItem(ImageItem item, _Payload payload) async {
    // 单独水印的照片用独立图层，其余用全局
    final base = payload.perImageLayers[item.id] ?? payload.layers;
    final exifJson = item.exif == null ? null : jsonEncode(item.exif!.toJson());
    final layers = [
      for (final l in base)
        if (l is TextLayer)
          l.copyWith(
            content: bridge.resolveTokens(
              l.content,
              exifJson: exifJson,
              fileName: item.baseName,
            ),
          )
        else
          l,
    ];
    final out = await bridge.exportImage(
      jsonEncode({
        'source': item.path,
        'crop': payload.crops[item.id]?.toJson(),
        'adjustments': (payload.perImage[item.id] ?? payload.adjustments)
            .toJson(),
        'layers': [for (final l in layers) l.toJson()],
        'assets': [
          for (final a in payload.assets) {'id': a.id, 'path': a.path},
        ],
        'longEdge': payload.longEdge,
        'quality': payload.quality,
        'format': payload.format == ExportFormat.png ? 'png' : 'jpg',
        'keepExif': payload.keepExif,
      }),
    );
    return out.bytes;
  }

  static String _pad(int n, int width) => n.toString().padLeft(width, '0');

  static String _two(int n) => _pad(n, 2);

  /// 文件名：模板替换 → 令牌解析 → 去掉文件系统不认的字符
  String _buildFilename(
    ImageItem item,
    int index,
    int total,
    _Payload payload,
  ) {
    final now = DateTime.now();
    final ds = '${now.year}${_two(now.month)}${_two(now.day)}';
    var name = payload.pattern
        .replaceAll('{name}', item.baseName)
        .replaceAll('{index}', _pad(index + 1, total.toString().length))
        .replaceAll('{date}', ds);
    name = bridge.resolveTokens(
      name,
      exifJson: item.exif == null ? null : jsonEncode(item.exif!.toJson()),
      fileName: item.baseName,
    );
    name = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '-').trim();
    if (name.isEmpty) name = item.baseName;
    return '$name${payload.format == ExportFormat.png ? '.png' : '.jpg'}';
  }

  /// 并行路数的内存上限。
  ///
  /// 单张图的峰值 ≈ 画布 RGBA + 调节用的中间缓冲 ≈ 17 B/px：24MP 一张约 400MB。
  /// 4 路并行在 24MP 上就是 1.6GB，低内存机器与安卓会直接 OOM。按「最大一张」
  /// 的像素数反推安全路数——宁可慢一点，也不要导出到一半崩掉。
  static int _safeConcurrency(List<ImageItem> items, int wanted) {
    final cap = wanted.clamp(1, 4);
    var px = 0;
    for (final it in items) {
      px = math.max(px, math.max(0, it.width) * math.max(0, it.height));
    }
    // 尺寸尚未解析（0）时按 12MP 估；预算取 1GB，给系统留出余量
    final perJobMb = ((px > 0 ? px : 12000000) * 17) / 1e6;
    return math.max(1, math.min(cap, (1000 / perJobMb).floor()));
  }

  /// 逐张渲染并写进 [dir]，返回写出的文件路径（按完成顺序）
  Future<List<String>> _runExport(
    List<ImageItem> items,
    _Payload payload,
    String dir,
  ) async {
    final used = <String>{};
    final written = <String>[];
    var next = 0;
    var finished = 0;

    Future<void> loop() async {
      for (;;) {
        final i = next++;
        if (i >= items.length) return;
        final item = items[i];
        _progress(finished, items.length, item.name);
        try {
          final bytes = await _renderItem(item, payload);
          var name = _buildFilename(item, i, items.length, payload);
          var n = 2;
          while (used.contains(name)) {
            name = name.replaceFirstMapped(
              RegExp(r'\.(jpg|png)$'),
              (m) => '-$n${m[0]}',
            );
            n++;
          }
          used.add(name);
          final target = fs.uniquePath(p.join(dir, name));
          await fs.writeBytes(target, bytes);
          written.add(target);
        } catch (e) {
          state = state.copyWith(
            errors: [
              ...state.errors,
              t('{0}：{1}', [item.name, '$e']),
            ],
          );
        }
        finished++;
        _progress(finished, items.length, item.name);
      }
    }

    final workers = _safeConcurrency(
      items,
      math.max(1, Platform.numberOfProcessors - 1),
    );
    await Future.wait([for (var i = 0; i < workers; i++) loop()]);
    return written;
  }

  void _progress(int done, int total, String current) {
    state = state.copyWith(done: done, total: total, current: current);
  }

  /* ---------- 大小预估：抽样实算 + 压缩率外推 ---------- */

  Future<void> refreshEstimate() async {
    final seq = ++_estimateSeq;
    final list = _scopedItems();
    if (list.isEmpty) {
      state = state.copyWith(estimating: false, clearEstimate: true);
      return;
    }
    state = state.copyWith(estimating: true);
    try {
      final est = await _estimateBytes(list);
      if (seq != _estimateSeq) return;
      state = state.copyWith(
        estimating: false,
        estimate: est,
        clearEstimate: est == null,
      );
    } catch (_) {
      if (seq != _estimateSeq) return;
      state = state.copyWith(estimating: false, clearEstimate: true);
    }
  }

  /// 均匀抽样（不超过 [exportSampleCount] 张）用与真实导出完全相同的管线渲染
  /// 编码，再按「样本输出字节 ÷ 源图字节」的压缩率外推全部范围的总和。范围内
  /// 照片不超过样本数时全量实算、无外推误差。没有可估样本时返回 null。
  Future<int?> _estimateBytes(List<ImageItem> items) async {
    final estimable = [
      for (final i in items)
        if (!i.missing) i,
    ];
    if (estimable.isEmpty) return null;
    final payload = await _buildPayload();
    final stride =
        (estimable.length / math.min(exportSampleCount, estimable.length))
            .ceil();
    var ratioSum = 0.0;
    var samples = 0;
    var srcTotal = 0;
    for (var i = 0; i < estimable.length; i++) {
      final item = estimable[i];
      final src = await fs.fileSize(item.path);
      srcTotal += src;
      if (i % stride != 0) continue;
      final bytes = await _renderItem(item, payload);
      ratioSum += bytes.length / (src > 0 ? src : 1);
      samples++;
    }
    if (samples == 0) return null;
    return (srcTotal * (ratioSum / samples)).round();
  }

  /* ---------- 导出 ---------- */

  Future<void> run() async {
    if (state.phase == ExportPhase.running) return;
    if (ref.read(imagesProvider).items.isEmpty) return;
    state = state.copyWith(
      errors: const [],
      sharePaths: const [],
      clearResultPath: true,
    );

    // 自选范围：只导出勾选的照片（空选在面板上已禁用，这里防御兜底）
    final list = _scopedItems();
    if (list.isEmpty) {
      ref.read(toastProvider.notifier).error(t('没有选择要导出的照片'));
      return;
    }

    final mode = state.mode;
    // 文件夹模式直接写进用户选的目录；ZIP / 分享先落到暂存目录
    String? dir;
    String? stage;
    if (mode == ExportMode.folder) {
      dir = await platform.pickDirectory();
      if (dir == null) return;
    } else {
      stage = await fs.createTempDir('albumark_export_');
    }

    state = state.copyWith(
      phase: ExportPhase.running,
      total: list.length,
      done: 0,
      current: '',
    );

    try {
      final outputs = await _runExport(
        list,
        await _buildPayload(),
        dir ?? stage!,
      );
      if (outputs.isEmpty) {
        state = state.copyWith(phase: ExportPhase.idle);
        ref.read(toastProvider.notifier).error(t('没有照片导出成功'));
        return;
      }

      if (mode == ExportMode.share) {
        state = state.copyWith(sharePaths: outputs);
        try {
          await platform.sharePaths(outputs);
        } catch (_) {
          // 面板被取消或调起失败：照片已导出，可从完成界面再次分享
        }
      } else if (mode == ExportMode.folder) {
        state = state.copyWith(resultPath: dir);
      } else {
        final now = DateTime.now();
        final zipName =
            'Albumark_${now.year}${_two(now.month)}${_two(now.day)}_'
            '${_two(now.hour)}${_two(now.minute)}.zip';
        final target = await platform.pickSavePath(
          suggestedName: zipName,
          filters: const [
            platform.PickFilter(label: 'ZIP', extensions: ['zip']),
          ],
        );
        if (target == null) {
          state = state.copyWith(phase: ExportPhase.idle);
          return;
        }
        await bridge.zipFolder(root: stage!, out: target);
        state = state.copyWith(resultPath: target);
      }
      state = state.copyWith(phase: ExportPhase.done);
      ref
          .read(toastProvider.notifier)
          .success(t('已导出 {0} 张照片', [outputs.length]));
    } catch (e) {
      state = state.copyWith(phase: ExportPhase.idle);
      ref.read(toastProvider.notifier).error(t('导出失败：{0}', ['$e']));
    } finally {
      // 暂存目录只在「分享成功、留着供再次分享」时保留，其余情况用完即删
      if (stage != null && state.sharePaths.isEmpty) {
        await fs.removePath(stage);
      }
    }
  }

  void reset() =>
      state = state.copyWith(phase: ExportPhase.idle, sharePaths: const []);

  /// 完成界面再次调起分享面板（照片仍在暂存目录，无需重新导出）
  Future<void> reshare() async {
    if (state.sharePaths.isEmpty) return;
    try {
      await platform.sharePaths(state.sharePaths);
    } catch (_) {
      ref.read(toastProvider.notifier).error(t('分享失败，请重试'));
    }
  }

  Future<void> openResult() async {
    final path = state.resultPath;
    if (path != null) await platform.revealInFolder(path);
  }
}
