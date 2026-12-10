//! 把文字 / 图片水印画到画布上（对应 V1 的 `core/draw.ts`）。
//!
//! 边框 / 背景层由调用方处理（[`crate::core::bg`]）。`img_w` / `img_h` 是水印
//! 坐标系里的画布尺寸，偏移按它的长边折算设计像素（见
//! [`crate::core::wm_units`]），预览、导出、缩略图各自换算也能保持同一比例。
//!
//! 文字层先整块画进一张临时画布再贴图：平铺水印每个 tile 都要重画一遍整段
//! 文字（逐字阴影意味着几十次模糊），先画一次再贴 N 次是数量级的差别，
//! 拖动滑杆时的跟手程度全靠这个。

use crate::core::canvas::{color_or_black, round_rect_path, Canvas, CssColor};
use crate::core::fonts;
use crate::core::layout::{font_size_of, font_spec, measure_layer, text_metrics_of, LayerBox};
use crate::core::types::{BlendMode as WmBlend, TextAlign, TextLayer, WatermarkLayer};
use std::collections::HashMap;
use std::sync::Arc;
use tiny_skia::{LineJoin, Pixmap};

/// 素材表：assetId → 位图。共享所有权：预览与导出反复渲染同一套水印，
/// 素材只解码一次、由渲染缓存与本次合成共用。
pub type AssetMap = HashMap<String, Arc<Pixmap>>;

/// 单个图层平铺的上限。间距极小 + 画布极大时网格会有上千万格，
/// V1 在浏览器里会直接卡死；这里截断，真实用例远低于此。
const MAX_TILES: usize = 20_000;

/// 文字临时画布的像素上限；超过则退回直接绘制（超大字号）
const MAX_TEXT_PIXELS: f64 = 64_000_000.0;

fn skia_blend(b: WmBlend) -> tiny_skia::BlendMode {
    match b {
        WmBlend::Normal => tiny_skia::BlendMode::SourceOver,
        WmBlend::Multiply => tiny_skia::BlendMode::Multiply,
        WmBlend::Screen => tiny_skia::BlendMode::Screen,
        WmBlend::Overlay => tiny_skia::BlendMode::Overlay,
        WmBlend::SoftLight => tiny_skia::BlendMode::SoftLight,
        WmBlend::Difference => tiny_skia::BlendMode::Difference,
        WmBlend::Luminosity => tiny_skia::BlendMode::Luminosity,
    }
}

/// 一层水印的可绘制内容：图片直接引用素材，文字是预先画好的整块位图
enum Paint<'a> {
    Image(&'a Pixmap),
    /// 文字位图 + 它相对包围盒中心的左上偏移
    Text(Pixmap, f64, f64),
    None,
}

/// 把文字 / 图片水印画到 `canvas` 上
pub fn draw_layers(
    canvas: &mut Canvas,
    img_w: f64,
    img_h: f64,
    layers: &[WatermarkLayer],
    assets: &AssetMap,
) {
    let long = img_w.max(img_h);
    for layer in layers {
        // 边框层扩展画布（有背景水印时为照片外围环带）；背景层垫在照片下方——
        // 都不在此处
        if !layer.is_positional() || !layer.visible() {
            continue;
        }
        let Some(base) = base_of(layer) else { continue };
        let b = measure_layer(layer, img_w, img_h, layers);
        let paint = prepare(layer, &b, long, assets);
        if matches!(paint, Paint::None) {
            continue;
        }

        canvas.save();
        canvas.set_alpha(base.opacity / 100.0);
        canvas.set_blend(skia_blend(base.blend));

        if base.tile.enabled {
            let step_x = (b.w * (1.0 + base.tile.gap_x / 100.0)).max(1.0);
            let step_y = (b.h * (1.0 + base.tile.gap_y / 100.0)).max(1.0);
            // 网格保证包含图层自身的中心位置，选中框与预览保持一致
            let start_x = b.cx - ((b.cx + b.w) / step_x).ceil() * step_x;
            let start_y = b.cy - ((b.cy + b.h) / step_y).ceil() * step_y;
            let mut drawn = 0usize;
            let mut x = start_x;
            while x < img_w + b.w && drawn < MAX_TILES {
                let mut y = start_y;
                while y < img_h + b.h && drawn < MAX_TILES {
                    draw_one(canvas, &paint, &b, x - b.cx, y - b.cy);
                    drawn += 1;
                    y += step_y;
                }
                x += step_x;
            }
        } else {
            draw_one(canvas, &paint, &b, 0.0, 0.0);
        }
        canvas.restore();
    }
}

fn base_of(layer: &WatermarkLayer) -> Option<&crate::core::types::BaseLayer> {
    match layer {
        WatermarkLayer::Text(l) => Some(&l.base),
        WatermarkLayer::Image(l) => Some(&l.base),
        _ => None,
    }
}

fn prepare<'a>(layer: &WatermarkLayer, b: &LayerBox, long: f64, assets: &'a AssetMap) -> Paint<'a> {
    match layer {
        WatermarkLayer::Image(l) => match assets.get(&l.asset_id) {
            Some(p) => Paint::Image(p.as_ref()),
            None => Paint::None,
        },
        WatermarkLayer::Text(l) => render_text_block(l, b, long),
        _ => Paint::None,
    }
}

fn draw_one(canvas: &mut Canvas, paint: &Paint, b: &LayerBox, dx: f64, dy: f64) {
    canvas.save();
    canvas.translate(b.cx + dx, b.cy + dy);
    canvas.rotate_deg(b.rotation);
    match paint {
        Paint::Image(p) => canvas.draw_pixmap(p, -b.w / 2.0, -b.h / 2.0, b.w, b.h),
        Paint::Text(p, ox, oy) => {
            canvas.draw_pixmap(p, *ox, *oy, p.width() as f64, p.height() as f64)
        }
        Paint::None => {}
    }
    canvas.restore();
}

/// 把整段文字（背景条 + 描边 + 逐字阴影 + 填充）画进一张以包围盒中心为原点、
/// 四周留足阴影余量的临时画布。
fn render_text_block(l: &TextLayer, b: &LayerBox, long: f64) -> Paint<'static> {
    let font_size = font_size_of(l, long);
    let (mx, my) = if l.shadow.enabled {
        let sigma = (l.shadow.blur / 100.0) * font_size / 2.0;
        let ext = sigma * 3.0 + 2.0;
        (
            ((l.shadow.x / 100.0) * font_size).abs() + ext,
            ((l.shadow.y / 100.0) * font_size).abs() + ext,
        )
    } else {
        (2.0, 2.0)
    };
    let tw = (b.w + mx * 2.0).ceil().max(1.0);
    let th = (b.h + my * 2.0).ceil().max(1.0);
    if tw * th > MAX_TEXT_PIXELS {
        return Paint::None;
    }
    let mut tmp = Canvas::new(tw as u32, th as u32);
    tmp.translate(tw / 2.0, th / 2.0);
    draw_text(&mut tmp, l, b, long);
    Paint::Text(tmp.into_pixmap(), -tw / 2.0, -th / 2.0)
}

/// 在以包围盒中心为原点的坐标系里画文字
fn draw_text(c: &mut Canvas, l: &TextLayer, b: &LayerBox, long: f64) {
    let font_size = font_size_of(l, long);
    let m = text_metrics_of(l, font_size);
    let spec = font_spec(l);
    let spacing = (l.letter_spacing / 100.0) * font_size;

    let mut pad = 0.0;
    if l.background.enabled {
        pad = (l.background.padding / 100.0) * font_size;
        let prev = c.alpha() as f64;
        c.set_alpha(prev * (l.background.opacity / 100.0));
        if let Some(p) = round_rect_path(
            -b.w / 2.0,
            -b.h / 2.0,
            b.w,
            b.h,
            (l.background.radius / 100.0) * font_size,
        ) {
            c.fill_path(&p, color_or_black(&l.background.color));
        }
        c.set_alpha(prev);
    }

    // 首行基线从内容区顶部起排；行高只作用于行与行之间，包围盒与文字贴合
    let content_left = -b.w / 2.0 + pad;
    let top = -b.h / 2.0 + pad;
    let fill = color_or_black(&l.color);

    for (i, line) in m.lines.iter().enumerate() {
        let line_w = m.widths[i];
        if line.is_empty() || line_w <= 0.0 {
            continue;
        }
        let mut x = content_left
            + match l.align {
                TextAlign::Left => 0.0,
                TextAlign::Center => (m.content_w - line_w) / 2.0,
                TextAlign::Right => m.content_w - line_w,
            };
        let y = top + m.lh * i as f64 + m.ascent;

        for ch in line.chars() {
            let Some(g) = fonts::resolve_glyph(&spec, ch) else {
                continue;
            };
            let advance = g.advance as f64 * font_size / g.upem as f64;
            let Some(path) = fonts::glyph_path(&g, font_size, x, y) else {
                x += advance + spacing;
                continue;
            };
            // 描边不带阴影（V1 在 strokeText 前把 shadowColor 置空）
            if l.stroke.enabled {
                c.stroke_path(
                    &path,
                    color_or_black(&l.stroke.color),
                    ((l.stroke.width / 100.0) * font_size * 2.0).max(1.0),
                    LineJoin::Round,
                    2.0,
                );
            }
            if l.shadow.enabled {
                c.fill_shadow(
                    &path,
                    CssColor {
                        r: 0,
                        g: 0,
                        b: 0,
                        a: (l.shadow.opacity / 100.0).clamp(0.0, 1.0) as f32,
                    },
                    (l.shadow.blur / 100.0) * font_size,
                    (l.shadow.x / 100.0) * font_size,
                    (l.shadow.y / 100.0) * font_size,
                );
            }
            c.fill_path(&path, fill);
            x += advance + spacing;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::types::{BaseLayer, ImageLayer, TextBackground, TextShadow, TextStroke};

    fn base(id: &str) -> BaseLayer {
        BaseLayer {
            id: id.to_string(),
            visible: true,
            scale: 10.0,
            opacity: 100.0,
            ..BaseLayer::default()
        }
    }

    fn text(id: &str, content: &str) -> TextLayer {
        TextLayer {
            base: base(id),
            content: content.to_string(),
            font_family: "sans-serif".to_string(),
            font_weight: 400.0,
            color: "#ffffff".to_string(),
            line_height: 1.2,
            ..TextLayer::default()
        }
    }

    fn image(id: &str, asset: &str, aspect: f64) -> ImageLayer {
        ImageLayer {
            base: base(id),
            asset_id: asset.to_string(),
            aspect,
        }
    }

    fn solid(w: u32, h: u32, c: [u8; 4]) -> Pixmap {
        let mut v = Vec::with_capacity((w * h * 4) as usize);
        for _ in 0..(w * h) {
            v.extend_from_slice(&c);
        }
        Pixmap::from_vec(v, tiny_skia::IntSize::from_wh(w, h).unwrap()).unwrap()
    }

    fn px(p: &Pixmap, x: u32, y: u32) -> [u8; 4] {
        let i = ((y * p.width() + x) * 4) as usize;
        let d = p.data();
        [d[i], d[i + 1], d[i + 2], d[i + 3]]
    }

    #[test]
    fn invisible_and_non_positional_layers_are_skipped() {
        let mut t = text("t", "A");
        t.base.visible = false;
        let layers = vec![
            WatermarkLayer::Text(t),
            WatermarkLayer::Border(crate::core::types::BorderLayer::default()),
        ];
        let mut c = Canvas::new(100, 100);
        draw_layers(&mut c, 100.0, 100.0, &layers, &AssetMap::new());
        assert!(c.pixmap().data().iter().all(|v| *v == 0));
    }

    #[test]
    fn image_layer_draws_at_anchor() {
        let l = WatermarkLayer::Image(image("i", "a", 1.0));
        let mut assets = AssetMap::new();
        assets.insert("a".to_string(), Arc::new(solid(10, 10, [255, 0, 0, 255])));
        let mut c = Canvas::new(100, 100);
        draw_layers(&mut c, 100.0, 100.0, &[l], &assets);
        // scale 10% × 长边 100 = 10px，中心在画布中心
        assert_eq!(px(c.pixmap(), 50, 50), [255, 0, 0, 255]);
        assert_eq!(px(c.pixmap(), 46, 46), [255, 0, 0, 255]);
        assert_eq!(px(c.pixmap(), 44, 44)[3], 0);
    }

    #[test]
    fn missing_asset_skips_the_layer() {
        let l = WatermarkLayer::Image(image("i", "nope", 1.0));
        let mut c = Canvas::new(50, 50);
        draw_layers(&mut c, 50.0, 50.0, &[l], &AssetMap::new());
        assert!(c.pixmap().data().iter().all(|v| *v == 0));
    }

    #[test]
    fn text_layer_paints_ink() {
        let l = WatermarkLayer::Text(text("t", "A"));
        let mut c = Canvas::new(200, 200);
        draw_layers(&mut c, 200.0, 200.0, &[l], &AssetMap::new());
        let inked = c
            .pixmap()
            .data()
            .chunks_exact(4)
            .filter(|p| p[3] > 0)
            .count();
        assert!(inked > 20, "inked {inked}");
    }

    #[test]
    fn text_background_paints_a_box() {
        let mut t = text("t", "A");
        t.background = TextBackground {
            enabled: true,
            color: "#ff0000".to_string(),
            opacity: 100.0,
            padding: 10.0,
            radius: 0.0,
        };
        let l = WatermarkLayer::Text(t);
        let b = measure_layer(&l, 200.0, 200.0, &[l.clone()]);
        let mut c = Canvas::new(200, 200);
        draw_layers(&mut c, 200.0, 200.0, &[l], &AssetMap::new());
        // 框的四角（无圆角）应是背景色
        let cx = b.cx.round() as u32;
        let cy = b.cy.round() as u32;
        let corner = px(
            c.pixmap(),
            cx - (b.w / 2.0) as u32 + 1,
            cy - (b.h / 2.0) as u32 + 1,
        );
        assert_eq!(corner, [255, 0, 0, 255], "corner {corner:?}");
    }

    #[test]
    fn opacity_scales_the_whole_layer() {
        let mut t = text("t", "A");
        t.base.opacity = 50.0;
        let l = WatermarkLayer::Text(t);
        let mut c = Canvas::new(200, 200);
        draw_layers(&mut c, 200.0, 200.0, &[l], &AssetMap::new());
        let max_alpha = c.pixmap().data().chunks_exact(4).map(|p| p[3]).max();
        assert!(max_alpha.unwrap() <= 128, "max {max_alpha:?}");
    }

    #[test]
    fn tiles_cover_the_canvas() {
        let mut t = text("t", "A");
        t.base.tile.enabled = true;
        t.base.tile.gap_x = 100.0;
        t.base.tile.gap_y = 100.0;
        let l = WatermarkLayer::Text(t);
        let mut c = Canvas::new(400, 400);
        draw_layers(&mut c, 400.0, 400.0, &[l], &AssetMap::new());
        // 网格铺满：四个象限都有墨迹
        let quad = |x0: u32, y0: u32| {
            let mut n = 0;
            for y in y0..y0 + 200 {
                for x in x0..x0 + 200 {
                    if px(c.pixmap(), x, y)[3] > 0 {
                        n += 1;
                    }
                }
            }
            n
        };
        assert!(quad(0, 0) > 0 && quad(200, 0) > 0 && quad(0, 200) > 0 && quad(200, 200) > 0);
    }

    #[test]
    fn stroke_widens_ink() {
        let plain = WatermarkLayer::Text(text("t", "A"));
        let mut stroked = text("t", "A");
        stroked.stroke = TextStroke {
            enabled: true,
            width: 10.0,
            color: "#00ff00".to_string(),
        };
        let stroked = WatermarkLayer::Text(stroked);
        let count = |l: &WatermarkLayer| {
            let mut c = Canvas::new(200, 200);
            draw_layers(
                &mut c,
                200.0,
                200.0,
                std::slice::from_ref(l),
                &AssetMap::new(),
            );
            c.pixmap()
                .data()
                .chunks_exact(4)
                .filter(|p| p[3] > 0)
                .count()
        };
        assert!(count(&stroked) > count(&plain));
    }

    #[test]
    fn shadow_adds_soft_ink_outside_the_glyph() {
        let mut t = text("t", "A");
        t.shadow = TextShadow {
            enabled: true,
            blur: 40.0,
            opacity: 100.0,
            x: 30.0,
            y: 30.0,
        };
        let l = WatermarkLayer::Text(t);
        let mut c = Canvas::new(300, 300);
        draw_layers(&mut c, 300.0, 300.0, &[l], &AssetMap::new());
        let inked = c
            .pixmap()
            .data()
            .chunks_exact(4)
            .filter(|p| p[3] > 0)
            .count();
        let mut plain = Canvas::new(300, 300);
        draw_layers(
            &mut plain,
            300.0,
            300.0,
            &[WatermarkLayer::Text(text("t", "A"))],
            &AssetMap::new(),
        );
        let plain_inked = plain
            .pixmap()
            .data()
            .chunks_exact(4)
            .filter(|p| p[3] > 0)
            .count();
        assert!(inked > plain_inked, "{inked} vs {plain_inked}");
    }

    #[test]
    fn align_moves_lines_within_the_content_box() {
        let mut t = text("t", "A\nAAAA");
        t.align = TextAlign::Right;
        let right = WatermarkLayer::Text(t.clone());
        t.align = TextAlign::Left;
        let left = WatermarkLayer::Text(t);
        // 只看首行（较窄的那行）：右对齐把它推到内容区右侧
        let first_line_min_x = |l: &WatermarkLayer| {
            let b = measure_layer(l, 400.0, 400.0, std::slice::from_ref(l));
            let mut c = Canvas::new(400, 400);
            draw_layers(
                &mut c,
                400.0,
                400.0,
                std::slice::from_ref(l),
                &AssetMap::new(),
            );
            let y0 = (b.cy - b.h / 2.0).max(0.0) as u32;
            let y1 = (b.cy - b.h / 2.0 + b.h * 0.4).min(399.0) as u32;
            let mut min_x = u32::MAX;
            for y in y0..=y1 {
                for x in 0..400 {
                    if px(c.pixmap(), x, y)[3] > 0 {
                        min_x = min_x.min(x);
                    }
                }
            }
            min_x
        };
        assert!(first_line_min_x(&right) > first_line_min_x(&left));
    }
}
