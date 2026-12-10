//! 合成、预览、导出、缩略图、SVG 栅格化、素材入库。
//!
//! 请求一律是 camelCase 的 JSON 字符串（字段名与 V1 落盘格式一致），
//! 像素与编码后的字节走 `Vec<u8>`。合成带缓存：拖滑杆时只有「画图层」
//! 这一步重算，解码 / 几何取样 / 像素调节的结果按输入键复用。

use crate::core::compose::{self, AssetSource, ExportFormat, ExportRequest, RenderRequest};
use crate::core::types::{Adjustments, Crop, WatermarkLayer};
use crate::core::{asset, svg, thumb};
use anyhow::{anyhow, Result};
use serde::Deserialize;

/// 预览位图：直通（非预乘）RGBA8，行优先
pub struct PreviewPayload {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
    /// 几何信息 JSON：`{ width, height, photoX, photoY, photoW, photoH, boxes }`
    pub info: String,
}

/// 导出的成片
pub struct ExportPayload {
    pub bytes: Vec<u8>,
    pub width: u32,
    pub height: u32,
}

/// 栅格化后的 SVG
pub struct RasterizedSvg {
    pub png: Vec<u8>,
    pub width: u32,
    pub height: u32,
    pub aspect: f64,
}

/// 压到可入库体积的素材
pub struct StorableAsset {
    pub bytes: Vec<u8>,
    pub mime: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", default)]
#[flutter_rust_bridge::frb(ignore)]
struct AssetDto {
    id: String,
    path: String,
}

impl Default for AssetDto {
    fn default() -> Self {
        AssetDto {
            id: String::new(),
            path: String::new(),
        }
    }
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase", default)]
#[flutter_rust_bridge::frb(ignore)]
struct RenderDto {
    source: String,
    crop: Option<Crop>,
    adjustments: Adjustments,
    layers: Vec<WatermarkLayer>,
    assets: Vec<AssetDto>,
    /// 照片长边上限（像素）；0 = 原图尺寸
    max_size: u32,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", default)]
#[flutter_rust_bridge::frb(ignore)]
struct ExportDto {
    source: String,
    crop: Option<Crop>,
    adjustments: Adjustments,
    layers: Vec<WatermarkLayer>,
    assets: Vec<AssetDto>,
    long_edge: u32,
    quality: u32,
    format: String,
    keep_exif: bool,
}

impl Default for ExportDto {
    fn default() -> Self {
        ExportDto {
            source: String::new(),
            crop: None,
            adjustments: Adjustments::default(),
            layers: Vec::new(),
            assets: Vec::new(),
            long_edge: 0,
            quality: 90,
            format: "jpg".into(),
            keep_exif: true,
        }
    }
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase", default)]
#[flutter_rust_bridge::frb(ignore)]
struct ThumbDto {
    source: String,
    crop: Option<Crop>,
    layers: Vec<WatermarkLayer>,
    assets: Vec<AssetDto>,
    long_edge: u32,
}

fn assets_of(list: &[AssetDto]) -> Vec<AssetSource> {
    list.iter()
        .map(|a| AssetSource {
            id: a.id.clone(),
            path: a.path.clone(),
        })
        .collect()
}

/// 合成一张预览位图。
///
/// `request`：`{ source, crop, adjustments, layers, assets, maxSize }`
pub async fn render_preview(request: String) -> Result<PreviewPayload> {
    let dto: RenderDto = serde_json::from_str(&request)?;
    let out = compose::preview(&RenderRequest {
        source: dto.source,
        crop: dto.crop,
        adjustments: dto.adjustments,
        layers: dto.layers,
        assets: assets_of(&dto.assets),
        max_size: dto.max_size,
    })
    .ok_or_else(|| anyhow!("预览合成失败：源图读不到或已损坏"))?;
    Ok(PreviewPayload {
        width: out.width,
        height: out.height,
        rgba: out.rgba,
        info: serde_json::to_string(&out.info)?,
    })
}

/// 导出成片。
///
/// `request`：`{ source, crop, adjustments, layers, assets, longEdge, quality, format, keepExif }`。
/// `format` 为 `"jpg"` / `"png"`；`keepExif` 只对 JPG 生效。
pub async fn export_image(request: String) -> Result<ExportPayload> {
    let dto: ExportDto = serde_json::from_str(&request)?;
    let format = match dto.format.as_str() {
        "png" => ExportFormat::Png,
        "jpg" | "jpeg" => ExportFormat::Jpg,
        other => return Err(anyhow!("不支持的导出格式：{other}")),
    };
    let out = compose::export(&ExportRequest {
        source: dto.source,
        crop: dto.crop,
        adjustments: dto.adjustments,
        layers: dto.layers,
        assets: assets_of(&dto.assets),
        long_edge: dto.long_edge,
        quality: dto.quality,
        format,
        keep_exif: dto.keep_exif,
    })
    .ok_or_else(|| anyhow!("导出失败：源图读不到或已损坏"))?;
    Ok(ExportPayload {
        bytes: out.bytes,
        width: out.width,
        height: out.height,
    })
}

/// 几何缩略图（裁剪 + 边框 / 背景，不含调色与定位图层），JPEG 字节。
///
/// `request`：`{ source, crop, layers, assets, longEdge }`
pub async fn compose_thumb(request: String) -> Result<Vec<u8>> {
    let dto: ThumbDto = serde_json::from_str(&request)?;
    thumb::compose_thumb(
        &dto.source,
        dto.crop.as_ref(),
        &dto.layers,
        &assets_of(&dto.assets),
        dto.long_edge,
    )
    .ok_or_else(|| anyhow!("缩略图合成失败：源图读不到或已损坏"))
}

/// 纯照片缩略图（无裁剪、无图层），JPEG 字节
pub async fn photo_thumb(source: String, long_edge: u32) -> Result<Vec<u8>> {
    thumb::photo_thumb(&source, long_edge)
        .ok_or_else(|| anyhow!("缩略图合成失败：源图读不到或已损坏"))
}

/// 模板卡片封面：长边不超过 `max_edge` 的 JPEG（透明像素先铺白）
pub async fn cover(source: String, max_edge: u32) -> Result<Vec<u8>> {
    thumb::cover(&source, max_edge).ok_or_else(|| anyhow!("封面合成失败：源图读不到或已损坏"))
}

/// SVG 栅格化到长边 `target_long`（小图不放大），PNG 字节 + 尺寸 + 宽高比
pub async fn rasterize_svg(bytes: Vec<u8>, target_long: u32) -> Result<RasterizedSvg> {
    let out = svg::rasterize_svg(&bytes, target_long)
        .ok_or_else(|| anyhow!("SVG 解析失败：内容不是有效的 SVG"))?;
    Ok(RasterizedSvg {
        png: out.png,
        width: out.width,
        height: out.height,
        aspect: out.aspect,
    })
}

/// 把素材压到可入库的体积（长边与质量按 V1 的阶梯逐级降，带透明通道的保持 PNG）
pub async fn storable_asset(bytes: Vec<u8>, mime: String) -> Result<StorableAsset> {
    let out = asset::storable_asset(&bytes, &mime);
    Ok(StorableAsset {
        bytes: out.bytes,
        mime: out.mime.to_string(),
    })
}

/// 清空合成缓存（切换项目 / 退出时调用，避免旧图占着内存）
pub async fn clear_render_cache() {
    compose::clear_cache();
}
