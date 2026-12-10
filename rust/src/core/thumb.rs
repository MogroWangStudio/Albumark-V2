//! 缩略图：图库条的几何缩略图与模板卡片封面。
//!
//! 图库条的缩略图要反映「这张照片在当前水印下的样子」，所以走与导出同一套
//! 几何（裁剪 + 边框 + 背景），只是不画调色与文字 / 图片水印——那两样在
//! 240px 下看不出差别，却要多花几倍时间。

use crate::core::canvas::{encode_jpeg, pixmap_from_rgba8, resize_premultiplied, Canvas, CssColor};
use crate::core::compose::{compose_layers, frame_photo, load_assets, load_source, AssetSource};
use crate::core::types::{Crop, WatermarkLayer};
use tiny_skia::Pixmap;

/// 图库缩略图长边（V1 的 `composeThumb` 默认值）
pub const THUMB_LONG: u32 = 240;
/// 模板卡片封面长边（V1 的 `COVER_EDGE`）
pub const COVER_EDGE: u32 = 480;
/// JPEG 质量 0.82 → 82
const THUMB_QUALITY: u8 = 82;

/// 取样时的长边余量：先按 2× 目标取样再缩回去，多一次面积平均换边缘干净
const SUPERSAMPLE: u32 = 2;

fn fit_to(pix: Pixmap, long_edge: u32) -> Pixmap {
    let (w, h) = (pix.width(), pix.height());
    let long = w.max(h);
    if long <= long_edge || long == 0 {
        return pix;
    }
    let k = long_edge as f64 / long as f64;
    resize_premultiplied(
        &pix,
        ((w as f64 * k).round()).max(1.0) as u32,
        ((h as f64 * k).round()).max(1.0) as u32,
    )
}

/// 几何缩略图：裁剪 + 边框 / 背景（不含调色与定位图层），长边不超过 `long_edge`。
pub fn compose_thumb(
    source: &str,
    crop: Option<&Crop>,
    layers: &[WatermarkLayer],
    assets: &[AssetSource],
    long_edge: u32,
) -> Option<Vec<u8>> {
    let (_, src) = load_source(source)?;
    let framed = frame_photo(&src, crop, long_edge.saturating_mul(SUPERSAMPLE))?;
    let (w, h) = framed.dimensions();
    let photo = pixmap_from_rgba8(w, h, framed.as_raw())?;
    let geometry: Vec<WatermarkLayer> = layers
        .iter()
        .filter(|l| !l.is_positional())
        .cloned()
        .collect();
    let composed = compose_layers(photo, &geometry, &load_assets(assets));
    let out = fit_to(composed.pixmap, long_edge);
    let bytes = encode_jpeg(&out, THUMB_QUALITY);
    if bytes.is_empty() {
        None
    } else {
        Some(bytes)
    }
}

/// 纯照片缩略图（无裁剪、无图层）
pub fn photo_thumb(source: &str, long_edge: u32) -> Option<Vec<u8>> {
    compose_thumb(source, None, &[], &[], long_edge)
}

/// 模板卡片封面：长边不超过 `max_edge` 的 JPEG。透明像素先铺白——JPEG 没有
/// 透明通道，不铺会压成黑块。
pub fn cover(source: &str, max_edge: u32) -> Option<Vec<u8>> {
    let (_, src) = load_source(source)?;
    let (w0, h0) = src.dimensions();
    if w0 == 0 || h0 == 0 {
        return None;
    }
    let k = (max_edge as f64 / w0.max(h0) as f64).min(1.0);
    let w = ((w0 as f64 * k).round()).max(1.0) as u32;
    let h = ((h0 as f64 * k).round()).max(1.0) as u32;
    let full = pixmap_from_rgba8(w0, h0, src.as_raw())?;
    let scaled = if (w, h) == (w0, h0) {
        full
    } else {
        resize_premultiplied(&full, w, h)
    };
    let mut canvas = Canvas::new(w, h);
    canvas.fill_rect(
        0.0,
        0.0,
        w as f64,
        h as f64,
        CssColor {
            r: 255,
            g: 255,
            b: 255,
            a: 1.0,
        },
    );
    canvas.draw_pixmap(&scaled, 0.0, 0.0, w as f64, h as f64);
    let bytes = encode_jpeg(&canvas.into_pixmap(), THUMB_QUALITY);
    if bytes.is_empty() {
        None
    } else {
        Some(bytes)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::compose::clear_cache;
    use crate::core::types::BorderLayer;
    use image::RgbaImage;

    fn write_temp(name: &str, img: &RgbaImage) -> String {
        let path =
            std::env::temp_dir().join(format!("albumark-thumb-{}-{}", std::process::id(), name));
        img.save(&path).expect("save");
        path.to_string_lossy().to_string()
    }

    fn sample(w: u32, h: u32) -> RgbaImage {
        let mut img = RgbaImage::new(w, h);
        for y in 0..h {
            for x in 0..w {
                img.put_pixel(x, y, image::Rgba([x as u8, y as u8, 128, 255]));
            }
        }
        img
    }

    fn border(top: f64) -> WatermarkLayer {
        WatermarkLayer::Border(BorderLayer {
            id: "b".into(),
            visible: true,
            top,
            right: top,
            bottom: top,
            left: top,
            color_top: "#ffffff".into(),
            color_right: "#ffffff".into(),
            color_bottom: "#ffffff".into(),
            color_left: "#ffffff".into(),
            ..BorderLayer::default()
        })
    }

    fn jpeg_size(bytes: &[u8]) -> (u32, u32) {
        let img = image::load_from_memory(bytes).expect("decode").to_rgba8();
        img.dimensions()
    }

    #[test]
    fn photo_thumb_respects_the_long_edge() {
        let src = write_temp("photo.png", &sample(800, 400));
        let bytes = photo_thumb(&src, THUMB_LONG).expect("thumb");
        assert_eq!(&bytes[0..2], &[0xff, 0xd8]);
        assert_eq!(jpeg_size(&bytes), (240, 120));
        clear_cache();
    }

    #[test]
    fn small_photos_are_not_upscaled() {
        let src = write_temp("small.png", &sample(120, 60));
        let bytes = photo_thumb(&src, THUMB_LONG).expect("thumb");
        assert_eq!(jpeg_size(&bytes), (120, 60));
        clear_cache();
    }

    #[test]
    fn border_shows_up_in_the_thumbnail() {
        let src = write_temp("border.png", &sample(1000, 1000));
        let bytes = compose_thumb(&src, None, &[border(40.0)], &[], THUMB_LONG).expect("thumb");
        let (w, h) = jpeg_size(&bytes);
        // 边框让画布变成 1080×1080，缩到 240 后比例不变
        assert_eq!((w, h), (240, 240));
        let img = image::load_from_memory(&bytes).expect("decode").to_rgba8();
        let corner = img.get_pixel(1, 1).0;
        assert!(
            corner[0] > 240 && corner[1] > 240 && corner[2] > 240,
            "角上是白边框"
        );
        clear_cache();
    }

    #[test]
    fn crop_applies_to_the_thumbnail() {
        let src = write_temp("crop.png", &sample(800, 400));
        let crop = Crop {
            x: 0.0,
            y: 0.0,
            w: 0.25,
            h: 1.0,
            ..Crop::default()
        };
        let bytes = compose_thumb(&src, Some(&crop), &[], &[], 200).expect("thumb");
        // 裁出 200×400（长边 400），再缩到长边 200
        assert_eq!(jpeg_size(&bytes), (100, 200));
        clear_cache();
    }

    #[test]
    fn cover_fills_transparency_with_white() {
        let mut img = RgbaImage::new(400, 200);
        for y in 0..200 {
            for x in 0..400 {
                // 左半透明、右半不透明
                img.put_pixel(x, y, image::Rgba([0, 0, 0, if x < 200 { 0 } else { 255 }]));
            }
        }
        let src = write_temp("cover.png", &img);
        let bytes = cover(&src, COVER_EDGE).expect("cover");
        assert_eq!(&bytes[0..2], &[0xff, 0xd8]);
        let out = image::load_from_memory(&bytes).expect("decode").to_rgba8();
        assert_eq!(out.dimensions(), (400, 200));
        let left = out.get_pixel(10, 10).0;
        assert!(
            left[0] > 245 && left[1] > 245 && left[2] > 245,
            "透明处铺白"
        );
        let right = out.get_pixel(390, 10).0;
        assert!(
            right[0] < 10 && right[1] < 10 && right[2] < 10,
            "不透明处保持黑色"
        );
        clear_cache();
    }

    #[test]
    fn missing_file_returns_none() {
        assert!(photo_thumb("/no/such/file.png", THUMB_LONG).is_none());
        assert!(cover("/no/such/file.png", COVER_EDGE).is_none());
    }
}
