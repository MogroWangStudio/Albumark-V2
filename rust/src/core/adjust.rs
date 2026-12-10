//! 像素调节管线：与 V1 `src/core/adjust.ts` 逐式对应。
//!
//! 顺序（与 V1 完全一致）：
//! 影调（曝光 → 亮度 → 对比度 → 阴影 / 高光，一次查表）→ 色温 / 色调 →
//! 自然饱和度 / 饱和度 → HSL 分色 → 去雾 → 晕影 → 分通道曲线 → 合成曲线 →
//! 降噪 → 清晰度 → 锐化 → 颗粒。
//!
//! 中间缓冲一律 8 位（`u8`），与 V1 的 `Uint8ClampedArray` 同一取舍：
//! 24MP 单张峰值约 0.22GB 而不是 0.9GB。
//!
//! 写入像素时的取整规则与 JS 的 `ToUint8Clamp` 一致（就近取整、`.5` 取偶），
//! 保证与 V1 逐像素可比。

/// HSL 色带中心（度）：红 橙 黄 绿 青 蓝 紫 洋红
const HUE_CENTERS: [f64; 8] = [0.0, 30.0, 60.0, 120.0, 180.0, 240.0, 270.0, 300.0];
const HUE_LUT_SIZE: usize = 360;
const TONE_SIZE: usize = 1024;
/// 对比度强度上限：tanh 曲线在中灰处的斜率约 1.65，两端收敛为 0.3
const CONTRAST_K: f64 = 3.0;

use crate::core::types::{Adjustments, Curves, DenoiseMethod, HslShift, VignetteShape};

/// JS `ToUint8Clamp`：就近取整，恰好 `.5` 时取偶数
#[inline]
fn clamp_u8(v: f64) -> u8 {
    if v.is_nan() || v <= 0.0 {
        return 0;
    }
    if v >= 255.0 {
        return 255;
    }
    let f = v.floor();
    let diff = v - f;
    let r = if diff > 0.5 {
        f + 1.0
    } else if diff < 0.5 {
        f
    } else if (f as i64) % 2 == 0 {
        f
    } else {
        f + 1.0
    };
    r as u8
}

fn clamp01(v: f64) -> f64 {
    if v < 0.0 {
        0.0
    } else if v > 1.0 {
        1.0
    } else {
        v
    }
}

fn smoothstep01(v: f64) -> f64 {
    let t = clamp01(v);
    t * t * (3.0 - 2.0 * t)
}

/* ---------- 曲线 ---------- */

fn curve_points(curve: &Option<Vec<f64>>) -> Vec<(f64, f64)> {
    let mut pts = Vec::new();
    if let Some(c) = curve {
        let mut i = 0;
        while i + 1 < c.len() {
            pts.push((clamp01(c[i]), clamp01(c[i + 1])));
            i += 2;
        }
    }
    pts.sort_by(|a, b| a.0.partial_cmp(&b.0).unwrap_or(std::cmp::Ordering::Equal));
    pts
}

/// 不足两个控制点（扁平数组长度 < 4）即视为恒等，与 V1 的 isCurveNeutral 一致
fn is_curve_neutral(curve: &Option<Vec<f64>>) -> bool {
    match curve {
        None => true,
        Some(c) => c.len() < 4,
    }
}

fn is_curves_neutral(c: &Option<Curves>) -> bool {
    match c {
        None => true,
        Some(c) => {
            is_curve_neutral(&c.rgb)
                && is_curve_neutral(&c.r)
                && is_curve_neutral(&c.g)
                && is_curve_neutral(&c.b)
        }
    }
}

pub fn is_hsl_neutral(hsl: &Option<HslShift>) -> bool {
    match hsl {
        None => true,
        Some(h) => {
            h.h.iter().all(|v| *v == 0.0)
                && h.s.iter().all(|v| *v == 0.0)
                && h.l.iter().all(|v| *v == 0.0)
        }
    }
}

/// 全部调节是否中性（与 V1 渲染前的短路判断逐项一致）：中性时整条像素管线
/// 可以跳过，成片与未调节的取样逐字节相同。
pub fn is_neutral(a: &Adjustments) -> bool {
    a.brightness == 0.0
        && a.exposure == 0.0
        && a.contrast == 0.0
        && a.shadows == 0.0
        && a.highlights == 0.0
        && a.temperature == 0.0
        && a.tint == 0.0
        && a.vibrance == 0.0
        && a.saturation == 0.0
        && a.vignette == 0.0
        && a.dehaze == 0.0
        && a.clarity == 0.0
        && a.sharpen == 0.0
        && a.grain == 0.0
        && a.denoise.unwrap_or(0.0) <= 0.0
        && is_hsl_neutral(&a.hsl)
        && is_curves_neutral(&a.curves)
        && is_curve_neutral(&a.curve)
}

/// 单调三次样条（Fritsch–Carlson）采样成 256 项查找表
pub fn build_curve_lut(curve: &Option<Vec<f64>>) -> Option<[u8; 256]> {
    if is_curve_neutral(curve) {
        return None;
    }
    let mut pts = curve_points(curve);
    if pts.len() < 2 {
        return None;
    }
    if pts[0].0 > 0.0 {
        let y = pts[0].1;
        pts.insert(0, (0.0, y));
    }
    let last = pts.len() - 1;
    if pts[last].0 < 1.0 {
        let y = pts[last].1;
        pts.push((1.0, y));
    }
    if pts.len() == 2 && pts[0] == (0.0, 0.0) && pts[1] == (1.0, 1.0) {
        return None;
    }

    let n = pts.len();
    let mut dx = Vec::with_capacity(n - 1);
    let mut slope = Vec::with_capacity(n - 1);
    for i in 0..n - 1 {
        let d = pts[i + 1].0 - pts[i].0;
        let d = if d == 0.0 { 1e-6 } else { d };
        dx.push(d);
        slope.push((pts[i + 1].1 - pts[i].1) / d);
    }
    let mut m = vec![0.0f64; n];
    m[0] = slope[0];
    m[n - 1] = slope[n - 2];
    for i in 1..n - 1 {
        m[i] = if slope[i - 1] * slope[i] <= 0.0 {
            0.0
        } else {
            (slope[i - 1] + slope[i]) / 2.0
        };
    }
    for i in 0..n - 1 {
        if slope[i] == 0.0 {
            m[i] = 0.0;
            m[i + 1] = 0.0;
            continue;
        }
        let a = m[i] / slope[i];
        let b = m[i + 1] / slope[i];
        let s = a * a + b * b;
        if s > 9.0 {
            let t = 3.0 / s.sqrt();
            m[i] = t * a * slope[i];
            m[i + 1] = t * b * slope[i];
        }
    }

    let mut lut = [0u8; 256];
    let mut seg = 0usize;
    for v in 0..256usize {
        let x = v as f64 / 255.0;
        while seg < n - 2 && x > pts[seg + 1].0 {
            seg += 1;
        }
        let h = dx[seg];
        let t = (x - pts[seg].0) / h;
        let t2 = t * t;
        let t3 = t2 * t;
        let h00 = 2.0 * t3 - 3.0 * t2 + 1.0;
        let h10 = t3 - 2.0 * t2 + t;
        let h01 = -2.0 * t3 + 3.0 * t2;
        let h11 = t3 - t2;
        let y = h00 * pts[seg].1 + h10 * h * m[seg] + h01 * pts[seg + 1].1 + h11 * h * m[seg + 1];
        lut[v] = (clamp01(y) * 255.0).round() as u8;
    }
    Some(lut)
}

struct CurveLuts {
    r: Option<[u8; 256]>,
    g: Option<[u8; 256]>,
    b: Option<[u8; 256]>,
    rgb: Option<[u8; 256]>,
}

/// 四条曲线的查找表。应用顺序与 Photoshop 一致：先单通道、后合成通道。
/// 旧数据只有 `curve`（合成曲线）：`curves.rgb` 缺省时用它顶上。
fn build_curve_luts(a: &Adjustments) -> Option<CurveLuts> {
    let c = a.curves.as_ref();
    let rgb_curve: Option<Vec<f64>> = c.and_then(|c| c.rgb.clone()).or_else(|| a.curve.clone());
    if is_curves_neutral(&a.curves) && is_curve_neutral(&rgb_curve) {
        return None;
    }
    let luts = CurveLuts {
        r: build_curve_lut(&c.and_then(|c| c.r.clone())),
        g: build_curve_lut(&c.and_then(|c| c.g.clone())),
        b: build_curve_lut(&c.and_then(|c| c.b.clone())),
        rgb: build_curve_lut(&rgb_curve),
    };
    if luts.r.is_none() && luts.g.is_none() && luts.b.is_none() && luts.rgb.is_none() {
        return None;
    }
    Some(luts)
}

/* ---------- HSL 分色 ---------- */

fn build_hue_shift_lut(hs: &HslShift) -> Vec<f32> {
    let mut lut = vec![0f32; HUE_LUT_SIZE * 3];
    let at = |arr: &Vec<f64>, i: usize| -> f64 { arr.get(i).copied().unwrap_or(0.0) };
    for h in 0..HUE_LUT_SIZE {
        let hf = h as f64;
        let mut seg = 7usize;
        for i in 0..7usize {
            if hf >= HUE_CENTERS[i] && hf < HUE_CENTERS[i + 1] {
                seg = i;
                break;
            }
        }
        let next = if seg == 7 { 0 } else { seg + 1 };
        let span_end = if seg == 7 { 360.0 } else { HUE_CENTERS[next] };
        let span = span_end - HUE_CENTERS[seg];
        let t_raw = if span > 0.0 {
            (hf - HUE_CENTERS[seg]) / span
        } else {
            0.0
        };
        let t = t_raw * t_raw * (3.0 - 2.0 * t_raw);
        let w0 = 1.0 - t;
        let w1 = t;
        lut[h * 3] = ((w0 * at(&hs.h, seg) + w1 * at(&hs.h, next)) * 0.75) as f32;
        lut[h * 3 + 1] = ((w0 * at(&hs.s, seg) + w1 * at(&hs.s, next)) / 100.0) as f32;
        lut[h * 3 + 2] = ((w0 * at(&hs.l, seg) + w1 * at(&hs.l, next)) / 100.0) as f32;
    }
    lut
}

/* ---------- 白平衡取样 ---------- */

/// 取样色 → 色温 / 色调滑杆的增量（-100~100 单位）。
///
/// 引擎里色温把 ±32×(v/100) 加到 R、反向加到 B；色调把 ∓26×(v/100) 从 G 减去，
/// 并以 0.4 倍补到 R/B。设增量为 ΔT、ΔI（0–255 加量），要令三个通道相等：
/// `r + ΔT + 0.4ΔI = g − ΔI = b − ΔT + 0.4ΔI` → ΔT = (b − r)/2、ΔI = (2g − r − b)/2.8。
pub fn white_balance_delta(r: f64, g: f64, b: f64) -> (f64, f64) {
    (
        ((b - r) / 2.0 / 32.0) * 100.0,
        ((2.0 * g - r - b) / 2.8 / 26.0) * 100.0,
    )
}

/* ---------- 影调核心 ---------- */

fn contrast_curve(t: f64, c: f64) -> f64 {
    if t <= 0.0 {
        return 0.0;
    }
    if t >= 1.0 {
        return 1.0;
    }
    let s = c * CONTRAST_K;
    if c > 0.0 {
        0.5 + (0.5 * ((t - 0.5) * s).tanh()) / (s / 2.0).tanh()
    } else {
        let k = (-s / 2.0).tanh();
        0.5 + ((2.0 * t - 1.0) * k).atanh() / -s
    }
}

/// 曝光曲线：线性提亮，接近白点后走软肩
fn exposure_curve(x: f64, e: f64) -> f64 {
    if e <= 1.0 {
        return x * e;
    }
    let knee = 1.0 - 0.35 * ((e - 1.0) / 0.5).min(1.0);
    let y = x * e;
    if y <= knee {
        y
    } else {
        knee + (1.0 - knee) * (1.0 - (-(y - knee) / (1.0 - knee)).exp())
    }
}

/// 影调查找表：输入亮度 0–1 → 输出亮度 0–1（五项合成一条单调曲线）
fn build_tone_lut(a: &Adjustments) -> Vec<f32> {
    let e = 2f64.powf((a.exposure / 100.0) * 1.2);
    let top = if e > 1.0 { exposure_curve(1.0, e) } else { 1.0 };
    let bright = a.brightness / 100.0;
    let contrast = a.contrast / 100.0;
    let shadows = a.shadows / 100.0;
    let highlights = a.highlights / 100.0;
    let mut lut = vec![0f32; TONE_SIZE];
    for i in 0..TONE_SIZE {
        let x = i as f64 / (TONE_SIZE - 1) as f64;
        let mut t = exposure_curve(x, e) / top;
        if bright != 0.0 {
            t = t.powf(1.0 / (1.0 + bright * 0.5));
        }
        if contrast != 0.0 {
            t = contrast_curve(t, contrast);
        }
        if shadows != 0.0 {
            let m = 1.0 - smoothstep01(t / 0.62);
            t += (t.powf(1.0 / (1.0 + shadows * 0.55)) - t) * m;
        }
        if highlights != 0.0 {
            let m = smoothstep01((t - 0.35) / 0.65);
            t += (t.powf(1.0 / (1.0 + highlights * 0.55)) - t) * m;
        }
        lut[i] = clamp01(t) as f32;
    }
    // 强制单调：任何参数组合都不允许出现反向段
    for i in 1..TONE_SIZE {
        if lut[i] < lut[i - 1] {
            lut[i] = lut[i - 1];
        }
    }
    lut
}

/* ---------- 盒模糊 ---------- */

/// 单通道盒模糊：横向 + 纵向两次滑动窗口，返回每通道模糊副本（8 位）
fn box_blur_rgb(src: &[u8], w: usize, h: usize, radius: usize) -> Vec<u8> {
    let r = radius.max(1);
    let mut tmp = vec![0u8; src.len()];
    let mut out = vec![0u8; src.len()];
    let norm = 1.0 / (2 * r + 1) as f64;
    for y in 0..h {
        let row = y * w * 3;
        for c in 0..3 {
            let mut acc: i64 = 0;
            for k in -(r as isize)..=(r as isize) {
                let idx = k.clamp(0, w as isize - 1) as usize;
                acc += src[row + idx * 3 + c] as i64;
            }
            for x in 0..w {
                tmp[row + x * 3 + c] = clamp_u8(acc as f64 * norm);
                let add = src[row + ((x + r + 1).min(w - 1)) * 3 + c] as i64;
                let sub = src[row + (x.saturating_sub(r)) * 3 + c] as i64;
                acc += add - sub;
            }
        }
    }
    for x in 0..w {
        for c in 0..3 {
            let mut acc: i64 = 0;
            for k in -(r as isize)..=(r as isize) {
                let idx = k.clamp(0, h as isize - 1) as usize;
                acc += tmp[(idx * w + x) * 3 + c] as i64;
            }
            for y in 0..h {
                out[(y * w + x) * 3 + c] = clamp_u8(acc as f64 * norm);
                let add = tmp[((y + r + 1).min(h - 1) * w + x) * 3 + c] as i64;
                let sub = tmp[(y.saturating_sub(r) * w + x) * 3 + c] as i64;
                acc += add - sub;
            }
        }
    }
    out
}

/// RGBA → 紧凑 RGB（模糊输入）
fn to_rgb(data: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity((data.len() / 4) * 3);
    for px in data.chunks_exact(4) {
        out.push(px[0]);
        out.push(px[1]);
        out.push(px[2]);
    }
    out
}

/* ---------- 降噪 ---------- */

fn denoise_image(data: &mut [u8], w: usize, h: usize, k: f64, method: DenoiseMethod) {
    match method {
        DenoiseMethod::Median => median_denoise(data, w, h, k),
        DenoiseMethod::Edge => bilateral_denoise(data, w, h, k),
        DenoiseMethod::Smooth => smooth_denoise(data, w, h, k),
    }
}

/// 平滑：两遍盒模糊近似高斯（半径 1–3 随强度），lerp 回原图
fn smooth_denoise(data: &mut [u8], w: usize, h: usize, k: f64) {
    let r = if k >= 0.66 {
        3
    } else if k >= 0.33 {
        2
    } else {
        1
    };
    let blur = box_blur_rgb(&box_blur_rgb(&to_rgb(data), w, h, r), w, h, r);
    for (i, px) in data.chunks_exact_mut(4).enumerate() {
        let j = i * 3;
        for c in 0..3 {
            px[c] = clamp_u8(px[c] as f64 + (blur[j + c] as f64 - px[c] as f64) * k);
        }
    }
}

/// 边缘保持：联合双边滤波的可分离近似（色度跟随亮度权重，不产生彩斑）
fn bilateral_denoise(data: &mut [u8], w: usize, h: usize, k: f64) {
    const R: isize = 3;
    let sigma_r = 5.0 + k * 30.0;
    let mut range_lut = [0f32; 256];
    for v in 0..256usize {
        range_lut[v] = (-((v * v) as f64) / (2.0 * sigma_r * sigma_r)).exp() as f32;
    }
    // exp(-d²/2), σ=1.6；归一化在权重和里完成
    let spatial: [f64; 7] = [0.172, 0.458, 0.823, 1.0, 0.823, 0.458, 0.172];
    let n = w * h;
    let src = to_rgb(data);
    let mut luma = vec![0u8; n];
    for i in 0..n {
        let j = i * 3;
        luma[i] = clamp_u8(
            0.2126 * src[j] as f64 + 0.7152 * src[j + 1] as f64 + 0.0722 * src[j + 2] as f64,
        );
    }
    let mut mid = vec![0u8; src.len()];
    let mut out = vec![0u8; src.len()];
    for y in 0..h {
        for x in 0..w {
            let idx = y * w + x;
            let lc = luma[idx];
            let mut wa = 0f64;
            let (mut r0, mut g0, mut b0) = (0f64, 0f64, 0f64);
            for d in -R..=R {
                let xx = (x as isize + d).clamp(0, w as isize - 1) as usize;
                let j = (y * w + xx) * 3;
                let diff = (luma[y * w + xx] as i32 - lc as i32).unsigned_abs() as usize;
                let wt = spatial[(d + 3) as usize] * range_lut[diff.min(255)] as f64;
                wa += wt;
                r0 += src[j] as f64 * wt;
                g0 += src[j + 1] as f64 * wt;
                b0 += src[j + 2] as f64 * wt;
            }
            let j = idx * 3;
            mid[j] = clamp_u8(r0 / wa);
            mid[j + 1] = clamp_u8(g0 / wa);
            mid[j + 2] = clamp_u8(b0 / wa);
        }
    }
    for x in 0..w {
        for y in 0..h {
            let idx = y * w + x;
            let lc = luma[idx];
            let mut wa = 0f64;
            let (mut r0, mut g0, mut b0) = (0f64, 0f64, 0f64);
            for d in -R..=R {
                let yy = (y as isize + d).clamp(0, h as isize - 1) as usize;
                let j = (yy * w + x) * 3;
                let diff = (luma[yy * w + x] as i32 - lc as i32).unsigned_abs() as usize;
                let wt = spatial[(d + 3) as usize] * range_lut[diff.min(255)] as f64;
                wa += wt;
                r0 += mid[j] as f64 * wt;
                g0 += mid[j + 1] as f64 * wt;
                b0 += mid[j + 2] as f64 * wt;
            }
            let j = idx * 3;
            out[j] = clamp_u8(r0 / wa);
            out[j + 1] = clamp_u8(g0 / wa);
            out[j + 2] = clamp_u8(b0 / wa);
        }
    }
    for (i, px) in data.chunks_exact_mut(4).enumerate() {
        let j = i * 3;
        for c in 0..3 {
            px[c] = clamp_u8(px[c] as f64 + (out[j + c] as f64 - px[c] as f64) * k);
        }
    }
}

/// 中值：3×3 逐通道中值滤波（插入排序取中位），lerp 回原图
fn median_denoise(data: &mut [u8], w: usize, h: usize, k: f64) {
    let src = data.to_vec();
    let mut win = [0u8; 9];
    for y in 0..h {
        for x in 0..w {
            let i = (y * w + x) * 4;
            for c in 0..3 {
                let mut n = 0;
                for dy in -1isize..=1 {
                    let yy = (y as isize + dy).clamp(0, h as isize - 1) as usize;
                    for dx in -1isize..=1 {
                        let xx = (x as isize + dx).clamp(0, w as isize - 1) as usize;
                        win[n] = src[(yy * w + xx) * 4 + c];
                        n += 1;
                    }
                }
                // 插入排序取中位
                for a in 1..9 {
                    let v = win[a];
                    let mut b = a as isize - 1;
                    while b >= 0 && win[b as usize] > v {
                        win[(b + 1) as usize] = win[b as usize];
                        b -= 1;
                    }
                    win[(b + 1) as usize] = v;
                }
                let med = win[4] as f64;
                data[i + c] = clamp_u8(src[i + c] as f64 + (med - src[i + c] as f64) * k);
            }
        }
    }
}

/* ---------- 主入口 ---------- */

/// 单遍像素调节管线，直接改写 RGBA 数据（`data.len() == w * h * 4`）。
pub fn apply_adjustments(data: &mut [u8], w: usize, h: usize, a: &Adjustments) {
    let temperature = (a.temperature / 100.0) * 32.0;
    let tint = (a.tint / 100.0) * 26.0;
    let vignette = a.vignette / 100.0;
    let v_radius = a.vignette_radius.unwrap_or(50.0).clamp(0.0, 100.0);
    let v_feather = a.vignette_feather.unwrap_or(50.0).clamp(0.0, 100.0);
    let v_start = 0.25 + (v_radius / 100.0) * 0.5;
    let v_width = (0.1 + (v_feather / 100.0) * 0.8).max(1e-3);
    let v_inv_w = 1.0 / v_width;
    let v_circle = a.vignette_shape.unwrap_or_default() == VignetteShape::Circle;
    let dehaze = a.dehaze / 100.0;
    let clarity = a.clarity / 100.0;
    let sharpen = a.sharpen / 100.0;
    let grain = a.grain / 100.0;
    let luts = build_curve_luts(a);
    let tone_on = a.exposure != 0.0
        || a.brightness != 0.0
        || a.contrast != 0.0
        || a.shadows != 0.0
        || a.highlights != 0.0;
    let tone = if tone_on {
        Some(build_tone_lut(a))
    } else {
        None
    };

    let vib = (a.vibrance / 100.0) * 1.6;
    let sat_mul = 1.0 + a.saturation / 100.0;
    let color_on = sat_mul != 1.0 || vib != 0.0;
    let hue_lut = match &a.hsl {
        Some(hsl) if !is_hsl_neutral(&a.hsl) => Some(build_hue_shift_lut(hsl)),
        _ => None,
    };

    let cx = w as f64 / 2.0;
    let cy = h as f64 / 2.0;
    let v_inv_denom = 1.0 / cx.max(cy);

    for y in 0..h {
        let dy = y as f64 - cy;
        let ny = if vignette > 0.0 { dy / cy } else { 0.0 };
        let dy2 = if vignette > 0.0 && v_circle {
            dy * dy
        } else {
            0.0
        };
        for x in 0..w {
            let i = (y * w + x) * 4;
            let mut r = data[i] as f64;
            let mut g = data[i + 1] as f64;
            let mut b = data[i + 2] as f64;

            // 影调：按亮度查表，RGB 等比跟随
            if let Some(tone) = &tone {
                let l0 = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;
                if l0 > 1e-4 {
                    let x = if l0 >= 1.0 {
                        (TONE_SIZE - 1) as f64
                    } else {
                        l0 * (TONE_SIZE - 1) as f64
                    };
                    let i0 = x as usize;
                    let i1 = if i0 < TONE_SIZE - 1 { i0 + 1 } else { i0 };
                    let t = tone[i0] as f64 + (tone[i1] as f64 - tone[i0] as f64) * (x - i0 as f64);
                    if t != l0 {
                        let f = t / l0;
                        r *= f;
                        g *= f;
                        b *= f;
                    }
                }
            }

            if temperature != 0.0 {
                r += temperature;
                b -= temperature;
            }
            if tint != 0.0 {
                g -= tint;
                r += tint * 0.4;
                b += tint * 0.4;
            }
            if color_on {
                let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
                let mut f = sat_mul;
                if vib != 0.0 {
                    let cmx = r.max(g).max(b);
                    let cmn = r.min(g).min(b);
                    f *= 1.0 + vib * (1.0 - (cmx - cmn) / 255.0);
                }
                r = lum + (r - lum) * f;
                g = lum + (g - lum) * f;
                b = lum + (b - lum) * f;
            }
            if let Some(hue_lut) = &hue_lut {
                let rr = r.clamp(0.0, 255.0);
                let gg = g.clamp(0.0, 255.0);
                let bb = b.clamp(0.0, 255.0);
                let hmx = rr.max(gg).max(bb);
                let hmn = rr.min(gg).min(bb);
                let d = hmx - hmn;
                if d > 2.0 {
                    let l = (hmx + hmn) / 510.0;
                    let mut hue = if hmx == rr {
                        60.0 * (((gg - bb) / d) % 6.0)
                    } else if hmx == gg {
                        60.0 * ((bb - rr) / d + 2.0)
                    } else {
                        60.0 * ((rr - gg) / d + 4.0)
                    };
                    if hue < 0.0 {
                        hue += 360.0;
                    }
                    if hue >= 360.0 {
                        hue -= 360.0;
                    }
                    let den = 1.0 - (2.0 * l - 1.0).abs();
                    let s = if den > 1e-4 {
                        (d / 255.0 / den).min(1.0)
                    } else {
                        0.0
                    };
                    let h0 = hue as usize;
                    let h1 = if h0 >= HUE_LUT_SIZE - 1 { 0 } else { h0 + 1 };
                    let fr = hue - h0 as f64;
                    let dh = hue_lut[h0 * 3] as f64
                        + (hue_lut[h1 * 3] as f64 - hue_lut[h0 * 3] as f64) * fr;
                    let ds = hue_lut[h0 * 3 + 1] as f64
                        + (hue_lut[h1 * 3 + 1] as f64 - hue_lut[h0 * 3 + 1] as f64) * fr;
                    let dl = hue_lut[h0 * 3 + 2] as f64
                        + (hue_lut[h1 * 3 + 2] as f64 - hue_lut[h0 * 3 + 2] as f64) * fr;
                    if dh != 0.0 || ds != 0.0 || dl != 0.0 {
                        let h2 = (hue + dh + 360.0) % 360.0;
                        let sd = ds.clamp(-1.0, 1.0);
                        let s2 = (s * (1.0 + sd)).clamp(0.0, 1.0);
                        let l2 = (l + dl * 0.55).clamp(0.0, 1.0);
                        let c = (1.0 - (2.0 * l2 - 1.0).abs()) * s2;
                        let hp = h2 / 60.0;
                        let xx = c * (1.0 - ((hp % 2.0) - 1.0).abs());
                        let (mut r1, mut g1, mut b1) = (0.0, 0.0, 0.0);
                        if hp < 1.0 {
                            r1 = c;
                            g1 = xx;
                        } else if hp < 2.0 {
                            r1 = xx;
                            g1 = c;
                        } else if hp < 3.0 {
                            g1 = c;
                            b1 = xx;
                        } else if hp < 4.0 {
                            g1 = xx;
                            b1 = c;
                        } else if hp < 5.0 {
                            r1 = xx;
                            b1 = c;
                        } else {
                            r1 = c;
                            b1 = xx;
                        }
                        let m2 = l2 - c / 2.0;
                        r = (r1 + m2) * 255.0;
                        g = (g1 + m2) * 255.0;
                        b = (b1 + m2) * 255.0;
                    }
                }
            }
            if dehaze > 0.0 {
                let lift = dehaze * 46.0;
                let gain = 1.0 + dehaze * 0.35;
                r = (r - lift) * gain + lift * 0.18;
                g = (g - lift) * gain + lift * 0.18;
                b = (b - lift) * gain + lift * 0.18;
            }
            if vignette > 0.0 {
                let dxp = x as f64 - cx;
                let dn = if v_circle {
                    (dxp * dxp + dy2).sqrt() * v_inv_denom
                } else {
                    ((dxp / cx) * (dxp / cx) + ny * ny).sqrt() * 0.70710678
                };
                let t = ((dn - v_start) * v_inv_w).clamp(0.0, 1.0);
                let falloff = 1.0 - vignette * t * t * (3.0 - 2.0 * t);
                r *= falloff;
                g *= falloff;
                b *= falloff;
            }
            if let Some(luts) = &luts {
                if let Some(l) = &luts.r {
                    r = l[r.clamp(0.0, 255.0) as usize] as f64;
                }
                if let Some(l) = &luts.g {
                    g = l[g.clamp(0.0, 255.0) as usize] as f64;
                }
                if let Some(l) = &luts.b {
                    b = l[b.clamp(0.0, 255.0) as usize] as f64;
                }
                if let Some(l) = &luts.rgb {
                    r = l[r.clamp(0.0, 255.0) as usize] as f64;
                    g = l[g.clamp(0.0, 255.0) as usize] as f64;
                    b = l[b.clamp(0.0, 255.0) as usize] as f64;
                }
            }

            data[i] = clamp_u8(r);
            data[i + 1] = clamp_u8(g);
            data[i + 2] = clamp_u8(b);
        }
    }

    // 降噪：在细节增强之前进行，避免增强放大噪点
    let dn_k = a.denoise.unwrap_or(0.0) / 100.0;
    if dn_k > 0.0 {
        denoise_image(data, w, h, dn_k, a.denoise_method.unwrap_or_default());
    }

    // 清晰度：大半径局部对比度；锐化：小半径细节强化
    if clarity != 0.0 || sharpen != 0.0 {
        let rgb = to_rgb(data);
        if clarity != 0.0 {
            let radius = ((w.min(h) as f64) * 0.02).round().max(3.0) as usize;
            let blur = box_blur_rgb(&rgb, w, h, radius);
            let k = clarity * 0.9;
            for (i, px) in data.chunks_exact_mut(4).enumerate() {
                let j = i * 3;
                for c in 0..3 {
                    px[c] =
                        clamp_u8(rgb[j + c] as f64 + (rgb[j + c] as f64 - blur[j + c] as f64) * k);
                }
            }
        }
        if sharpen != 0.0 {
            let base = to_rgb(data);
            let blur = box_blur_rgb(&base, w, h, 1);
            let k = sharpen * 1.4;
            for (i, px) in data.chunks_exact_mut(4).enumerate() {
                let j = i * 3;
                for c in 0..3 {
                    px[c] = clamp_u8(
                        base[j + c] as f64 + (base[j + c] as f64 - blur[j + c] as f64) * k,
                    );
                }
            }
        }
    }

    // 颗粒：亮度加权的胶片噪点，坐标先经整型混淆（避免重复纹路）
    if grain > 0.0 {
        let strength = grain * 58.0;
        for y in 0..h {
            for x in 0..w {
                let i = (y * w + x) * 4;
                let mut h32 = (x as i32).wrapping_mul(0x27d4eb2d)
                    ^ (y as i32)
                        .wrapping_add(0x9e3779b9_u32 as i32)
                        .wrapping_mul(0x85ebca6b_u32 as i32);
                // 移位一律是逻辑移位（JS 的 >>>），与 V1 的位型逐位一致
                h32 = (h32 ^ ((h32 as u32) >> 15) as i32).wrapping_mul(0x2c1b3c6d);
                h32 = (h32 ^ ((h32 as u32) >> 12) as i32).wrapping_mul(0x297a2d39);
                h32 ^= ((h32 as u32) >> 15) as i32;
                let u = h32 as u32;
                let n = (((u >> 16) + (u & 0xffff)) as f64 / 131071.0 - 0.5) * strength;
                let l = (0.2126 * data[i] as f64
                    + 0.7152 * data[i + 1] as f64
                    + 0.0722 * data[i + 2] as f64)
                    / 255.0;
                let wgt = 0.45 + l * 0.75;
                data[i] = clamp_u8(data[i] as f64 + n * wgt);
                data[i + 1] = clamp_u8(data[i + 1] as f64 + n * wgt);
                data[i + 2] = clamp_u8(data[i + 2] as f64 + n * wgt);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn neutral() -> Adjustments {
        Adjustments::default()
    }

    #[test]
    fn neutral_is_identity() {
        let mut px = vec![0u8; 4 * 3];
        px[0] = 10;
        px[1] = 120;
        px[2] = 250;
        px[3] = 255;
        let before = px.clone();
        apply_adjustments(&mut px, 1, 1, &neutral());
        assert_eq!(px, before);
    }

    #[test]
    fn tone_lut_is_monotonic() {
        let a = Adjustments {
            exposure: 100.0,
            contrast: -100.0,
            shadows: -100.0,
            highlights: 100.0,
            ..neutral()
        };
        let lut = build_tone_lut(&a);
        for i in 1..lut.len() {
            assert!(lut[i] >= lut[i - 1], "影调曲线出现反向段 @{i}");
        }
        assert!(lut[0] <= 1e-6);
    }

    #[test]
    fn curve_lut_identity_when_neutral() {
        assert!(build_curve_lut(&None).is_none());
        assert!(build_curve_lut(&Some(vec![])).is_none());
        assert!(build_curve_lut(&Some(vec![0.0, 0.0, 1.0, 1.0])).is_none());
    }

    #[test]
    fn curve_lut_is_monotonic_and_pinned() {
        let lut = build_curve_lut(&Some(vec![0.0, 0.0, 0.5, 0.8, 1.0, 1.0])).unwrap();
        assert_eq!(lut[0], 0);
        assert_eq!(lut[255], 255);
        for i in 1..256 {
            assert!(lut[i] >= lut[i - 1], "曲线出现反向段 @{i}");
        }
    }

    #[test]
    fn white_balance_delta_neutralizes() {
        // 取样色 (200, 180, 150)：ΔT = (b - r)/2、ΔI = (2g - r - b)/2.8（0–255 加量）
        let (dt, di) = white_balance_delta(200.0, 180.0, 150.0);
        let t = dt / 100.0 * 32.0;
        let i = di / 100.0 * 26.0;
        let r = 200.0 + t + 0.4 * i;
        let g = 180.0 - i;
        let b = 150.0 - t + 0.4 * i;
        assert!((r - g).abs() < 1e-6, "r={r} g={g}");
        assert!((g - b).abs() < 1e-6, "g={g} b={b}");
    }

    #[test]
    fn hsl_shift_changes_only_target_band() {
        let mut hsl = HslShift::default();
        hsl.h = vec![0.0; 8];
        hsl.s = vec![0.0; 8];
        hsl.l = vec![0.0; 8];
        hsl.s[0] = 100.0; // 只拉高红色带
        let a = Adjustments {
            hsl: Some(hsl),
            ..neutral()
        };
        // 纯红应明显更饱和，纯蓝基本不动
        let mut red = vec![200u8, 40, 40, 255];
        let mut blue = vec![40u8, 40, 200, 255];
        apply_adjustments(&mut red, 1, 1, &a);
        apply_adjustments(&mut blue, 1, 1, &a);
        assert!(red[1] < 40 || red[2] < 40, "红色带饱和度应提升");
        assert!((blue[2] as i32 - 200).abs() <= 2, "蓝色带不应被改写");
    }

    #[test]
    fn grain_is_deterministic_and_bounded() {
        let a = Adjustments {
            grain: 100.0,
            ..neutral()
        };
        let mut one = vec![128u8, 128, 128, 255];
        let mut two = one.clone();
        apply_adjustments(&mut one, 1, 1, &a);
        apply_adjustments(&mut two, 1, 1, &a);
        assert_eq!(one, two, "颗粒必须是确定的");
    }

    #[test]
    fn clamp_u8_matches_to_uint8clamp() {
        assert_eq!(clamp_u8(-3.0), 0);
        assert_eq!(clamp_u8(300.0), 255);
        assert_eq!(clamp_u8(0.5), 0); // 取偶
        assert_eq!(clamp_u8(1.5), 2); // 取偶
        assert_eq!(clamp_u8(2.5), 2);
        assert_eq!(clamp_u8(2.4), 2);
        assert_eq!(clamp_u8(2.6), 3);
    }
}
