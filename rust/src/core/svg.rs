//! SVG 矢量稿栅格化（对应 V1 的 `core/svg.ts`）。
//!
//! 水印图层统一走位图管线：SVG 在导入时栅格化一次，之后预览、导出、缩略图
//! 都拿同一张位图，跨端一致。目标长边 1024 且**只放大不缩小**——小图标
//! 放大到 1024 后续再缩到成片里的实际尺寸，边缘比直接按原尺寸栅格化更干净。

use crate::core::fonts;

/// 栅格化目标长边（V1 的 `targetLong` 默认值）
pub const SVG_TARGET_LONG: u32 = 1024;

/// 栅格化结果：PNG 字节 + 像素尺寸 + 宽高比
#[derive(Debug, Clone, PartialEq)]
pub struct Rasterized {
    pub png: Vec<u8>,
    pub width: u32,
    pub height: u32,
    /// 宽 / 高
    pub aspect: f64,
}

/// 把 SVG 栅格化为 PNG。解析失败返回 `None`。
pub fn rasterize_svg(bytes: &[u8], target_long: u32) -> Option<Rasterized> {
    let opt = usvg::Options::default();
    let resolver = usvg::FontdbResolver::new(fonts::system_database);
    let resolvers = usvg::Resolvers {
        font: &resolver,
        ..Default::default()
    };
    let tree = usvg::Tree::from_data(bytes, &opt, &resolvers).ok()?;

    let size = tree.size();
    let (mut w, mut h) = (size.width() as f64, size.height() as f64);
    if !(w > 0.0 && h > 0.0) {
        (w, h) = intrinsic_size(bytes);
    }
    let scale = (target_long as f64 / w.max(h)).max(1.0);
    let cw = (w * scale).round().max(1.0) as u32;
    let ch = (h * scale).round().max(1.0) as u32;

    let mut pixmap = tiny_skia::Pixmap::new(cw, ch)?;
    resvg::render(
        &tree,
        tiny_skia::Transform::from_scale(cw as f32 / w as f32, ch as f32 / h as f32),
        &mut pixmap.as_mut(),
    );
    let png = pixmap.encode_png().ok()?;
    Some(Rasterized {
        png,
        width: cw,
        height: ch,
        aspect: w / h,
    })
}

/// 解析器给不出尺寸时的兜底：viewBox → width/height → 512×512（与 V1 同序）
fn intrinsic_size(bytes: &[u8]) -> (f64, f64) {
    let text = String::from_utf8_lossy(bytes);
    if let Some(vb) = regex::Regex::new(r#"viewBox\s*=\s*["']([-\d.\s]+)["']"#)
        .ok()
        .and_then(|re| re.captures(&text))
    {
        let parts: Vec<f64> = vb[1]
            .trim()
            .split(|c: char| c.is_whitespace() || c == ',')
            .filter(|s| !s.is_empty())
            .filter_map(|s| s.parse().ok())
            .collect();
        if parts.len() == 4 && parts[2] > 0.0 && parts[3] > 0.0 {
            return (parts[2], parts[3]);
        }
    }
    let attr = |name: &str| -> Option<f64> {
        let re = regex::Regex::new(&format!(r#"\s{name}\s*=\s*["'](\d+(?:\.\d+)?)"#)).ok()?;
        re.captures(&text)?.get(1)?.as_str().parse().ok()
    };
    match (attr("width"), attr("height")) {
        (Some(w), Some(h)) if w > 0.0 && h > 0.0 => (w, h),
        _ => (512.0, 512.0),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rasterizes_at_the_target_long_edge() {
        let svg = br##"<svg xmlns="http://www.w3.org/2000/svg" width="200" height="100">
            <rect width="200" height="100" fill="#ff0000"/>
        </svg>"##;
        let out = rasterize_svg(svg, 1024).expect("rasterize");
        assert_eq!((out.width, out.height), (1024, 512));
        assert_eq!(out.aspect, 2.0);
        assert_eq!(&out.png[0..4], &[0x89, b'P', b'N', b'G']);
    }

    #[test]
    fn never_downscales_small_artwork() {
        let svg = br##"<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64">
            <circle cx="32" cy="32" r="30" fill="#00ff00"/>
        </svg>"##;
        let out = rasterize_svg(svg, 1024).expect("rasterize");
        assert_eq!((out.width, out.height), (1024, 1024));
    }

    #[test]
    fn viewbox_only_svg_uses_the_viewbox() {
        let svg = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 300 150">
            <rect width="300" height="150" fill="#0000ff"/>
        </svg>"##;
        let out = rasterize_svg(svg, 600).expect("rasterize");
        assert_eq!((out.width, out.height), (600, 300));
    }

    #[test]
    fn transparent_background_stays_transparent() {
        let svg = br##"<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100">
            <rect x="0" y="0" width="50" height="100" fill="#000000"/>
        </svg>"##;
        let out = rasterize_svg(svg, 100).expect("rasterize");
        let pix = tiny_skia::Pixmap::decode_png(&out.png).expect("decode");
        // 右半边没有图形：保持透明；左半边是黑色矩形
        assert_eq!(pix.data()[(99) * 4 + 3], 0, "右半边应当是透明的");
        assert_eq!(pix.data()[(10) * 4 + 3], 255, "左半边是黑色矩形");
    }

    #[test]
    fn broken_svg_returns_none() {
        assert!(rasterize_svg(b"not an svg at all", 1024).is_none());
        assert!(rasterize_svg(b"<svg><unclosed>", 1024).is_none());
    }

    #[test]
    fn intrinsic_size_falls_back_like_v1() {
        assert_eq!(
            intrinsic_size(br##"<svg viewBox="0 0 40 20"></svg>"##),
            (40.0, 20.0)
        );
        assert_eq!(
            intrinsic_size(br##"<svg width="120" height="60"></svg>"##),
            (120.0, 60.0)
        );
        assert_eq!(intrinsic_size(b"<svg></svg>"), (512.0, 512.0));
    }
}
