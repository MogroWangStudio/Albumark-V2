// Rust 核心的启动与统一入口。
//
// 生成的桥接代码在 lib/src/rust/ 下（flutter_rust_bridge_codegen 产物，勿手改）。
// 这里只做三件事：初始化、导出业务侧用到的调用、兜住启动失败。

import 'dart:convert';
import 'dart:typed_data';

import 'package:albumark/src/rust/api/archive.dart' as archive;
import 'package:albumark/src/rust/api/exif.dart' as exif;
import 'package:albumark/src/rust/api/fonts.dart' as fonts;
import 'package:albumark/src/rust/api/layout.dart' as layout;
import 'package:albumark/src/rust/api/meta.dart' as meta;
import 'package:albumark/src/rust/api/render.dart' as render;
import 'package:albumark/src/rust/api/render.dart'
    show ExportPayload, PreviewPayload, RasterizedSvg, StorableAsset;
import 'package:albumark/src/rust/api.dart' as core;
import 'package:albumark/src/rust/frb_generated.dart';

export 'package:albumark/src/rust/api/render.dart'
    show ExportPayload, PreviewPayload, RasterizedSvg, StorableAsset;

bool _ready = false;

/// 初始化 Rust 核心。应用启动时调用一次；重复调用是空操作。
Future<void> initCore() async {
  if (_ready) return;
  await RustLib.init();
  _ready = true;
}

bool get coreReady => _ready;

/// 核心库版本（与 pubspec.yaml / Cargo.toml 同步）
Future<String> coreVersion() => core.coreVersion();

/* ------------------------------------------------------------------ 路径 */

/// 平台路径：`{ exeDir, exePath, appDataDir }`（取不到的字段为 null）
Future<PlatformPaths> platformPaths() async {
  final json =
      jsonDecode(await archive.platformPaths()) as Map<String, Object?>;
  return PlatformPaths(
    exeDir: json['exeDir'] as String?,
    exePath: json['exePath'] as String?,
    appDataDir: json['appDataDir'] as String?,
  );
}

class PlatformPaths {
  const PlatformPaths({this.exeDir, this.exePath, this.appDataDir});

  final String? exeDir;
  final String? exePath;
  final String? appDataDir;
}

/// 数据根（`AlbumarkData`）：设置里选的数据目录优先，其次可执行文件所在目录
/// （便携版），最后系统应用数据目录。三个候选都为空时返回 null。
Future<String?> dataRoot({String? settingsDataDir}) =>
    archive.dataRoot(settingsDataDir: settingsDataDir);

String sanitizeDirName(String raw) => archive.sanitizeDirName(raw: raw);

Future<void> deletePath(String path, {required bool useTrash}) =>
    archive.deletePath(path: path, useTrash: useTrash);

/* ------------------------------------------------------------------ 归档 */

/// `{ files, bytes }`
Future<({int files, int bytes})> statFolder(String root) async {
  final json =
      jsonDecode(await archive.statFolder(root: root)) as Map<String, Object?>;
  return (
    files: (json['files'] as num).toInt(),
    bytes: (json['bytes'] as num).toInt(),
  );
}

Future<int> zipFolder({required String root, required String out}) =>
    archive.zipFolder(root: root, out: out);

Future<int> zipFolders({
  required List<({String name, String path})> roots,
  required String out,
}) => archive.zipFolders(
  roots: jsonEncode([
    for (final r in roots) {'name': r.name, 'path': r.path},
  ]),
  out: out,
);

/// 单项目归档探测：`{ prefix, manifest }` 或 null
Future<({String prefix, String manifest})?> probeZipManifest(
  String zipPath,
) async {
  final raw = await archive.probeZipManifest(zipPath: zipPath);
  if (raw == 'null') return null;
  final json = jsonDecode(raw) as Map<String, Object?>;
  return (
    prefix: json['prefix'] as String,
    manifest: json['manifest'] as String,
  );
}

/// 批量归档探测：`[{ prefix, manifest }]`
Future<List<({String prefix, String manifest})>> probeZipBatch(
  String zipPath,
) async {
  final raw = await archive.probeZipBatch(zipPath: zipPath);
  final list = jsonDecode(raw) as List;
  return [
    for (final e in list)
      (
        prefix: (e as Map)['prefix'] as String,
        manifest: e['manifest'] as String,
      ),
  ];
}

Future<int> unzipTo({
  required String zipPath,
  required String dest,
  String prefix = '',
  String? manifest,
}) => archive.unzipTo(
  zipPath: zipPath,
  dest: dest,
  prefix: prefix,
  manifest: manifest,
);

/// 存储占用报告（JSON 字符串，结构见 core/storage.rs 的 StorageReport）
Future<String> storageReport({
  required String root,
  required List<({String path, String name})> dirs,
}) => archive.storageReport(
  root: root,
  dirs: jsonEncode([
    for (final d in dirs) {'path': d.path, 'name': d.name},
  ]),
);

/* ------------------------------------------------------------------ 元数据 */

/// 扫描目录下的可导入图片（JSON ScannedImage[]）
Future<String> scanImages({required String dir, required bool recursive}) =>
    meta.scanImages(dir: dir, recursive: recursive);

/// 单个文件的描述（JSON ScannedImage 或 "null"）
Future<String> describeImage(String path) => meta.describeImage(path: path);

Future<String?> sniffFormat(List<int> bytes) => meta.sniffFormat(bytes: bytes);

Future<bool> isImportableImage(String name) =>
    meta.isImportableImage(name: name);

String aspectLabel(double w, double h) => meta.aspectLabel(w: w, h: h);

Future<String> codeOfBytes(List<int> bytes) => meta.codeOfBytes(bytes: bytes);

Future<String> codeOfFile(String path) => meta.codeOfFile(path: path);

/* ------------------------------------------------------------------ EXIF */

Future<String> readExif(String path) => exif.readExif(path: path);

Future<String> sampleExif() => exif.sampleExif();

String exifSummaryLine(String? exifJson) =>
    exif.exifSummaryLine(exifJson: exifJson);

Future<String> tokenDefs() => exif.tokenDefs();

String resolveTokens(String text, {String? exifJson, String? fileName}) =>
    exif.resolveTokens(text: text, exifJson: exifJson, fileName: fileName);

String missingTokens(String text, {String? exifJson, String? fileName}) =>
    exif.missingTokens(text: text, exifJson: exifJson, fileName: fileName);

String eqFocalNote(String text, {String? exifJson}) =>
    exif.eqFocalNote(text: text, exifJson: exifJson);

/* ------------------------------------------------------------------ 字体 */

Future<String> listSystemFonts() => fonts.listSystemFonts();

Future<bool> hasFontFamily(String name) => fonts.hasFontFamily(name: name);

/* ------------------------------------------------------------------ 版式 */

Future<String> layerBoxes({
  required String layersJson,
  required double imgW,
  required double imgH,
}) => layout.layerBoxes(layersJson: layersJson, imgW: imgW, imgH: imgH);

Future<String> measureLayer({
  required String layerJson,
  required String layersJson,
  required double imgW,
  required double imgH,
}) => layout.measureLayer(
  layerJson: layerJson,
  layersJson: layersJson,
  imgW: imgW,
  imgH: imgH,
);

String layerHandles(String boxJson, double rotateDist) =>
    layout.layerHandles(boxJson: boxJson, rotateDist: rotateDist);

bool hitTest(String boxJson, double px, double py) =>
    layout.hitTest(boxJson: boxJson, px: px, py: py);

Future<String> textMetrics({
  required String layerJson,
  required double imgW,
  required double imgH,
}) => layout.textMetrics(layerJson: layerJson, imgW: imgW, imgH: imgH);

Future<String> layerPivot({
  required String layerJson,
  required String layersJson,
  required double imgW,
  required double imgH,
}) => layout.layerPivot(
  layerJson: layerJson,
  layersJson: layersJson,
  imgW: imgW,
  imgH: imgH,
);

String anchorPoint(String anchor, double imgW, double imgH) =>
    layout.anchorPoint(anchor: anchor, imgW: imgW, imgH: imgH);

List<double> cropRotRange() => layout.cropRotRange();

String transformedSize(double w, double h, {String? cropJson}) =>
    layout.transformedSize(w: w, h: h, cropJson: cropJson);

double cropRot(String? cropJson) => layout.cropRot(cropJson: cropJson);

/* ------------------------------------------------------------------ 渲染 */

Future<PreviewPayload> renderPreview(String request) =>
    render.renderPreview(request: request);

Future<ExportPayload> exportImage(String request) =>
    render.exportImage(request: request);

Future<Uint8List> composeThumb(String request) =>
    render.composeThumb(request: request);

Future<Uint8List> photoThumb(String source, int longEdge) =>
    render.photoThumb(source: source, longEdge: longEdge);

Future<Uint8List> cover(String source, int maxEdge) =>
    render.cover(source: source, maxEdge: maxEdge);

Future<RasterizedSvg> rasterizeSvg(List<int> bytes, int targetLong) =>
    render.rasterizeSvg(bytes: bytes, targetLong: targetLong);

Future<StorableAsset> storableAsset(List<int> bytes, String mime) =>
    render.storableAsset(bytes: bytes, mime: mime);

Future<void> clearRenderCache() => render.clearRenderCache();
