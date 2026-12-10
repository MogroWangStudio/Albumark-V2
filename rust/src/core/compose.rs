//! 合成管线：解码 → 翻转 / 旋转 → 裁剪 → 缩放 → 调节 → 边框 / 背景 → 水印 → 编码。
//!
//! 几何与叠放顺序与 V1 的 `workers/render.worker.ts` 逐式对应。实现上的差别只有
//! 一处：V1 先把「翻转 + 旋转」画进一张包围盒画布、再从那张画布取样到输出
//! （两次重采样，中间多一张全尺寸位图）；这里把「源 → 输出」的变换合成一次
//! 直接取样（一次重采样），数学上等价、画质更好、内存省一半。
//!
//! 预览与导出走同一条路径：预览只是把长边上限压小、并把结果以直通 RGBA
//! 交给界面。所见即所得由「同一条路径」保证，而不是靠两份实现对齐。

use crate::core::adjust;
use crate::core::bg::{
    background_aspect, blur_radius_px, layout_background_frame, paint_border_band, paint_overlay,
    paint_photo_on_background, render_blurred_cover,
};
use crate::core::canvas::{color_or_black, encode_jpeg, encode_png, pixmap_from_rgba8, Canvas};
use crate::core::draw::{draw_layers, AssetMap};
use crate::core::exif_write;
use crate::core::imageio;
use crate::core::layout::measure_layer;
use crate::core::types::{
    Adjustments, BackgroundLayer, BgSource, BorderLayer, Crop, WatermarkLayer,
};
use crate::core::wm_units::wm_unit;
use image::imageops::FilterType;
use image::RgbaImage;
use serde::Serialize;
use std::path::Path;
use std::sync::{Arc, Mutex, MutexGuard, OnceLock};
use std::time::UNIX_EPOCH;
use tiny_skia::Pixmap;

/** 旋转角度范围（度）：整圈可调，下限取 -359 免得与「没转」在数值上混淆 */
pub const CROP_ROT_MIN: f64 = -359.0;
pub const CROP_ROT_MAX: f64 = 360.0;

/* ------------------------------------------------------------------ 请求 */

/** 素材：assetId → 磁盘路径 */
#[derive(Debug, Clone, Default)]
pub struct AssetSource {
    pub id: String,
    pub path: String,
}

/// 一次合成请求
#[derive(Debug, Clone, Default)]
pub struct RenderRequest {
    /// 源图路径
    pub source: String,
    /// 裁剪（归一化到「翻转 + 旋转」后的包围盒）；缺省 = 整图
    pub crop: Option<Crop>,
    pub adjustments: Adjustments,
    pub layers: Vec<WatermarkLayer>,
    pub assets: Vec<AssetSource>,
    /// 照片长边上限（像素）；0 = 原图尺寸
    pub max_size: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ExportFormat {
    Jpg,
    Png,
}

/// 一次导出请求
#[derive(Debug, Clone)]
pub struct ExportRequest {
    pub source: String,
    pub crop: Option<Crop>,
    pub adjustments: Adjustments,
    pub layers: Vec<WatermarkLayer>,
    pub assets: Vec<AssetSource>,
    /// 照片长边上限；0 = 原图尺寸
    pub long_edge: u32,
    /// JPEG 质量 1-100（PNG 忽略）
    pub quality: u32,
    pub format: ExportFormat,
    /// JPEG 时把源图的 EXIF 写回成片
    pub keep_exif: bool,
}

/* ------------------------------------------------------------------ 结果 */

/// 定位图层在输出坐标系里的包围盒（框选 / 拖动手柄用）
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LayerBounds {
    pub id: String,
    pub cx: f64,
    pub cy: f64,
    pub w: f64,
    pub h: f64,
    pub rotation: f64,
}

/// 随像素一起交给界面的几何信息
#[derive(Debug, Clone, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RenderInfo {
    /// 输出位图尺寸
    pub width: u32,
    pub height: u32,
    /// 照片（不含边框环带）在输出位图里的位置与尺寸
    pub photo_x: f64,
    pub photo_y: f64,
    pub photo_w: f64,
    pub photo_h: f64,
    /// 可见的定位图层包围盒（输出坐标系）
    pub boxes: Vec<LayerBounds>,
}

/// 合成结果：预乘位图 + 几何
pub struct Composed {
    pub pixmap: Pixmap,
    pub info: RenderInfo,
}

/// 预览结果：直通（非预乘）RGBA8，行优先
pub struct Preview {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
    pub info: RenderInfo,
}

pub struct Exported {
    pub bytes: Vec<u8>,
    pub width: u32,
    pub height: u32,
}

/* ------------------------------------------------------------------ 缓存 */

/// 渲染缓存。拖动滑杆时每一帧都要重新合成，但解码、几何取样、像素调节
/// 这三步的输入通常没变——缓存它们，交互时每帧只剩「画图层」这一步。
#[derive(Default)]
struct Cache {
    source: Option<(String, Arc<RgbaImage>)>,
    framed: Option<(String, Arc<RgbaImage>)>,
    adjusted: Option<(String, Arc<RgbaImage>)>,
    /// 素材小 LRU：同一套水印在预览 / 导出之间反复用，只解码一次
    assets: Vec<(String, Arc<Pixmap>)>,
}

const ASSET_CACHE_MAX: usize = 12;

static CACHE: OnceLock<Mutex<Cache>> = OnceLock::new();

fn cache() -> MutexGuard<'static, Cache> {
    CACHE
        .get_or_init(|| Mutex::new(Cache::default()))
        .lock()
        .unwrap_or_else(|e| e.into_inner())
}

/// 丢弃全部缓存（导出收尾 / 切换工作区时主动回收内存）
pub fn clear_cache() {
    *cache() = Cache::default();
}

/// 缓存键：路径 + 长度 + 修改时间。同一路径被重写后键会变，不会命中旧图。
fn file_key(path: &Path) -> Option<String> {
    let md = std::fs::metadata(path).ok()?;
    let mtime = md
        .modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    Some(format!("{}|{}|{}", path.display(), md.len(), mtime))
}

pub(crate) fn load_source(path: &str) -> Option<(String, Arc<RgbaImage>)> {
    let key = file_key(Path::new(path))?;
    if let Some((k, v)) = &cache().source {
        if *k == key {
            return Some((k.clone(), v.clone()));
        }
    }
    let img = Arc::new(imageio::decode_file(Path::new(path))?.into_rgba());
    cache().source = Some((key.clone(), img.clone()));
    Some((key, img))
}

pub(crate) fn load_assets(list: &[AssetSource]) -> AssetMap {
    let mut out = AssetMap::new();
    for a in list {
        let Some(key) = file_key(Path::new(&a.path)) else {
            continue;
        };
        let hit = {
            let mut c = cache();
            match c.assets.iter().position(|(k, _)| *k == key) {
                Some(i) => {
                    let v = c.assets[i].1.clone();
                    // 命中即挪到队尾，淘汰从队首取
                    let last = c.assets.len() - 1;
                    c.assets.swap(i, last);
                    Some(v)
                }
                None => None,
            }
        };
        let pix = match hit {
            Some(v) => v,
            None => {
                let Some(src) = imageio::decode_file(Path::new(&a.path)) else {
                    continue;
                };
                let Some(px) = src.to_pixmap() else { continue };
                let px = Arc::new(px);
                let mut c = cache();
                c.assets.push((key, px.clone()));
                if c.assets.len() > ASSET_CACHE_MAX {
                    c.assets.remove(0);
                }
                px
            }
        };
        out.insert(a.id.clone(), pix);
    }
    out
}

/* ------------------------------------------------------------------ 几何 */

fn clamp01(v: f64) -> f64 {
    if v < 0.0 {
        0.0
    } else if v > 1.0 {
        1.0
    } else {
        v
    }
}

/// 裁剪矩形的脏数据兜底：NaN / 无穷一律回到整图，避免尺寸算成 0
fn sanitize_crop(c: Option<&Crop>) -> Option<Crop> {
    let c = c?;
    let fix = |v: f64, d: f64| if v.is_finite() { v } else { d };
    Some(Crop {
        x: fix(c.x, 0.0),
        y: fix(c.y, 0.0),
        w: fix(c.w, 1.0),
        h: fix(c.h, 1.0),
        rot: c.rot.filter(|r| r.is_finite()),
        flip_h: c.flip_h,
        flip_v: c.flip_v,
    })
}

/// 裁剪旋转角（度），钳在 [-359, 360]；0 / NaN 视为未旋转
pub fn crop_rot(c: Option<&Crop>) -> f64 {
    let r = c.and_then(|c| c.rot).unwrap_or(0.0);
    if r == 0.0 || r.is_nan() {
        return 0.0;
    }
    r.clamp(CROP_ROT_MIN, CROP_ROT_MAX)
}

/// 「翻转 + 旋转」后的包围盒尺寸（θ 的轴对齐包围盒）
pub fn transformed_size(w0: f64, h0: f64, c: Option<&Crop>) -> (f64, f64) {
    let rad = crop_rot(c).to_radians();
    let cos = rad.cos().abs();
    let sin = rad.sin().abs();
    (
        (w0 * cos + h0 * sin).round().max(1.0),
        (w0 * sin + h0 * cos).round().max(1.0),
    )
}

/// 渲染几何：与 V1 的 worker 逐式对应
struct Geometry {
    rot: f64,
    flip_h: bool,
    flip_v: bool,
    /// 源图尺寸
    w0: f64,
    h0: f64,
    /// 翻转 + 旋转后的包围盒尺寸
    w1: f64,
    h1: f64,
    /// 裁剪矩形（包围盒像素）
    sx: f64,
    sy: f64,
    sw: f64,
    sh: f64,
    /// 输出照片尺寸
    w: u32,
    h: u32,
}

fn geometry(w0: u32, h0: u32, crop: Option<&Crop>, max_size: u32) -> Geometry {
    let c = sanitize_crop(crop);
    let rot = crop_rot(c.as_ref());
    let flip_h = c.as_ref().and_then(|c| c.flip_h).unwrap_or(false);
    let flip_v = c.as_ref().and_then(|c| c.flip_v).unwrap_or(false);
    let (w0, h0) = (w0 as f64, h0 as f64);
    let (w1, h1) = transformed_size(w0, h0, c.as_ref());
    let (sx, sy, sw, sh) = match &c {
        Some(c) => (
            (clamp01(c.x) * w1).round(),
            (clamp01(c.y) * h1).round(),
            (clamp01(c.w) * w1).round().max(1.0),
            (clamp01(c.h) * h1).round().max(1.0),
        ),
        None => (0.0, 0.0, w1, h1),
    };
    let long = sw.max(sh);
    let scale = if max_size > 0 {
        (max_size as f64 / long).min(1.0)
    } else {
        1.0
    };
    Geometry {
        rot,
        flip_h,
        flip_v,
        w0,
        h0,
        w1,
        h1,
        sx,
        sy,
        sw,
        sh,
        w: (sw * scale).round().max(1.0) as u32,
        h: (sh * scale).round().max(1.0) as u32,
    }
}

/// 裁剪矩形四角逆映射回源图，得到需要取样的源图范围（向外取整 + 留 1px，
/// 双线性取样会读到相邻像素）
fn source_bbox(g: &Geometry) -> Option<(u32, u32, u32, u32)> {
    let rad = (-g.rot).to_radians();
    let (c, s) = (rad.cos(), rad.sin());
    let fx = if g.flip_h { -1.0 } else { 1.0 };
    let fy = if g.flip_v { -1.0 } else { 1.0 };
    let (mut x0, mut y0) = (f64::MAX, f64::MAX);
    let (mut x1, mut y1) = (f64::MIN, f64::MIN);
    for (px, py) in [
        (g.sx, g.sy),
        (g.sx + g.sw, g.sy),
        (g.sx, g.sy + g.sh),
        (g.sx + g.sw, g.sy + g.sh),
    ] {
        let dx = px - g.w1 / 2.0;
        let dy = py - g.h1 / 2.0;
        // R(-θ) 后再翻回去：翻转是自逆的
        let ux = fx * (c * dx - s * dy) + g.w0 / 2.0;
        let uy = fy * (s * dx + c * dy) + g.h0 / 2.0;
        x0 = x0.min(ux);
        y0 = y0.min(uy);
        x1 = x1.max(ux);
        y1 = y1.max(uy);
    }
    let x0 = (x0.floor() - 1.0).clamp(0.0, g.w0) as u32;
    let y0 = (y0.floor() - 1.0).clamp(0.0, g.h0) as u32;
    let x1 = (x1.ceil() + 1.0).clamp(0.0, g.w0) as u32;
    let y1 = (y1.ceil() + 1.0).clamp(0.0, g.h0) as u32;
    if x1 <= x0 || y1 <= y0 {
        return None;
    }
    Some((x0, y0, x1 - x0, y1 - y0))
}

fn extract(src: &RgbaImage, x: u32, y: u32, w: u32, h: u32) -> Option<RgbaImage> {
    let (sw, sh) = src.dimensions();
    if x + w > sw || y + h > sh || w == 0 || h == 0 {
        return None;
    }
    let raw = src.as_raw();
    let stride = sw as usize * 4;
    let mut out = Vec::with_capacity(w as usize * h as usize * 4);
    for row in 0..h {
        let start = (y + row) as usize * stride + x as usize * 4;
        out.extend_from_slice(&raw[start..start + w as usize * 4]);
    }
    RgbaImage::from_raw(w, h, out)
}

/// 几何取样：把源图按「翻转 → 旋转 → 裁剪 → 缩放」变成输出尺寸的直通 RGBA
pub fn frame_photo(
    src: &Arc<RgbaImage>,
    crop: Option<&Crop>,
    max_size: u32,
) -> Option<Arc<RgbaImage>> {
    let (w0, h0) = src.dimensions();
    let g = geometry(w0, h0, crop, max_size);

    // 无旋转无翻转：直接取样缩放，不必经过画布
    if g.rot == 0.0 && !g.flip_h && !g.flip_v {
        let x0 = g.sx.max(0.0) as u32;
        let y0 = g.sy.max(0.0) as u32;
        let x1 = (g.sx + g.sw).min(g.w0) as u32;
        let y1 = (g.sy + g.sh).min(g.h0) as u32;
        if x1 <= x0 || y1 <= y0 {
            return None;
        }
        if x0 == 0 && y0 == 0 && x1 == w0 && y1 == h0 && g.w == w0 && g.h == h0 {
            return Some(src.clone());
        }
        let sub = extract(src, x0, y0, x1 - x0, y1 - y0)?;
        if (x1 - x0, y1 - y0) == (g.w, g.h) {
            return Some(Arc::new(sub));
        }
        return Some(Arc::new(image::imageops::resize(
            &sub,
            g.w,
            g.h,
            FilterType::Triangle,
        )));
    }

    let (bx, by, bw, bh) = source_bbox(&g)?;
    let sub = extract(src, bx, by, bw, bh)?;
    let pix = pixmap_from_rgba8(bw, bh, sub.as_raw())?;
    let mut canvas = Canvas::new(g.w, g.h);
    // 局部坐标 = 以源图中心为原点的源图坐标；变换链：源 → 翻转 → 旋转 → 包围盒
    // → 裁剪 → 输出，与 V1 的旋转画布逐式对应（只是省掉了那张中间画布）
    canvas.scale(g.w as f64 / g.sw, g.h as f64 / g.sh);
    canvas.translate(-g.sx, -g.sy);
    canvas.translate(g.w1 / 2.0, g.h1 / 2.0);
    canvas.rotate_deg(g.rot);
    canvas.scale(
        if g.flip_h { -1.0 } else { 1.0 },
        if g.flip_v { -1.0 } else { 1.0 },
    );
    canvas.draw_image(
        &pix,
        None,
        bx as f64 - g.w0 / 2.0,
        by as f64 - g.h0 / 2.0,
        bw as f64,
        bh as f64,
    );
    let out = canvas.into_pixmap().take_demultiplied();
    RgbaImage::from_raw(g.w, g.h, out).map(Arc::new)
}

/* ------------------------------------------------------------------ 合成 */

/// 边框宽度：设计像素 → 本次画布像素（至少 1px，与 V1 的 `scaled` 一致）
fn scaled(v: f64, unit: f64) -> f64 {
    if v > 0.0 {
        (v * unit).round().max(1.0)
    } else {
        0.0
    }
}

fn bounds_of(
    layers: &[WatermarkLayer],
    img_w: f64,
    img_h: f64,
    dx: f64,
    dy: f64,
) -> Vec<LayerBounds> {
    layers
        .iter()
        .filter(|l| l.is_positional() && l.visible())
        .map(|l| {
            let b = measure_layer(l, img_w, img_h, layers);
            LayerBounds {
                id: l.id().to_string(),
                cx: b.cx + dx,
                cy: b.cy + dy,
                w: b.w,
                h: b.h,
                rotation: b.rotation,
            }
        })
        .collect()
}

/// 把边框 / 背景 / 水印画到一张已经完成几何与调节的照片上。
///
/// 缩略图、样张、预览、导出共用：四处的差别只在传入照片的分辨率。
pub fn compose_layers(photo: Pixmap, layers: &[WatermarkLayer], assets: &AssetMap) -> Composed {
    let (w, h) = (photo.width(), photo.height());
    let (wf, hf) = (w as f64, h as f64);
    let unit = wm_unit(wf, hf);
    let bg_layers: Vec<&BackgroundLayer> = layers
        .iter()
        .filter_map(|l| match l {
            WatermarkLayer::Background(b) if b.visible => Some(b),
            _ => None,
        })
        .collect();
    let borders: Vec<&BorderLayer> = layers
        .iter()
        .filter_map(|l| match l {
            WatermarkLayer::Border(b) if b.visible => Some(b),
            _ => None,
        })
        .collect();
    // 定位图层单独成表：父图层查找只在定位图层里找（与 V1 的 pictureLayers 一致）
    let picture: Vec<WatermarkLayer> = layers
        .iter()
        .filter(|l| l.is_positional())
        .cloned()
        .collect();

    if let Some(bg) = bg_layers.first() {
        // 背景水印：边框贴照片外围成环带，背景铺满扩展后的画布，照片浮于其上
        let band = paint_border_band(&photo, &borders);
        let layout = layout_background_frame(bg, wf, hf, background_aspect(bg, wf, hf));
        let (fw, fh) = (layout.frame_w, layout.frame_h);
        let mut frame = Canvas::new(fw.round().max(1.0) as u32, fh.round().max(1.0) as u32);
        // 列表靠前者更贴近照片（更上层）：从列表末尾往前画
        for b in bg_layers.iter().rev() {
            let src: Option<&Pixmap> = match b.source {
                BgSource::Custom => assets
                    .get(b.asset_id.as_deref().unwrap_or(""))
                    .map(|p| p.as_ref()),
                BgSource::Self_ => Some(&photo),
            };
            // custom 素材缺失：跳过该层，露出下层或透明
            let Some(src) = src else { continue };
            let blurred = render_blurred_cover(src, fw, fh, blur_radius_px(b, fw, fh), None);
            frame.draw_pixmap(&blurred, 0.0, 0.0, fw, fh);
            paint_overlay(&mut frame, b, fw, fh);
        }
        paint_photo_on_background(&mut frame, &band, wf, hf, &layout, bg, &borders);
        // 水印坐标系是照片区域：背景外扩只改变照片占比，锚点跟随照片
        frame.save();
        frame.translate(layout.photo_x, layout.photo_y);
        draw_layers(&mut frame, layout.photo_w, layout.photo_h, &picture, assets);
        frame.restore();
        let boxes = bounds_of(
            &picture,
            layout.photo_w,
            layout.photo_h,
            layout.photo_x,
            layout.photo_y,
        );
        return Composed {
            pixmap: frame.into_pixmap(),
            info: RenderInfo {
                width: fw.round().max(1.0) as u32,
                height: fh.round().max(1.0) as u32,
                photo_x: layout.photo_x,
                photo_y: layout.photo_y,
                photo_w: layout.photo_w,
                photo_h: layout.photo_h,
                boxes,
            },
        };
    }

    // 无背景水印：边框逐层向外扩展画布，列表靠前者更贴近照片
    let mut framed = photo;
    let (mut fw, mut fh) = (w, h);
    let (mut ox, mut oy) = (0.0f64, 0.0f64);
    for b in &borders {
        let bt = scaled(b.top, unit);
        let br = scaled(b.right, unit);
        let bb = scaled(b.bottom, unit);
        let bl = scaled(b.left, unit);
        let mut next = Canvas::new(
            (fw as f64 + bl + br).max(1.0) as u32,
            (fh as f64 + bt + bb).max(1.0) as u32,
        );
        next.fill_rect(
            0.0,
            0.0,
            next.width() as f64,
            bt,
            color_or_black(&b.color_top),
        );
        next.fill_rect(
            0.0,
            fh as f64 + bt,
            next.width() as f64,
            bb,
            color_or_black(&b.color_bottom),
        );
        next.fill_rect(0.0, bt, bl, fh as f64, color_or_black(&b.color_left));
        next.fill_rect(
            fw as f64 + bl,
            bt,
            br,
            fh as f64,
            color_or_black(&b.color_right),
        );
        next.draw_pixmap(&framed, bl, bt, fw as f64, fh as f64);
        framed = next.into_pixmap();
        fw = (fw as f64 + bl + br) as u32;
        fh = (fh as f64 + bt + bb) as u32;
        ox += bl;
        oy += bt;
    }
    let boxes = bounds_of(&picture, fw as f64, fh as f64, 0.0, 0.0);
    let mut out = Canvas::from_pixmap(framed);
    draw_layers(&mut out, fw as f64, fh as f64, &picture, assets);
    Composed {
        pixmap: out.into_pixmap(),
        info: RenderInfo {
            width: fw,
            height: fh,
            photo_x: ox,
            photo_y: oy,
            photo_w: wf,
            photo_h: hf,
            boxes,
        },
    }
}

/* ------------------------------------------------------------------ 入口 */

fn staged(req: &RenderRequest) -> Option<(Arc<RgbaImage>, AssetMap)> {
    let (src_key, src) = load_source(&req.source)?;
    let crop_json = serde_json::to_string(&sanitize_crop(req.crop.as_ref())).unwrap_or_default();
    let framed_key = format!("{}|{}|{}", src_key, crop_json, req.max_size);
    let framed = {
        let hit = cache().framed.as_ref().and_then(|(k, v)| {
            if *k == framed_key {
                Some(v.clone())
            } else {
                None
            }
        });
        match hit {
            Some(v) => v,
            None => {
                let v = frame_photo(&src, req.crop.as_ref(), req.max_size)?;
                cache().framed = Some((framed_key.clone(), v.clone()));
                v
            }
        }
    };
    let adj_key = format!(
        "{}|{}",
        framed_key,
        serde_json::to_string(&req.adjustments).unwrap_or_default()
    );
    let adjusted = {
        let hit =
            cache().adjusted.as_ref().and_then(
                |(k, v)| {
                    if *k == adj_key {
                        Some(v.clone())
                    } else {
                        None
                    }
                },
            );
        match hit {
            Some(v) => v,
            None => {
                let v = if adjust::is_neutral(&req.adjustments) {
                    framed.clone()
                } else {
                    let (w, h) = framed.dimensions();
                    let mut data = framed.as_raw().clone();
                    adjust::apply_adjustments(&mut data, w as usize, h as usize, &req.adjustments);
                    Arc::new(RgbaImage::from_raw(w, h, data)?)
                };
                cache().adjusted = Some((adj_key, v.clone()));
                v
            }
        }
    };
    Some((adjusted, load_assets(&req.assets)))
}

/// 完整合成：输出预乘位图与几何信息
pub fn compose(req: &RenderRequest) -> Option<Composed> {
    let (adjusted, assets) = staged(req)?;
    let (w, h) = adjusted.dimensions();
    let photo = pixmap_from_rgba8(w, h, adjusted.as_raw())?;
    Some(compose_layers(photo, &req.layers, &assets))
}

/// 预览：直通 RGBA8 + 几何信息
pub fn preview(req: &RenderRequest) -> Option<Preview> {
    let Composed { pixmap, info } = compose(req)?;
    let (width, height) = (pixmap.width(), pixmap.height());
    let rgba = pixmap.take_demultiplied();
    Some(Preview {
        width,
        height,
        rgba,
        info,
    })
}

/// 导出：编码成片，JPEG 可选写回源图 EXIF
pub fn export(req: &ExportRequest) -> Option<Exported> {
    let composed = compose(&RenderRequest {
        source: req.source.clone(),
        crop: req.crop.clone(),
        adjustments: req.adjustments.clone(),
        layers: req.layers.clone(),
        assets: req.assets.clone(),
        max_size: req.long_edge,
    })?;
    let (width, height) = (composed.pixmap.width(), composed.pixmap.height());
    let mut bytes = match req.format {
        ExportFormat::Jpg => encode_jpeg(&composed.pixmap, req.quality.clamp(1, 100) as u8),
        ExportFormat::Png => encode_png(&composed.pixmap),
    };
    if bytes.is_empty() {
        return None;
    }
    if req.format == ExportFormat::Jpg && req.keep_exif {
        bytes = exif_write::with_exif_from_file(&bytes, Path::new(&req.source), width, height);
    }
    Some(Exported {
        bytes,
        width,
        height,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::types::{BaseLayer, ImageLayer, TextLayer};

    /// 每个像素编码自己的坐标，方便校验取样方向
    fn gradient(w: u32, h: u32) -> RgbaImage {
        let mut img = RgbaImage::new(w, h);
        for y in 0..h {
            for x in 0..w {
                img.put_pixel(x, y, image::Rgba([x as u8, y as u8, 0, 255]));
            }
        }
        img
    }

    fn px(img: &RgbaImage, x: u32, y: u32) -> [u8; 4] {
        img.get_pixel(x, y).0
    }

    fn crop(x: f64, y: f64, w: f64, h: f64) -> Crop {
        Crop {
            x,
            y,
            w,
            h,
            ..Crop::default()
        }
    }

    fn border(top: f64, color: &str) -> WatermarkLayer {
        WatermarkLayer::Border(BorderLayer {
            id: "b".into(),
            name: "边框".into(),
            visible: true,
            top,
            right: top,
            bottom: top,
            left: top,
            color_top: color.into(),
            color_right: color.into(),
            color_bottom: color.into(),
            color_left: color.into(),
            ..BorderLayer::default()
        })
    }

    fn text_layer(id: &str) -> WatermarkLayer {
        WatermarkLayer::Text(TextLayer {
            base: BaseLayer {
                id: id.into(),
                visible: true,
                anchor: crate::core::types::AnchorPreset::TopLeft,
                scale: 10.0,
                opacity: 100.0,
                ..BaseLayer::default()
            },
            content: "hi".into(),
            ..TextLayer::default()
        })
    }

    fn background(expand: f64) -> WatermarkLayer {
        WatermarkLayer::Background(BackgroundLayer {
            id: "bg".into(),
            visible: true,
            expand,
            photo_scale: 100.0,
            ..BackgroundLayer::default()
        })
    }

    /* ---------------------------------------------------------- 几何 */

    #[test]
    fn identity_framing_shares_the_source() {
        let src = Arc::new(gradient(40, 20));
        let out = frame_photo(&src, None, 0).expect("frame");
        assert!(Arc::ptr_eq(&src, &out), "整图直出不该复制一份");
    }

    #[test]
    fn crops_and_scales_without_rotation() {
        let src = Arc::new(gradient(40, 20));
        // 右下四分之一：x 20..40，y 10..20
        let out = frame_photo(&src, Some(&crop(0.5, 0.5, 0.5, 0.5)), 0).expect("frame");
        assert_eq!(out.dimensions(), (20, 10));
        assert_eq!(px(&out, 0, 0), [20, 10, 0, 255]);
        assert_eq!(px(&out, 19, 9), [39, 19, 0, 255]);
    }

    #[test]
    fn max_size_caps_the_long_edge() {
        let src = Arc::new(gradient(40, 20));
        let out = frame_photo(&src, None, 10).expect("frame");
        assert_eq!(out.dimensions(), (10, 5));
    }

    #[test]
    fn flip_h_mirrors_the_crop() {
        let src = Arc::new(gradient(40, 20));
        let c = Crop {
            flip_h: Some(true),
            ..crop(0.0, 0.0, 0.5, 1.0)
        };
        let out = frame_photo(&src, Some(&c), 0).expect("frame");
        assert_eq!(out.dimensions(), (20, 20));
        // 源 x=19 是裁剪区的右缘，镜像后落在左缘
        assert_eq!(px(&out, 0, 0), [39, 0, 0, 255]);
        assert_eq!(px(&out, 19, 0), [20, 0, 0, 255]);
    }

    #[test]
    fn rotate_90_equals_a_clockwise_turn() {
        let src = Arc::new(gradient(40, 20));
        let c = Crop {
            rot: Some(90.0),
            ..crop(0.0, 0.0, 1.0, 1.0)
        };
        let out = frame_photo(&src, Some(&c), 0).expect("frame");
        let want = image::imageops::rotate90(&gradient(40, 20));
        assert_eq!(out.dimensions(), want.dimensions());
        for y in 0..want.height() {
            for x in 0..want.width() {
                let (a, b) = (px(&out, x, y), px(&want, x, y));
                for i in 0..3 {
                    assert!(
                        (a[i] as i32 - b[i] as i32).abs() <= 2,
                        "({x},{y}) 通道 {i}：{} vs {}",
                        a[i],
                        b[i]
                    );
                }
            }
        }
    }

    #[test]
    fn rotation_swaps_the_bounding_box() {
        assert_eq!(transformed_size(40.0, 20.0, None), (40.0, 20.0));
        let c = Crop {
            rot: Some(90.0),
            ..Crop::default()
        };
        assert_eq!(transformed_size(40.0, 20.0, Some(&c)), (20.0, 40.0));
    }

    #[test]
    fn crop_rotation_is_clamped_and_nan_safe() {
        assert_eq!(crop_rot(None), 0.0);
        assert_eq!(
            crop_rot(Some(&Crop {
                rot: Some(999.0),
                ..Crop::default()
            })),
            CROP_ROT_MAX
        );
        assert_eq!(
            crop_rot(Some(&Crop {
                rot: Some(-999.0),
                ..Crop::default()
            })),
            CROP_ROT_MIN
        );
        assert_eq!(
            crop_rot(Some(&Crop {
                rot: Some(f64::NAN),
                ..Crop::default()
            })),
            0.0
        );
    }

    #[test]
    fn broken_crop_falls_back_to_the_whole_image() {
        let src = Arc::new(gradient(40, 20));
        let c = Crop {
            x: f64::NAN,
            y: 0.0,
            w: f64::INFINITY,
            h: 1.0,
            ..Crop::default()
        };
        let out = frame_photo(&src, Some(&c), 0).expect("frame");
        assert_eq!(out.dimensions(), (40, 20));
    }

    #[test]
    fn out_of_range_crop_is_clamped() {
        let src = Arc::new(gradient(40, 20));
        let out = frame_photo(&src, Some(&crop(-1.0, -1.0, 3.0, 3.0)), 0).expect("frame");
        assert_eq!(out.dimensions(), (40, 20));
    }

    /* ---------------------------------------------------------- 合成 */

    fn photo(w: u32, h: u32) -> Pixmap {
        pixmap_from_rgba8(w, h, gradient(w, h).as_raw()).expect("pixmap")
    }

    #[test]
    fn no_layers_keeps_the_photo_size() {
        let out = compose_layers(photo(60, 40), &[], &AssetMap::new());
        assert_eq!((out.info.width, out.info.height), (60, 40));
        assert_eq!(
            (
                out.info.photo_x,
                out.info.photo_y,
                out.info.photo_w,
                out.info.photo_h
            ),
            (0.0, 0.0, 60.0, 40.0)
        );
        assert!(out.info.boxes.is_empty());
    }

    #[test]
    fn borders_expand_the_canvas_and_offset_the_photo() {
        // wm_unit(1000,1000) = 1：10 设计像素 = 10 像素
        let out = compose_layers(
            photo(1000, 1000),
            &[border(10.0, "#ff0000")],
            &AssetMap::new(),
        );
        assert_eq!((out.info.width, out.info.height), (1020, 1020));
        assert_eq!((out.info.photo_x, out.info.photo_y), (10.0, 10.0));
        let data = out.pixmap.data();
        assert_eq!(&data[0..4], &[255, 0, 0, 255], "左上角是边框色");
    }

    #[test]
    fn hairline_border_still_gets_one_pixel() {
        let out = compose_layers(
            photo(100, 100),
            &[border(0.01, "#00ff00")],
            &AssetMap::new(),
        );
        assert_eq!((out.info.width, out.info.height), (102, 102));
    }

    #[test]
    fn stacked_borders_add_up() {
        let layers = [border(10.0, "#ff0000"), border(10.0, "#0000ff")];
        let out = compose_layers(photo(1000, 1000), &layers, &AssetMap::new());
        assert_eq!((out.info.width, out.info.height), (1040, 1040));
        // 靠前者更贴近照片：最外圈是后一层的蓝色
        let data = out.pixmap.data();
        assert_eq!(&data[0..4], &[0, 0, 255, 255]);
    }

    #[test]
    fn boxes_use_the_bordered_canvas_without_background() {
        let out = compose_layers(
            photo(1000, 1000),
            &[border(10.0, "#ff0000"), text_layer("t")],
            &AssetMap::new(),
        );
        let b = &out.info.boxes[0];
        assert_eq!(b.id, "t");
        // 九宫格左上 + 无偏移：框中心在画布（1020×1020）的 (0,0) 附近
        assert!(b.cx.abs() <= b.w / 2.0 + 1e-6);
        assert!(b.cy.abs() <= b.h / 2.0 + 1e-6);
    }

    #[test]
    fn background_expands_the_frame_and_shifts_the_boxes() {
        let out = compose_layers(
            photo(1000, 1000),
            &[background(100.0), text_layer("t")],
            &AssetMap::new(),
        );
        assert!(out.info.width > 1000 && out.info.height > 1000);
        assert!(out.info.photo_x > 0.0 && out.info.photo_y > 0.0);
        let b = &out.info.boxes[0];
        // 背景路径里水印坐标系是照片区域：包围盒跟着照片走
        assert!(b.cx >= out.info.photo_x - b.w / 2.0 - 1e-6);
        assert!(b.cy >= out.info.photo_y - b.h / 2.0 - 1e-6);
    }

    #[test]
    fn border_band_stays_outside_the_photo_with_background() {
        // 有背景时边框是照片外围环带：不扩展画布尺寸，只把照片挤小
        let layers = [background(0.0), border(10.0, "#ff0000")];
        let out = compose_layers(photo(1000, 1000), &layers, &AssetMap::new());
        assert_eq!((out.info.width, out.info.height), (1000, 1000));
        assert_eq!((out.info.photo_w, out.info.photo_h), (1000.0, 1000.0));
    }

    #[test]
    fn invisible_layers_are_ignored() {
        let mut b = border(10.0, "#ff0000");
        if let WatermarkLayer::Border(l) = &mut b {
            l.visible = false;
        }
        let mut t = text_layer("t");
        if let WatermarkLayer::Text(l) = &mut t {
            l.base.visible = false;
        }
        let out = compose_layers(photo(1000, 1000), &[b, t], &AssetMap::new());
        assert_eq!((out.info.width, out.info.height), (1000, 1000));
        assert!(out.info.boxes.is_empty());
    }

    #[test]
    fn missing_image_asset_skips_the_layer() {
        let layer = WatermarkLayer::Image(ImageLayer {
            base: BaseLayer {
                id: "i".into(),
                visible: true,
                scale: 10.0,
                opacity: 100.0,
                ..BaseLayer::default()
            },
            asset_id: "nope".into(),
            aspect: 1.0,
        });
        let out = compose_layers(photo(200, 200), &[layer], &AssetMap::new());
        assert_eq!((out.info.width, out.info.height), (200, 200));
    }

    /* ---------------------------------------------------------- 入口 */

    /// 缓存是全局的：依赖缓存命中与否的用例串行执行
    static CACHE_TEST: Mutex<()> = Mutex::new(());

    fn write_temp(name: &str, img: &RgbaImage) -> String {
        let path =
            std::env::temp_dir().join(format!("albumark-compose-{}-{}", std::process::id(), name));
        img.save(&path).expect("save");
        path.to_string_lossy().to_string()
    }

    #[test]
    fn preview_returns_straight_rgba_and_geometry() {
        let source = write_temp("preview.png", &gradient(64, 32));
        let out = preview(&RenderRequest {
            source,
            max_size: 32,
            ..RenderRequest::default()
        })
        .expect("preview");
        assert_eq!((out.width, out.height), (32, 16));
        assert_eq!(out.rgba.len(), 32 * 16 * 4);
        // 2× 缩小的面积平均：首像素是源图 (0..1, 0..1) 四像素的均值
        assert_eq!(out.rgba[3], 255);
        assert!(out.rgba[0] <= 1 && out.rgba[1] <= 1);
        assert_eq!((out.info.photo_w, out.info.photo_h), (32.0, 16.0));
    }

    #[test]
    fn source_cache_reuses_the_decoded_image() {
        let _guard = CACHE_TEST.lock().unwrap_or_else(|e| e.into_inner());
        let source = write_temp("cache.png", &gradient(32, 32));
        clear_cache();
        let (_, a) = load_source(&source).expect("first");
        let (_, b) = load_source(&source).expect("second");
        assert!(Arc::ptr_eq(&a, &b));
        clear_cache();
    }

    #[test]
    fn export_writes_jpeg_bytes() {
        let source = write_temp("export-jpeg.png", &gradient(64, 32));
        let out = export(&ExportRequest {
            source,
            crop: None,
            adjustments: Adjustments::default(),
            layers: vec![border(10.0, "#ff0000")],
            assets: vec![],
            long_edge: 0,
            quality: 90,
            format: ExportFormat::Jpg,
            keep_exif: true,
        })
        .expect("export");
        assert_eq!(&out.bytes[0..2], &[0xff, 0xd8]);
        // 64×32 的照片：unit = 0.064，10 设计像素的边框取整后是 1px
        assert_eq!((out.width, out.height), (66, 34));
    }

    #[test]
    fn export_writes_png_bytes() {
        let source = write_temp("export.png", &gradient(64, 32));
        let out = export(&ExportRequest {
            source,
            crop: None,
            adjustments: Adjustments::default(),
            layers: vec![],
            assets: vec![],
            long_edge: 32,
            quality: 90,
            format: ExportFormat::Png,
            keep_exif: false,
        })
        .expect("export");
        assert_eq!(&out.bytes[0..4], &[0x89, b'P', b'N', b'G']);
        assert_eq!((out.width, out.height), (32, 16));
    }

    #[test]
    fn neutral_adjustments_reuse_the_framed_image() {
        let _guard = CACHE_TEST.lock().unwrap_or_else(|e| e.into_inner());
        let source = write_temp("neutral.png", &gradient(32, 32));
        clear_cache();
        let (framed, _) = staged(&RenderRequest {
            source: source.clone(),
            ..RenderRequest::default()
        })
        .expect("stage");
        // 中性调节不复制像素：直接沿用几何阶段的位图
        let (again, _) = staged(&RenderRequest {
            source,
            ..RenderRequest::default()
        })
        .expect("stage");
        assert!(Arc::ptr_eq(&framed, &again));
        clear_cache();
    }
}
