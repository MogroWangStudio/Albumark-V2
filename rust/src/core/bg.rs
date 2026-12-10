//! 背景水印的共享绘制核心（对应 V1 的 `core/bg.ts`）：布局、背景铺满模糊、
//! 照片投影 / 圆角、边框环带。
//!
//! 导出合成、预览、工作室样张与图库缩略图四处共用同一份实现——预览与导出
//! 所见即所得由这里保证。

use crate::core::canvas::{blur_pixmap, round_rect_path, Canvas, CssColor};
use crate::core::types::{BackgroundLayer, BorderLayer};
use crate::core::wm_units::wm_unit;
use tiny_skia::Pixmap;

/// 边框各边的总宽度（多层边框累加）。有背景时边框以「环带」画在照片外围
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct BorderTotals {
    pub top: f64,
    pub right: f64,
    pub bottom: f64,
    pub left: f64,
}

pub fn border_totals(borders: &[&BorderLayer]) -> BorderTotals {
    let mut t = BorderTotals::default();
    for b in borders {
        t.top += b.top;
        t.right += b.right;
        t.bottom += b.bottom;
        t.left += b.left;
    }
    t
}

/// 背景图宽高比：custom 取素材比例，self（当前照片自身）取照片比例
pub fn background_aspect(bg: &BackgroundLayer, photo_w: f64, photo_h: f64) -> f64 {
    if bg.source == crate::core::types::BgSource::Custom {
        return match bg.aspect {
            Some(a) if a > 0.0 => a,
            _ => 1.0,
        };
    }
    if photo_h > 0.0 {
        photo_w / photo_h
    } else {
        1.0
    }
}

/// 画幅比例预设（fit=background 时可选）：free = 按背景图比例（原有行为）；
/// 其余表示画幅形状，**方向跟随照片**——横照片取预设的横版（4:5 → 5:4），
/// 竖照片取竖版（4:5 → 4:5），符合摄影画幅的方向直觉。
pub const BG_RATIO_PRESETS: &[(&str, f64)] = &[
    ("free", 0.0),
    ("1:1", 1.0),
    ("4:5", 4.0 / 5.0),
    ("3:2", 3.0 / 2.0),
    ("16:9", 16.0 / 9.0),
];

/// 解析预设为「画布宽 / 高」：横照片取横版形式（较大值），竖照片取竖版
pub fn bg_ratio_value(value: Option<&str>, photo_w: f64, photo_h: f64) -> Option<f64> {
    let preset = BG_RATIO_PRESETS
        .iter()
        .find(|(v, _)| Some(*v) == value)
        .copied()?;
    if preset.1 <= 0.0 {
        return None;
    }
    let landscape = preset.1.max(1.0 / preset.1);
    Some(if photo_w >= photo_h {
        landscape
    } else {
        1.0 / landscape
    })
}

/// 背景水印的画布布局结果
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct BgFrameLayout {
    /// 最终画布尺寸（照片 + 背景外扩）
    pub frame_w: f64,
    pub frame_h: f64,
    /// 照片矩形在画布中的位置与尺寸（已含 photoScale 与 offsetX/Y）
    pub photo_x: f64,
    pub photo_y: f64,
    pub photo_w: f64,
    pub photo_h: f64,
}

/// 背景水印的画布布局。`w` / `h` 为照片（裁剪后、不含边框）在当前渲染分辨率
/// 下的尺寸；照片位移以长边 1000px 的参考画布为基准，这里按照片长边换算，
/// 导出缩放、预览低清渲染、缩略图各不相同也能保持同一构图。
///
/// - fit=background：画布按背景图宽高比适配照片（照片完整置于画布内），
///   「外扩程度」决定照片的面积占比余量——0 为贴边基准，100 时照片约占画布
///   四分之一面积；选取了画幅比例预设（ratio ≠ free）时画布比例锁定为预设值
///   （方向跟随照片），照片边界顶住时另一维跟随以保持比例。
/// - fit=custom：横 / 纵外扩按照片边长百分比、两侧对称。
pub fn layout_background_frame(
    bg: &BackgroundLayer,
    w: f64,
    h: f64,
    bg_aspect: f64,
) -> BgFrameLayout {
    let (frame_w, frame_h);
    if bg.fit == crate::core::types::BgFit::Custom {
        frame_w = (w + 2.0 * w * (bg.expand_x / 100.0)).round();
        frame_h = (h + 2.0 * h * (bg.expand_y / 100.0)).round();
    } else {
        // 程度 0-100 → 照片面积占比 1 → 0.25
        let fill = 1.0 - (bg.expand.clamp(0.0, 100.0) / 100.0) * 0.75;
        let area = (w * h) / fill.max(0.05);
        let ratio = bg_ratio_value(bg.ratio.as_deref(), w, h);
        let r = ratio.unwrap_or(bg_aspect).max(0.05);
        if ratio.is_some() {
            // 预设模式：比例严格锁定为 r，且照片完整置于画布内——以照片的
            // 「r 比例外接矩形」为最小画布，外扩程度在其上按面积放大
            let mut base_w = w.max(h * r);
            let mut base_h = base_w / r;
            if base_h < h {
                base_h = h;
                base_w = h * r;
            }
            let target = (base_w * base_h).max(area);
            let mut fw = base_w.ceil().max((target * r).sqrt().round());
            let mut fh = (fw / r).round();
            if fh < base_h {
                fh = base_h.ceil();
                fw = (fh * r).round();
            }
            frame_w = fw;
            frame_h = fh;
        } else {
            // 自由模式（背景图比例）：面积取 fill 折算值，边界只保证照片完整
            frame_w = w.max((area * r).sqrt().round());
            frame_h = h.max((area / r).sqrt().round());
        }
    }
    let s = bg.photo_scale / 100.0;
    let photo_w = w * s;
    let photo_h = h * s;
    let unit = wm_unit(w, h);
    BgFrameLayout {
        frame_w,
        frame_h,
        photo_x: (frame_w - photo_w) / 2.0 + bg.offset_x * unit,
        photo_y: (frame_h - photo_h) / 2.0 + bg.offset_y * unit,
        photo_w,
        photo_h,
    }
}

/// 高斯模糊强度（0-100）→ 模糊半径（画布长边的百分比，封顶约 6%）
pub fn blur_radius_px(bg: &BackgroundLayer, frame_w: f64, frame_h: f64) -> f64 {
    (bg.blur / 100.0) * frame_w.max(frame_h) * 0.06
}

/// 背景位图按 cover 铺满画布并施加高斯模糊，返回尺寸恰为 `fw` × `fh` 的画布。
///
/// 大半径先降采样再模糊再放大（大模糊本就是低频信息，视觉等效、开销大幅
/// 下降）；绘制范围向四周外溢一个模糊半径再裁回，避免边缘半透明。
/// `src_rect` 可指定源位图中作为背景的子区域（预览里 self 背景取照片部分，
/// 不含边框环带）。
pub fn render_blurred_cover(
    src: &Pixmap,
    fw: f64,
    fh: f64,
    blur_px: f64,
    src_rect: Option<[f64; 4]>,
) -> Pixmap {
    let blur = blur_px.max(0.0);
    let [sx, sy, sw, sh] = src_rect.unwrap_or([0.0, 0.0, src.width() as f64, src.height() as f64]);
    // 降采样系数：模糊半径越大越不需要全分辨率，上限 4
    let ds = if blur > 8.0 {
        (blur / 8.0).clamp(1.0, 4.0)
    } else {
        1.0
    };
    let tw = ((fw + blur * 2.0) / ds).round().max(1.0);
    let th = ((fh + blur * 2.0) / ds).round().max(1.0);
    let mut t = Canvas::new(tw as u32, th as u32);
    // cover：铺满（含外溢区域），居中裁剪
    let scale = (tw / sw).max(th / sh);
    let dw = sw * scale;
    let dh = sh * scale;
    t.draw_image(
        src,
        Some([sx, sy, sw, sh]),
        (tw - dw) / 2.0,
        (th - dh) / 2.0,
        dw,
        dh,
    );
    let source = if blur > 0.0 {
        blur_pixmap(t.pixmap(), (blur / ds) as f32)
    } else {
        t.into_pixmap()
    };
    let ow = fw.round().max(1.0) as u32;
    let oh = fh.round().max(1.0) as u32;
    let mut out = Canvas::new(ow, oh);
    out.draw_pixmap(&source, -blur, -blur, fw + blur * 2.0, fh + blur * 2.0);
    out.into_pixmap()
}

/// 照片阴影参数：强度 0-100 → 模糊半径 / 不透明度 / 下移量（按画布长边折算）
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PhotoShadow {
    pub blur: f64,
    pub alpha: f64,
    pub offset_y: f64,
}

pub fn photo_shadow(bg: &BackgroundLayer, frame_w: f64, frame_h: f64) -> PhotoShadow {
    let long = frame_w.max(frame_h);
    let k = bg.shadow / 100.0;
    PhotoShadow {
        blur: k * long * 0.03,
        alpha: k * 0.55,
        offset_y: k * long * 0.012,
    }
}

/// 在已铺好的背景图上叠加颜色遮罩（背景水印的可选色调层，照片之下）。
/// 透明度为 0 时不绘制——缺省 / 旧数据无此字段即无遮罩。
pub fn paint_overlay(canvas: &mut Canvas, bg: &BackgroundLayer, frame_w: f64, frame_h: f64) {
    let opacity = bg.overlay_opacity.unwrap_or(0.0) / 100.0;
    let Some(color) = bg.overlay_color.as_deref() else {
        return;
    };
    if opacity <= 0.0 {
        return;
    }
    canvas.save();
    canvas.set_alpha(opacity);
    canvas.fill_rect(
        0.0,
        0.0,
        frame_w,
        frame_h,
        crate::core::canvas::color_or_black(color),
    );
    canvas.restore();
}

/// 把照片（可含边框环带）绘制到背景画布上：先按外轮廓投下圆角矩形阴影，
/// 再按圆角裁剪、等比缩放绘制。
///
/// `photo` 为照片 + 环带位图，`photo_w` / `photo_h` 为其中照片部分在当前渲染
/// 分辨率下的尺寸，`layout.photo_w` / `layout.photo_h` 为目标显示尺寸。环带是
/// 照片的边框，随照片等比缩放；圆角作用于「照片 + 环带」组合外轮廓（环带总宽
/// 按缩放折算后叠加到圆角半径上）。
pub fn paint_photo_on_background(
    canvas: &mut Canvas,
    photo: &Pixmap,
    photo_w: f64,
    photo_h: f64,
    layout: &BgFrameLayout,
    bg: &BackgroundLayer,
    borders: &[&BorderLayer],
) {
    let tot = border_totals(borders);
    let unit = wm_unit(photo_w, photo_h);
    // 照片缩放系数；位图整体（照片 + 环带）一起缩放
    let s = layout.photo_w / photo_w.max(1.0);
    let band_l = tot.left * unit * s;
    let band_t = tot.top * unit * s;
    let band_r = tot.right * unit * s;
    let band_b = tot.bottom * unit * s;
    let dx = layout.photo_x - band_l;
    let dy = layout.photo_y - band_t;
    let dw = (photo_w + (tot.left + tot.right) * unit) * s;
    let dh = (photo_h + (tot.top + tot.bottom) * unit) * s;
    let radius = bg.radius * unit * s + band_l.max(band_t).max(band_r).max(band_b);
    let path = round_rect_path(dx, dy, dw, dh, radius);

    canvas.save();
    if bg.shadow > 0.0 {
        let sh = photo_shadow(bg, layout.frame_w, layout.frame_h);
        // 先填充外轮廓路径投下阴影：照片不透明，填充本身会被完全盖住
        if let Some(p) = &path {
            canvas.save();
            canvas.fill_shadow(
                p,
                CssColor {
                    r: 0,
                    g: 0,
                    b: 0,
                    a: sh.alpha as f32,
                },
                sh.blur,
                0.0,
                sh.offset_y,
            );
            canvas.fill_path(p, CssColor::BLACK);
            canvas.restore();
        }
    }
    if (bg.radius > 0.0 || !borders.is_empty()) && path.is_some() {
        canvas.clip_path(path.as_ref().expect("path"));
    }
    canvas.draw_pixmap(photo, dx, dy, dw, dh);
    canvas.restore();
}

/// 有背景水印时把边框画成照片外围的「环带」（不扩展画布），返回含环带的
/// 照片位图（无边框时原样返回照片的克隆）。列表靠前者更贴近照片（画在内层），
/// 与边框扩展画布的顺序一致。
pub fn paint_border_band(photo: &Pixmap, borders: &[&BorderLayer]) -> Pixmap {
    let tot = border_totals(borders);
    let unit = wm_unit(photo.width() as f64, photo.height() as f64);
    let bt = (tot.top * unit).round();
    let br = (tot.right * unit).round();
    let bb = (tot.bottom * unit).round();
    let bl = (tot.left * unit).round();
    if bt == 0.0 && br == 0.0 && bb == 0.0 && bl == 0.0 {
        return photo.clone();
    }
    let bw = (photo.width() as f64 + bl + br).max(1.0) as u32;
    let bh = (photo.height() as f64 + bt + bb).max(1.0) as u32;
    let mut band = Canvas::new(bw, bh);
    // 从最外层往里逐层画色环，最后放照片：与扩展画布版顺序一致
    let (mut rx, mut ry) = (0.0f64, 0.0f64);
    let (mut rw, mut rh) = (bw as f64, bh as f64);
    for b in borders.iter().rev() {
        let t = (b.top * unit).round();
        let r = (b.right * unit).round();
        let bo = (b.bottom * unit).round();
        let l = (b.left * unit).round();
        band.fill_rect(
            rx,
            ry,
            rw,
            t,
            crate::core::canvas::color_or_black(&b.color_top),
        );
        band.fill_rect(
            rx,
            ry + rh - bo,
            rw,
            bo,
            crate::core::canvas::color_or_black(&b.color_bottom),
        );
        band.fill_rect(
            rx,
            ry + t,
            l,
            rh - t - bo,
            crate::core::canvas::color_or_black(&b.color_left),
        );
        band.fill_rect(
            rx + rw - r,
            ry + t,
            r,
            rh - t - bo,
            crate::core::canvas::color_or_black(&b.color_right),
        );
        rx += l;
        ry += t;
        rw -= l + r;
        rh -= t + bo;
    }
    band.draw_pixmap(photo, bl, bt, photo.width() as f64, photo.height() as f64);
    band.into_pixmap()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::types::{BgFit, BgSource};

    fn bg() -> BackgroundLayer {
        BackgroundLayer {
            photo_scale: 100.0,
            ..BackgroundLayer::default()
        }
    }

    fn border(top: f64, right: f64, bottom: f64, left: f64) -> BorderLayer {
        BorderLayer {
            top,
            right,
            bottom,
            left,
            color_top: "#ff0000".to_string(),
            color_right: "#00ff00".to_string(),
            color_bottom: "#0000ff".to_string(),
            color_left: "#ffff00".to_string(),
            ..BorderLayer::default()
        }
    }

    fn px(p: &Pixmap, x: u32, y: u32) -> [u8; 4] {
        let i = ((y * p.width() + x) * 4) as usize;
        let d = p.data();
        [d[i], d[i + 1], d[i + 2], d[i + 3]]
    }

    fn solid(w: u32, h: u32, c: [u8; 4]) -> Pixmap {
        let mut v = Vec::with_capacity((w * h * 4) as usize);
        for _ in 0..(w * h) {
            v.extend_from_slice(&c);
        }
        Pixmap::from_vec(v, tiny_skia::IntSize::from_wh(w, h).unwrap()).unwrap()
    }

    #[test]
    fn totals_sum_every_border() {
        let a = border(1.0, 2.0, 3.0, 4.0);
        let b = border(10.0, 20.0, 30.0, 40.0);
        let t = border_totals(&[&a, &b]);
        assert_eq!((t.top, t.right, t.bottom, t.left), (11.0, 22.0, 33.0, 44.0));
    }

    #[test]
    fn aspect_follows_source() {
        let mut b = bg();
        assert_eq!(background_aspect(&b, 400.0, 200.0), 2.0);
        b.source = BgSource::Custom;
        b.aspect = Some(0.5);
        assert_eq!(background_aspect(&b, 400.0, 200.0), 0.5);
        b.aspect = None;
        assert_eq!(background_aspect(&b, 400.0, 200.0), 1.0);
    }

    #[test]
    fn ratio_presets_follow_photo_orientation() {
        assert_eq!(bg_ratio_value(Some("free"), 100.0, 50.0), None);
        assert_eq!(bg_ratio_value(Some("4:5"), 100.0, 50.0), Some(1.25));
        assert_eq!(bg_ratio_value(Some("4:5"), 50.0, 100.0), Some(0.8));
        assert_eq!(bg_ratio_value(Some("1:1"), 50.0, 100.0), Some(1.0));
        assert_eq!(bg_ratio_value(Some("nope"), 100.0, 50.0), None);
    }

    #[test]
    fn custom_fit_expands_symmetrically() {
        let mut b = bg();
        b.fit = BgFit::Custom;
        b.expand_x = 10.0;
        b.expand_y = 50.0;
        let l = layout_background_frame(&b, 200.0, 100.0, 2.0);
        assert_eq!((l.frame_w, l.frame_h), (240.0, 200.0));
        assert_eq!((l.photo_x, l.photo_y), (20.0, 50.0));
    }

    #[test]
    fn expand_zero_is_edge_to_edge() {
        let b = bg();
        // expand = 0 → fill = 1 → 画布面积 = 照片面积；比例取背景图比例
        let l = layout_background_frame(&b, 200.0, 100.0, 2.0);
        assert_eq!((l.frame_w, l.frame_h), (200.0, 100.0));
    }

    #[test]
    fn expand_100_quarters_the_photo_area() {
        let mut b = bg();
        b.expand = 100.0;
        let l = layout_background_frame(&b, 200.0, 100.0, 2.0);
        let area = l.frame_w * l.frame_h;
        assert!((area - 200.0 * 100.0 * 4.0).abs() < 1.0, "area {area}");
    }

    #[test]
    fn ratio_preset_locks_aspect_and_contains_photo() {
        let mut b = bg();
        b.ratio = Some("1:1".to_string());
        b.expand = 50.0;
        let l = layout_background_frame(&b, 400.0, 200.0, 2.0);
        assert!((l.frame_w - l.frame_h).abs() <= 1.0);
        assert!(l.frame_w >= 400.0 && l.frame_h >= 200.0);
    }

    #[test]
    fn photo_scale_and_offset_move_the_photo() {
        let mut b = bg();
        b.fit = BgFit::Custom;
        b.expand_x = 0.0;
        b.expand_y = 0.0;
        b.photo_scale = 50.0;
        b.offset_x = 10.0;
        let l = layout_background_frame(&b, 1000.0, 500.0, 2.0);
        assert_eq!((l.photo_w, l.photo_h), (500.0, 250.0));
        // unit = 1（长边 1000）
        assert_eq!(l.photo_x, 250.0 + 10.0);
        assert_eq!(l.photo_y, 125.0);
    }

    #[test]
    fn blur_radius_caps_at_six_percent() {
        let mut b = bg();
        b.blur = 100.0;
        assert_eq!(blur_radius_px(&b, 1000.0, 500.0), 60.0);
        b.blur = 50.0;
        assert_eq!(blur_radius_px(&b, 1000.0, 500.0), 30.0);
    }

    #[test]
    fn blurred_cover_fills_the_frame() {
        let src = solid(4, 4, [255, 0, 0, 255]);
        let out = render_blurred_cover(&src, 40.0, 20.0, 0.0, None);
        assert_eq!((out.width(), out.height()), (40, 20));
        assert_eq!(px(&out, 20, 10), [255, 0, 0, 255]);
        // 四角也是满的（cover 不留边）
        assert_eq!(px(&out, 0, 0)[3], 255);
        assert_eq!(px(&out, 39, 19)[3], 255);
    }

    #[test]
    fn blurred_cover_keeps_edges_opaque() {
        let src = solid(4, 4, [255, 0, 0, 255]);
        let out = render_blurred_cover(&src, 60.0, 60.0, 20.0, None);
        assert_eq!((out.width(), out.height()), (60, 60));
        // 外溢一个模糊半径再裁回：边缘不因模糊变透明
        assert!(
            px(&out, 0, 0)[3] > 200,
            "corner alpha {}",
            px(&out, 0, 0)[3]
        );
        assert!(px(&out, 59, 59)[3] > 200);
    }

    #[test]
    fn border_band_wraps_the_photo() {
        let photo = solid(10, 10, [255, 255, 255, 255]);
        let b = border(10.0, 10.0, 10.0, 10.0);
        // 长边 10 → unit = 0.01 → 每边 0.1px → round 后为 0：不画环带
        let band = paint_border_band(&photo, &[&b]);
        assert_eq!((band.width(), band.height()), (10, 10));

        let photo = solid(1000, 1000, [255, 255, 255, 255]);
        let band = paint_border_band(&photo, &[&b]);
        // 长边 1000 → unit = 1 → 每边 10px
        assert_eq!((band.width(), band.height()), (1020, 1020));
        assert_eq!(px(&band, 5, 5), [255, 0, 0, 255]); // 上
        assert_eq!(px(&band, 5, 1015), [0, 0, 255, 255]); // 下
        assert_eq!(px(&band, 5, 500), [255, 255, 0, 255]); // 左
        assert_eq!(px(&band, 1015, 500), [0, 255, 0, 255]); // 右
        assert_eq!(px(&band, 500, 500), [255, 255, 255, 255]); // 照片
    }

    #[test]
    fn border_band_stacks_outermost_last() {
        let photo = solid(1000, 1000, [255, 255, 255, 255]);
        let inner = border(10.0, 10.0, 10.0, 10.0);
        let mut outer = border(10.0, 10.0, 10.0, 10.0);
        outer.color_top = "#000000".to_string();
        // 列表靠前者更贴近照片：inner 在里层，outer 在外层
        let band = paint_border_band(&photo, &[&inner, &outer]);
        assert_eq!((band.width(), band.height()), (1040, 1040));
        assert_eq!(px(&band, 5, 5), [0, 0, 0, 255]); // 最外圈是 outer
        assert_eq!(px(&band, 15, 15), [255, 0, 0, 255]); // 往里一圈是 inner
    }

    #[test]
    fn photo_shadow_scales_with_strength() {
        let mut b = bg();
        b.shadow = 0.0;
        assert_eq!(photo_shadow(&b, 1000.0, 1000.0).alpha, 0.0);
        b.shadow = 100.0;
        let sh = photo_shadow(&b, 1000.0, 1000.0);
        assert_eq!((sh.blur, sh.alpha, sh.offset_y), (30.0, 0.55, 12.0));
    }

    #[test]
    fn overlay_is_skipped_when_transparent() {
        let mut b = bg();
        let mut c = Canvas::new(4, 4);
        paint_overlay(&mut c, &b, 4.0, 4.0);
        assert_eq!(px(c.pixmap(), 1, 1), [0, 0, 0, 0]);
        b.overlay_color = Some("#ffffff".to_string());
        b.overlay_opacity = Some(100.0);
        paint_overlay(&mut c, &b, 4.0, 4.0);
        assert_eq!(px(c.pixmap(), 1, 1), [255, 255, 255, 255]);
    }

    #[test]
    fn photo_on_background_respects_radius_clip() {
        let photo = solid(100, 100, [255, 255, 255, 255]);
        let mut b = bg();
        b.radius = 100.0; // 设计像素，长边 1000 基准 → unit 0.1 → 10px
        let layout = BgFrameLayout {
            frame_w: 200.0,
            frame_h: 200.0,
            photo_x: 50.0,
            photo_y: 50.0,
            photo_w: 100.0,
            photo_h: 100.0,
        };
        let mut c = Canvas::new(200, 200);
        paint_photo_on_background(&mut c, &photo, 100.0, 100.0, &layout, &b, &[]);
        // 圆角把四角裁掉
        assert_eq!(px(c.pixmap(), 50, 50)[3], 0);
        assert_eq!(px(c.pixmap(), 100, 100), [255, 255, 255, 255]);
    }
}
