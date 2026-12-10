//! Canvas 2D 的最小子集：预乘 RGBA 画布 + world transform + 裁剪遮罩。
//!
//! tiny-skia 0.12 取消了 `Canvas`，只提供低层 API（变换、裁剪、样式都要自己管），
//! 所以这里按浏览器 Canvas 2D 的语义包一层：`save/restore`、`translate/rotate/scale`、
//! `globalAlpha`、`globalCompositeOperation`、`clip`、`drawImage`（含高质量缩小）。
//! 渲染管线（`draw` / `bg` / `compose`）只通过这一层作画，
//! 这样「预览 == 导出」不依赖两套实现。

use image::{imageops::FilterType, ExtendedColorType, RgbaImage};
use tiny_skia::{
    BlendMode, Color, FillRule, FilterQuality, IntRect, IntSize, LineJoin, Mask, Paint, Path,
    PathBuilder, Pattern, Pixmap, Rect, Shader, SpreadMode, Stroke, Transform,
};

/* ------------------------------------------------------------------ 颜色 */

/// 解析后的 CSS 颜色（非预乘，alpha 为 0..1）
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CssColor {
    pub r: u8,
    pub g: u8,
    pub b: u8,
    pub a: f32,
}

impl CssColor {
    pub const BLACK: CssColor = CssColor {
        r: 0,
        g: 0,
        b: 0,
        a: 1.0,
    };
    pub const WHITE: CssColor = CssColor {
        r: 255,
        g: 255,
        b: 255,
        a: 1.0,
    };
    pub const TRANSPARENT: CssColor = CssColor {
        r: 0,
        g: 0,
        b: 0,
        a: 0.0,
    };

    /// 转成 tiny-skia 的预乘颜色，再乘上 `alpha`（对应 ctx.globalAlpha）
    pub fn to_skia(self, alpha: f32) -> Color {
        let a = (self.a * alpha).clamp(0.0, 1.0);
        let k = a / 255.0;
        Color::from_rgba(self.r as f32 * k, self.g as f32 * k, self.b as f32 * k, a)
            .unwrap_or(Color::TRANSPARENT)
    }
}

fn hex_pair(s: &str) -> Option<u8> {
    u8::from_str_radix(s, 16).ok()
}

/// 解析图层里存的 CSS 颜色：`#rgb` / `#rgba` / `#rrggbb` / `#rrggbbaa` /
/// `rgb()` / `rgba()` / `transparent`。V1 的取色器只会写前两种，
/// 其余是为了兼容手写与旧数据。
pub fn parse_css_color(input: &str) -> Option<CssColor> {
    let s = input.trim();
    if s.is_empty() {
        return None;
    }
    let lower = s.to_ascii_lowercase();
    if let Some(hex) = lower.strip_prefix('#') {
        let d: Vec<u8> = hex
            .chars()
            .filter_map(|c| hex_pair(&c.to_string()))
            .collect();
        if hex.len() == 3 || hex.len() == 4 {
            if d.len() != hex.len() {
                return None;
            }
            let dup = |v: u8| v * 17;
            return Some(CssColor {
                r: dup(d[0]),
                g: dup(d[1]),
                b: dup(d[2]),
                a: if d.len() == 4 {
                    dup(d[3]) as f32 / 255.0
                } else {
                    1.0
                },
            });
        }
        if hex.len() == 6 || hex.len() == 8 {
            let byte = |i: usize| hex_pair(&hex[i..i + 2]);
            return Some(CssColor {
                r: byte(0)?,
                g: byte(2)?,
                b: byte(4)?,
                a: if hex.len() == 8 {
                    byte(6)? as f32 / 255.0
                } else {
                    1.0
                },
            });
        }
        return None;
    }
    if let Some(inner) = lower
        .strip_prefix("rgba(")
        .or_else(|| lower.strip_prefix("rgb("))
        .and_then(|v| v.strip_suffix(')'))
    {
        let parts: Vec<&str> = inner
            .split(|c: char| c == ',' || c == '/' || c.is_whitespace())
            .filter(|p| !p.is_empty())
            .collect();
        if parts.len() < 3 {
            return None;
        }
        let chan = |p: &str| -> Option<u8> {
            let v: f32 = p.trim_end_matches('%').parse().ok()?;
            let v = if p.ends_with('%') { v * 2.55 } else { v };
            Some(v.round().clamp(0.0, 255.0) as u8)
        };
        let alpha = if parts.len() > 3 {
            let p = parts[3];
            let v: f32 = p.trim_end_matches('%').parse().ok()?;
            Some(if p.ends_with('%') { v / 100.0 } else { v }.clamp(0.0, 1.0))
        } else {
            Some(1.0)
        };
        return Some(CssColor {
            r: chan(parts[0])?,
            g: chan(parts[1])?,
            b: chan(parts[2])?,
            a: alpha?,
        });
    }
    Some(match lower.as_str() {
        "transparent" => CssColor::TRANSPARENT,
        "black" => CssColor::BLACK,
        "white" => CssColor::WHITE,
        "red" => CssColor {
            r: 255,
            g: 0,
            b: 0,
            a: 1.0,
        },
        "green" => CssColor {
            r: 0,
            g: 128,
            b: 0,
            a: 1.0,
        },
        "blue" => CssColor {
            r: 0,
            g: 0,
            b: 255,
            a: 1.0,
        },
        "gray" | "grey" => CssColor {
            r: 128,
            g: 128,
            b: 128,
            a: 1.0,
        },
        "yellow" => CssColor {
            r: 255,
            g: 255,
            b: 0,
            a: 1.0,
        },
        _ => return None,
    })
}

/// 解析失败时退回黑色（V1 的 canvas 对非法颜色是「保持上一个值」，
/// 这里没有状态可保持，取黑保证不出透明洞）。
pub fn color_or_black(s: &str) -> CssColor {
    parse_css_color(s).unwrap_or(CssColor::BLACK)
}

/* ------------------------------------------------------------------ 路径 */

/// `roundRectPath`：圆角半径被夹到 `min(r, w/2, h/2)`，与 V1 的 `bg.ts` 一致
pub fn round_rect_path(x: f64, y: f64, w: f64, h: f64, r: f64) -> Option<Path> {
    if !(w > 0.0 && h > 0.0) {
        return None;
    }
    let rr = r.max(0.0).min(w / 2.0).min(h / 2.0) as f32;
    let (x, y, w, h) = (x as f32, y as f32, w as f32, h as f32);
    let mut pb = PathBuilder::new();
    pb.move_to(x + rr, y);
    // arcTo 的等价：切线交点 + 二次贝塞尔近似
    let k = 0.552_284_8_f32 * rr;
    pb.line_to(x + w - rr, y);
    pb.cubic_to(x + w - rr + k, y, x + w, y + rr - k, x + w, y + rr);
    pb.line_to(x + w, y + h - rr);
    pb.cubic_to(
        x + w,
        y + h - rr + k,
        x + w - rr + k,
        y + h,
        x + w - rr,
        y + h,
    );
    pb.line_to(x + rr, y + h);
    pb.cubic_to(x + rr - k, y + h, x, y + h - rr + k, x, y + h - rr);
    pb.line_to(x, y + rr);
    pb.cubic_to(x, y + rr - k, x + rr - k, y, x + rr, y);
    pb.close();
    pb.finish()
}

/* ------------------------------------------------------------------ 画布 */

#[derive(Clone)]
struct State {
    transform: Transform,
    clip: Option<Mask>,
    alpha: f32,
    blend: BlendMode,
}

pub struct Canvas {
    pixmap: Pixmap,
    transform: Transform,
    clip: Option<Mask>,
    alpha: f32,
    blend: BlendMode,
    stack: Vec<State>,
}

impl Canvas {
    pub fn new(w: u32, h: u32) -> Canvas {
        Canvas::from_pixmap(Pixmap::new(w.max(1), h.max(1)).expect("pixmap"))
    }

    pub fn from_pixmap(pixmap: Pixmap) -> Canvas {
        Canvas {
            pixmap,
            transform: Transform::identity(),
            clip: None,
            alpha: 1.0,
            blend: BlendMode::SourceOver,
            stack: Vec::new(),
        }
    }

    pub fn width(&self) -> u32 {
        self.pixmap.width()
    }

    pub fn height(&self) -> u32 {
        self.pixmap.height()
    }

    pub fn pixmap(&self) -> &Pixmap {
        &self.pixmap
    }

    pub fn into_pixmap(self) -> Pixmap {
        self.pixmap
    }

    pub fn transform(&self) -> Transform {
        self.transform
    }

    /// 当前变换在 x / y 方向上的缩放系数（旋转不影响长度）
    fn ctm_scale_xy(&self) -> (f64, f64) {
        let t = &self.transform;
        (
            (t.sx as f64).hypot(t.ky as f64),
            (t.kx as f64).hypot(t.sy as f64),
        )
    }

    fn ctm_scale(&self) -> f64 {
        let (x, y) = self.ctm_scale_xy();
        x.min(y)
    }

    pub fn save(&mut self) {
        self.stack.push(State {
            transform: self.transform,
            clip: self.clip.clone(),
            alpha: self.alpha,
            blend: self.blend,
        });
    }

    pub fn restore(&mut self) {
        if let Some(s) = self.stack.pop() {
            self.transform = s.transform;
            self.clip = s.clip;
            self.alpha = s.alpha;
            self.blend = s.blend;
        }
    }

    pub fn translate(&mut self, x: f64, y: f64) {
        self.transform = self
            .transform
            .pre_concat(Transform::from_translate(x as f32, y as f32));
    }

    /// 角度制，方向与 `ctx.rotate` 一致（y 轴向下时顺时针）
    pub fn rotate_deg(&mut self, deg: f64) {
        self.transform = self
            .transform
            .pre_concat(Transform::from_rotate(deg as f32));
    }

    pub fn scale(&mut self, sx: f64, sy: f64) {
        self.transform = self
            .transform
            .pre_concat(Transform::from_scale(sx as f32, sy as f32));
    }

    pub fn set_alpha(&mut self, a: f64) {
        self.alpha = a.clamp(0.0, 1.0) as f32;
    }

    pub fn alpha(&self) -> f32 {
        self.alpha
    }

    pub fn set_blend(&mut self, b: BlendMode) {
        self.blend = b;
    }

    pub fn fill_rect(&mut self, x: f64, y: f64, w: f64, h: f64, color: CssColor) {
        let Some(rect) = Rect::from_xywh(x as f32, y as f32, w as f32, h as f32) else {
            return;
        };
        let paint = Paint {
            shader: Shader::SolidColor(color.to_skia(self.alpha)),
            blend_mode: self.blend,
            anti_alias: true,
            ..Paint::default()
        };
        self.pixmap
            .fill_rect(rect, &paint, self.transform, self.clip.as_ref());
    }

    pub fn fill_path(&mut self, path: &Path, color: CssColor) {
        let paint = Paint {
            shader: Shader::SolidColor(color.to_skia(self.alpha)),
            blend_mode: self.blend,
            anti_alias: true,
            ..Paint::default()
        };
        self.pixmap.fill_path(
            path,
            &paint,
            FillRule::Winding,
            self.transform,
            self.clip.as_ref(),
        );
    }

    pub fn stroke_path(
        &mut self,
        path: &Path,
        color: CssColor,
        width: f64,
        join: LineJoin,
        miter_limit: f64,
    ) {
        let paint = Paint {
            shader: Shader::SolidColor(color.to_skia(self.alpha)),
            blend_mode: self.blend,
            anti_alias: true,
            ..Paint::default()
        };
        let stroke = Stroke {
            width: width.max(0.0) as f32,
            miter_limit: miter_limit as f32,
            line_join: join,
            ..Stroke::default()
        };
        self.pixmap
            .stroke_path(path, &paint, &stroke, self.transform, self.clip.as_ref());
    }

    /// `ctx.clip()`：与已有裁剪求交（遮罩在设备空间）
    pub fn clip_path(&mut self, path: &Path) {
        let Some(mut mask) = Mask::new(self.pixmap.width(), self.pixmap.height()) else {
            return;
        };
        mask.fill_path(path, FillRule::Winding, true, self.transform);
        if let Some(prev) = &self.clip {
            if prev.data().len() == mask.data().len() {
                let mut merged = mask.data().to_vec();
                for (i, v) in merged.iter_mut().enumerate() {
                    *v = ((prev.data()[i] as u32 * *v as u32 + 127) / 255) as u8;
                }
                mask = Mask::from_vec(
                    merged,
                    IntSize::from_wh(self.pixmap.width(), self.pixmap.height()).expect("size"),
                )
                .expect("mask");
            }
        }
        self.clip = Some(mask);
    }

    /// `drawImage(src, sx, sy, sw, sh, dx, dy, dw, dh)`。
    ///
    /// 源矩形取整到像素（V1 的调用点本来就全是整数），缩小超过 0.8 倍时先用
    /// 面积滤波预缩，再走图案采样——等价于浏览器的 `imageSmoothingQuality = 'high'`，
    /// 避免大比例缩小时出现摩尔纹。
    pub fn draw_image(
        &mut self,
        src: &Pixmap,
        src_rect: Option<[f64; 4]>,
        dx: f64,
        dy: f64,
        dw: f64,
        dh: f64,
    ) {
        if !(dw > 0.0 && dh > 0.0) {
            return;
        }
        let [sx, sy, sw, sh] =
            src_rect.unwrap_or([0.0, 0.0, src.width() as f64, src.height() as f64]);
        let mut x0 = sx.round().clamp(0.0, src.width() as f64) as i32;
        let mut y0 = sy.round().clamp(0.0, src.height() as f64) as i32;
        let mut w0 = sw.round().max(1.0) as i32;
        let mut h0 = sh.round().max(1.0) as i32;
        if x0 + w0 > src.width() as i32 {
            w0 = (src.width() as i32 - x0).max(1);
        }
        if y0 + h0 > src.height() as i32 {
            h0 = (src.height() as i32 - y0).max(1);
        }
        if x0 >= src.width() as i32 || y0 >= src.height() as i32 {
            return;
        }
        x0 = x0.max(0);
        y0 = y0.max(0);
        let Some(crop) =
            src.clone_rect(IntRect::from_xywh(x0, y0, w0 as u32, h0 as u32).expect("int rect"))
        else {
            return;
        };

        let k = (dw / w0 as f64).min(dh / h0 as f64) * self.ctm_scale();
        let mut work = crop;
        let (mut wu, mut hu) = (w0 as u32, h0 as u32);
        if k < 0.8 {
            let tw = ((w0 as f64 * k).round().max(1.0)) as u32;
            let th = ((h0 as f64 * k).round().max(1.0)) as u32;
            if tw < wu || th < hu {
                work = resize_premultiplied(&work, tw, th);
                wu = tw;
                hu = th;
            }
        }

        let Some(rect) = Rect::from_xywh(dx as f32, dy as f32, dw as f32, dh as f32) else {
            return;
        };
        let (cx, cy) = self.ctm_scale_xy();
        let scale_x = dw / wu as f64 * cx;
        let scale_y = dh / hu as f64 * cy;
        let quality = if (scale_x - 1.0).abs() < 1e-6
            && (scale_y - 1.0).abs() < 1e-6
            && dx.fract() == 0.0
            && dy.fract() == 0.0
            && self.transform.is_translate()
        {
            FilterQuality::Nearest
        } else if scale_x >= 1.0 && scale_y >= 1.0 {
            FilterQuality::Bicubic
        } else {
            FilterQuality::Bilinear
        };
        let pattern_ts = Transform::from_row(
            scale_x as f32,
            0.0,
            0.0,
            scale_y as f32,
            dx as f32,
            dy as f32,
        );
        let paint = Paint {
            shader: Pattern::new(
                work.as_ref(),
                SpreadMode::Pad,
                quality,
                self.alpha,
                pattern_ts,
            ),
            blend_mode: self.blend,
            anti_alias: false,
            ..Paint::default()
        };
        self.pixmap
            .fill_rect(rect, &paint, self.transform, self.clip.as_ref());
    }

    /// 整图绘制（源矩形 = 整张图）
    pub fn draw_pixmap(&mut self, src: &Pixmap, dx: f64, dy: f64, dw: f64, dh: f64) {
        self.draw_image(src, None, dx, dy, dw, dh);
    }

    /// 画一个带高斯模糊的投影：等价于 `shadowColor/shadowBlur/shadowOffset` 后 `fill()`
    /// 里只画阴影那一部分（形状本身由调用方补画）。
    ///
    /// 按 HTML 规范，`shadowBlur` 对应的高斯标准差是它的一半。阴影是低频信息，
    /// 区域超过 2048px 时先降采样再模糊再放大，视觉等效而内存与耗时可控。
    pub fn fill_shadow(
        &mut self,
        path: &Path,
        color: CssColor,
        shadow_blur: f64,
        offset_x: f64,
        offset_y: f64,
    ) {
        if self.alpha <= 0.0 || color.a <= 0.0 {
            return;
        }
        let sigma = (shadow_blur / 2.0).max(0.0);
        let pad = sigma * 3.0 + 2.0;
        let bounds = path.bounds();
        // 路径在局部空间；把它平移到一张临时画布上再模糊
        let bx = bounds.x() as f64 + offset_x;
        let by = bounds.y() as f64 + offset_y;
        let bw = bounds.width() as f64 + pad * 2.0;
        let bh = bounds.height() as f64 + pad * 2.0;
        if !(bw > 0.0 && bh > 0.0) {
            return;
        }
        const MAX_DIM: f64 = 2048.0;
        let ds = (bw.max(bh) / MAX_DIM).max(1.0);
        let tw = (bw / ds).ceil().max(1.0) as u32;
        let th = (bh / ds).ceil().max(1.0) as u32;
        let mut tmp = Canvas::new(tw, th);
        // 形状在虚拟画布上落在 (pad, pad)，模糊后整张贴回去，形状正好落在 bounds + offset
        tmp.scale(1.0 / ds, 1.0 / ds);
        tmp.translate(pad - bounds.x() as f64, pad - bounds.y() as f64);
        tmp.fill_path(path, CssColor { a: 1.0, ..color });
        let blurred = blur_pixmap(tmp.pixmap(), (sigma / ds) as f32);
        self.save();
        self.alpha *= color.a;
        self.blend = BlendMode::SourceOver;
        self.draw_pixmap(&blurred, bx - pad, by - pad, bw, bh);
        self.restore();
    }
}

/* ------------------------------------------------------------------ 模糊 */

/// 预乘 RGBA 的高斯模糊。σ ≤ 4 走真正的可分离高斯核（投影、细边），
/// 更大时走三遍盒式模糊（背景虚化），两者视觉等价但后者与像素数无关。
pub fn blur_pixmap(src: &Pixmap, sigma: f32) -> Pixmap {
    let (w, h) = (src.width() as usize, src.height() as usize);
    let mut data = src.data().to_vec();
    if sigma <= 0.05 || w == 0 || h == 0 {
        return Pixmap::from_vec(data, IntSize::from_wh(w as u32, h as u32).expect("size"))
            .expect("pixmap");
    }
    if sigma <= 4.0 {
        let radius = (sigma * 3.0).ceil().max(1.0) as usize;
        let mut kernel = vec![0f32; radius * 2 + 1];
        let mut sum = 0f32;
        for (i, k) in kernel.iter_mut().enumerate() {
            let d = i as f32 - radius as f32;
            *k = (-(d * d) / (2.0 * sigma * sigma)).exp();
            sum += *k;
        }
        for k in kernel.iter_mut() {
            *k /= sum;
        }
        let mut tmp = vec![0u8; data.len()];
        convolve_h(&data, &mut tmp, w, h, &kernel);
        convolve_v(&tmp, &mut data, w, h, &kernel);
    } else {
        for radius in boxes_for_gauss(sigma as f64, 3) {
            let mut tmp = vec![0u8; data.len()];
            box_blur_h(&data, &mut tmp, w, h, radius);
            box_blur_v(&tmp, &mut data, w, h, radius);
        }
    }
    Pixmap::from_vec(data, IntSize::from_wh(w as u32, h as u32).expect("size")).expect("pixmap")
}

fn boxes_for_gauss(sigma: f64, n: usize) -> Vec<usize> {
    let w_ideal = (12.0 * sigma * sigma / n as f64 + 1.0).sqrt();
    let mut wl = w_ideal.floor() as usize;
    if wl % 2 == 0 {
        wl = wl.saturating_sub(1);
    }
    let wu = wl + 2;
    let m_ideal = (12.0 * sigma * sigma
        - n as f64 * (wl * wl) as f64
        - 4.0 * n as f64 * wl as f64
        - 3.0 * n as f64)
        / (-4.0 * wl as f64 - 4.0);
    let m = m_ideal.round().max(0.0) as usize;
    (0..n)
        .map(|i| if i < m { wl } else { wu })
        .map(|b| (b.saturating_sub(1)) / 2)
        .collect()
}

fn convolve_h(src: &[u8], dst: &mut [u8], w: usize, h: usize, kernel: &[f32]) {
    let r = kernel.len() / 2;
    for y in 0..h {
        let row = y * w * 4;
        for x in 0..w {
            let mut acc = [0f32; 4];
            for (i, k) in kernel.iter().enumerate() {
                let sx = (x as isize + i as isize - r as isize).clamp(0, w as isize - 1) as usize;
                let p = row + sx * 4;
                for c in 0..4 {
                    acc[c] += src[p + c] as f32 * k;
                }
            }
            let o = row + x * 4;
            for c in 0..4 {
                dst[o + c] = (acc[c] + 0.5).clamp(0.0, 255.0) as u8;
            }
        }
    }
}

fn convolve_v(src: &[u8], dst: &mut [u8], w: usize, h: usize, kernel: &[f32]) {
    let r = kernel.len() / 2;
    for y in 0..h {
        for x in 0..w {
            let mut acc = [0f32; 4];
            for (i, k) in kernel.iter().enumerate() {
                let sy = (y as isize + i as isize - r as isize).clamp(0, h as isize - 1) as usize;
                let p = (sy * w + x) * 4;
                for c in 0..4 {
                    acc[c] += src[p + c] as f32 * k;
                }
            }
            let o = (y * w + x) * 4;
            for c in 0..4 {
                dst[o + c] = (acc[c] + 0.5).clamp(0.0, 255.0) as u8;
            }
        }
    }
}

fn box_blur_h(src: &[u8], dst: &mut [u8], w: usize, h: usize, r: usize) {
    if r == 0 {
        dst.copy_from_slice(src);
        return;
    }
    let inv = 1.0 / (2 * r + 1) as f32;
    for y in 0..h {
        let row = y * w * 4;
        for c in 0..4 {
            let mut acc: u32 = 0;
            for i in -(r as isize)..=(r as isize) {
                let x = i.clamp(0, w as isize - 1) as usize;
                acc += src[row + x * 4 + c] as u32;
            }
            for x in 0..w {
                dst[row + x * 4 + c] = (acc as f32 * inv + 0.5) as u8;
                let out = (x as isize - r as isize).max(0) as usize;
                let inn = (x as isize + r as isize + 1).min(w as isize - 1) as usize;
                acc = acc + src[row + inn * 4 + c] as u32 - src[row + out * 4 + c] as u32;
            }
        }
    }
}

fn box_blur_v(src: &[u8], dst: &mut [u8], w: usize, h: usize, r: usize) {
    if r == 0 {
        dst.copy_from_slice(src);
        return;
    }
    let inv = 1.0 / (2 * r + 1) as f32;
    for x in 0..w {
        for c in 0..4 {
            let mut acc: u32 = 0;
            for i in -(r as isize)..=(r as isize) {
                let y = i.clamp(0, h as isize - 1) as usize;
                acc += src[(y * w + x) * 4 + c] as u32;
            }
            for y in 0..h {
                dst[(y * w + x) * 4 + c] = (acc as f32 * inv + 0.5) as u8;
                let out = (y as isize - r as isize).max(0) as usize;
                let inn = (y as isize + r as isize + 1).min(h as isize - 1) as usize;
                acc = acc + src[(inn * w + x) * 4 + c] as u32 - src[(out * w + x) * 4 + c] as u32;
            }
        }
    }
}

/* ------------------------------------------------------------------ 像素搬运 */

/// 非预乘 RGBA8 → 预乘画布
pub fn pixmap_from_rgba8(w: u32, h: u32, data: &[u8]) -> Option<Pixmap> {
    if data.len() != (w as usize) * (h as usize) * 4 {
        return None;
    }
    let mut out = data.to_vec();
    for px in out.chunks_exact_mut(4) {
        let a = px[3] as u32;
        if a == 255 {
            continue;
        }
        if a == 0 {
            px[0] = 0;
            px[1] = 0;
            px[2] = 0;
            continue;
        }
        px[0] = ((px[0] as u32 * a + 127) / 255) as u8;
        px[1] = ((px[1] as u32 * a + 127) / 255) as u8;
        px[2] = ((px[2] as u32 * a + 127) / 255) as u8;
    }
    Pixmap::from_vec(out, IntSize::from_wh(w, h)?)
}

/// 预乘画布的面积预缩（三角形滤波，缩小时等价于面积平均）
pub(crate) fn resize_premultiplied(src: &Pixmap, w: u32, h: u32) -> Pixmap {
    let Some(buf) = RgbaImage::from_raw(src.width(), src.height(), src.data().to_vec()) else {
        return src.clone();
    };
    let out = image::imageops::resize(&buf, w, h, FilterType::Triangle);
    Pixmap::from_vec(out.into_raw(), IntSize::from_wh(w, h).expect("size")).expect("pixmap")
}

pub fn encode_png(pixmap: &Pixmap) -> Vec<u8> {
    pixmap.encode_png().unwrap_or_default()
}

/// JPEG 导出：画布在 V1 里是 `convertToBlob({type:'image/jpeg', quality})`，
/// 透明像素落成黑底（与浏览器一致）。
pub fn encode_jpeg(pixmap: &Pixmap, quality: u8) -> Vec<u8> {
    let rgba = pixmap.clone().take_demultiplied();
    let w = pixmap.width();
    let h = pixmap.height();
    let mut rgb = Vec::with_capacity((w as usize) * (h as usize) * 3);
    for px in rgba.chunks_exact(4) {
        rgb.extend_from_slice(&px[..3]);
    }
    let mut out = Vec::new();
    let mut enc =
        image::codecs::jpeg::JpegEncoder::new_with_quality(&mut out, quality.clamp(1, 100));
    if enc.encode(&rgb, w, h, ExtendedColorType::Rgb8).is_err() {
        return Vec::new();
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn px(p: &Pixmap, x: u32, y: u32) -> [u8; 4] {
        let i = ((y * p.width() + x) * 4) as usize;
        let d = p.data();
        [d[i], d[i + 1], d[i + 2], d[i + 3]]
    }

    #[test]
    fn parses_hex_and_rgba() {
        assert_eq!(parse_css_color("#fff"), Some(CssColor::WHITE));
        assert_eq!(parse_css_color("#000000"), Some(CssColor::BLACK));
        let c = parse_css_color("rgba(255, 128, 0, 0.5)").unwrap();
        assert_eq!((c.r, c.g, c.b), (255, 128, 0));
        assert!((c.a - 0.5).abs() < 1e-6);
        let c = parse_css_color("#ff000080").unwrap();
        assert_eq!(c.r, 255);
        assert!((c.a - 128.0 / 255.0).abs() < 1e-6);
        assert_eq!(parse_css_color("transparent"), Some(CssColor::TRANSPARENT));
        assert_eq!(parse_css_color("#12345"), None);
    }

    #[test]
    fn fill_rect_and_alpha() {
        let mut c = Canvas::new(4, 4);
        c.fill_rect(0.0, 0.0, 4.0, 4.0, CssColor::WHITE);
        assert_eq!(px(c.pixmap(), 1, 1), [255, 255, 255, 255]);
        c.set_alpha(0.5);
        c.fill_rect(0.0, 0.0, 4.0, 4.0, CssColor::BLACK);
        // 50% 黑叠在白上 → 约 127
        let v = px(c.pixmap(), 1, 1)[0];
        assert!((126..=129).contains(&v), "got {v}");
    }

    #[test]
    fn transform_and_restore() {
        let mut c = Canvas::new(8, 8);
        c.save();
        c.translate(4.0, 4.0);
        c.rotate_deg(90.0);
        c.fill_rect(
            -1.0,
            -1.0,
            2.0,
            2.0,
            CssColor {
                r: 255,
                g: 0,
                b: 0,
                a: 1.0,
            },
        );
        c.restore();
        assert_eq!(px(c.pixmap(), 4, 4), [255, 0, 0, 255]);
        assert_eq!(px(c.pixmap(), 0, 0), [0, 0, 0, 0]);
    }

    #[test]
    fn clip_path_limits_drawing() {
        let mut c = Canvas::new(8, 8);
        let p = round_rect_path(0.0, 0.0, 4.0, 4.0, 0.0).unwrap();
        c.clip_path(&p);
        c.fill_rect(0.0, 0.0, 8.0, 8.0, CssColor::WHITE);
        assert_eq!(px(c.pixmap(), 1, 1)[3], 255);
        assert_eq!(px(c.pixmap(), 6, 6)[3], 0);
    }

    #[test]
    fn draw_image_downscales_without_aliasing() {
        // 2x2 棋盘缩到 1x1 应当是均匀灰，而不是某一角
        let mut src = Canvas::new(2, 2);
        src.fill_rect(0.0, 0.0, 1.0, 1.0, CssColor::WHITE);
        src.fill_rect(1.0, 1.0, 1.0, 1.0, CssColor::WHITE);
        let mut c = Canvas::new(1, 1);
        c.draw_pixmap(src.pixmap(), 0.0, 0.0, 1.0, 1.0);
        let v = px(c.pixmap(), 0, 0)[0];
        assert!((120..=136).contains(&v), "got {v}");
    }

    #[test]
    fn blur_spreads_energy() {
        let mut c = Canvas::new(16, 16);
        c.fill_rect(7.0, 7.0, 2.0, 2.0, CssColor::WHITE);
        let b = blur_pixmap(c.pixmap(), 2.0);
        // 中心仍然最亮，但能量已经扩散到邻近像素
        assert!(px(&b, 7, 7)[3] > 0);
        assert!(px(&b, 4, 7)[3] > 0);
        assert!(px(&b, 0, 0)[3] < px(&b, 4, 7)[3]);
    }

    #[test]
    fn shadow_is_offset_and_soft() {
        let mut c = Canvas::new(32, 32);
        let p = round_rect_path(8.0, 8.0, 8.0, 8.0, 0.0).unwrap();
        c.fill_shadow(&p, CssColor::BLACK, 4.0, 0.0, 4.0);
        // 投影下移 4px：原位置上方只剩模糊尾巴，下方才是阴影主体
        assert!(px(c.pixmap(), 12, 6)[3] < 8);
        assert_eq!(px(c.pixmap(), 12, 2)[3], 0);
        assert!(px(c.pixmap(), 12, 18)[3] > 100);
        // 边缘被模糊过，不是硬边
        assert!(px(c.pixmap(), 12, 11)[3] < px(c.pixmap(), 12, 16)[3]);
    }

    #[test]
    fn png_and_jpeg_roundtrip() {
        let mut c = Canvas::new(8, 8);
        c.fill_rect(
            0.0,
            0.0,
            8.0,
            8.0,
            CssColor {
                r: 10,
                g: 200,
                b: 30,
                a: 1.0,
            },
        );
        let png = encode_png(c.pixmap());
        assert_eq!(&png[..4], &[0x89, b'P', b'N', b'G']);
        let jpg = encode_jpeg(c.pixmap(), 90);
        assert_eq!(&jpg[..2], &[0xff, 0xd8]);
    }
}
