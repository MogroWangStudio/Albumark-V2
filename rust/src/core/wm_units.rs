//! 水印几何数值的单位基准。
//!
//! 水印面板里以 px 呈现的数值（图层偏移、边框宽度、背景照片偏移 / 圆角、
//! 文字大小）都不是「原图固定像素」，而是**长边 1000px 的参考画布上的像素**。
//! 渲染时统一乘以「当前照片长边 ÷ 1000」，所以同一套水印在 1000px 的样张与
//! 6000px 的原图上保持完全相同的视觉比例；数值本身在任何照片上都显示同一个数。
//!
//! 唯一入口：所有换算都走 `wm_unit()`，不要在别处各写一份 `/ 1000`。

pub const WM_REF_LONG: f64 = 1000.0;

/// 设计像素 → 当前坐标系像素的系数（w / h 为水印坐标系里的照片矩形尺寸）
pub fn wm_unit(w: f64, h: f64) -> f64 {
    w.max(h).max(1.0) / WM_REF_LONG
}

/// 当前坐标系像素 → 设计像素（拖动写回、滑杆换算用）
pub fn wm_design_px(px: f64, w: f64, h: f64) -> f64 {
    px / wm_unit(w, h)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unit_scales_with_long_edge() {
        assert_eq!(wm_unit(1000.0, 500.0), 1.0);
        assert_eq!(wm_unit(6000.0, 4000.0), 6.0);
        assert_eq!(wm_unit(400.0, 6000.0), 6.0);
        assert_eq!(wm_unit(0.0, 0.0), 0.001);
    }

    #[test]
    fn design_px_roundtrip() {
        let (w, h) = (6000.0, 4000.0);
        assert_eq!(wm_design_px(60.0 * wm_unit(w, h), w, h), 60.0);
    }
}
