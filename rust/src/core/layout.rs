//! 水印几何的唯一入口（对应 V1 的 `core/layout.ts`）。
//!
//! 偏移等以 px 呈现的数值是「长边 1000px 的参考画布像素」（见
//! [`crate::core::wm_units`]），这里按传入坐标系的画布长边统一折算——与字号
//! （scale = 长边百分比）同一个基准，所以同一套水印在预览、工作室、缩略图与
//! 任意分辨率的原图上比例一致。
//!
//! 包围盒与实际绘制共用同一份度量（[`text_metrics_of`]），碰撞箱与文字本身
//! 贴合；预览叠加层与导出走的是同一个函数，所见即所得由这里保证。

use crate::core::fonts::{self, FontSpec, TextMetrics};
use crate::core::types::{AnchorMode, AnchorPreset, BaseLayer, TextLayer, WatermarkLayer};
use crate::core::wm_units::wm_unit;
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;

/// 图层在图片坐标系中的包围盒（宽高为旋转前的值）
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LayerBox {
    pub cx: f64,
    pub cy: f64,
    pub w: f64,
    pub h: f64,
    pub rotation: f64,
}

fn base_of(layer: &WatermarkLayer) -> Option<&BaseLayer> {
    match layer {
        WatermarkLayer::Text(l) => Some(&l.base),
        WatermarkLayer::Image(l) => Some(&l.base),
        _ => None,
    }
}

/// 文字图层的字体规格（族名列表 + 字重 + 斜体）
pub fn font_spec(l: &TextLayer) -> FontSpec {
    FontSpec::new(&l.font_family, l.font_weight, l.italic)
}

/// 文字图层的字号：占画布长边的百分比
pub fn font_size_of(l: &TextLayer, long: f64) -> f64 {
    (l.base.scale / 100.0) * long
}

/// 九宫格锚点在图片中的坐标（0 / 0.5 / 1 比例 → 像素）
pub fn anchor_point(anchor: AnchorPreset, img_w: f64, img_h: f64) -> (f64, f64) {
    (
        (anchor.col() as f64 / 2.0) * img_w,
        (anchor.row() as f64 / 2.0) * img_h,
    )
}

/// 九宫格点在包围盒上的坐标（含旋转）：父图层旋转时子图层跟着转
fn anchor_on_box(b: &LayerBox, preset: AnchorPreset) -> (f64, f64) {
    let lx = (preset.col() as f64 / 2.0 - 0.5) * b.w;
    let ly = (preset.row() as f64 / 2.0 - 0.5) * b.h;
    let rad = b.rotation.to_radians();
    (
        b.cx + lx * rad.cos() - ly * rad.sin(),
        b.cy + lx * rad.sin() + ly * rad.cos(),
    )
}

/// 图层定位点（不含 offset）：自定义锚点解析的唯一入口。
///
/// - image：图片九宫格；
/// - custom：图片内百分比坐标；
/// - layer：父图层包围盒上的九宫格点（父级旋转后仍贴合）。
///
/// 父图层缺失 / 链接成环时退回自身九宫格，保证渲染永不中断。
pub fn layer_anchor(
    l: &WatermarkLayer,
    img_w: f64,
    img_h: f64,
    layers: &[WatermarkLayer],
) -> (f64, f64) {
    layer_anchor_inner(l, img_w, img_h, layers, &BTreeSet::new())
}

fn layer_anchor_inner(
    l: &WatermarkLayer,
    img_w: f64,
    img_h: f64,
    layers: &[WatermarkLayer],
    seen: &BTreeSet<String>,
) -> (f64, f64) {
    let Some(base) = base_of(l) else {
        return (img_w / 2.0, img_h / 2.0);
    };
    match base.anchor_mode.unwrap_or_default() {
        AnchorMode::Custom => {
            let ax = base.anchor_x.filter(|v| v.is_finite()).unwrap_or(50.0);
            let ay = base.anchor_y.filter(|v| v.is_finite()).unwrap_or(50.0);
            (ax / 100.0 * img_w, ay / 100.0 * img_h)
        }
        AnchorMode::Layer => {
            let Some(parent_id) = base
                .anchor_parent_id
                .as_deref()
                .filter(|id| !id.is_empty() && !seen.contains(*id))
            else {
                return anchor_point(base.anchor, img_w, img_h);
            };
            let Some(parent) = layers
                .iter()
                .find(|p| p.id() == parent_id && p.is_positional())
            else {
                return anchor_point(base.anchor, img_w, img_h);
            };
            // 兄弟图层互不可见：每条链各带一份已访问集合
            let mut next = seen.clone();
            next.insert(base.id.clone());
            let b = measure_layer_inner(parent, img_w, img_h, layers, &next);
            anchor_on_box(&b, base.anchor_parent.unwrap_or(base.anchor))
        }
        AnchorMode::Image => anchor_point(base.anchor, img_w, img_h),
    }
}

/// 图层定位点：锚点 + 偏移（设计像素按画布长边折算）
pub fn layer_pivot(
    l: &WatermarkLayer,
    img_w: f64,
    img_h: f64,
    layers: &[WatermarkLayer],
) -> (f64, f64) {
    let a = layer_anchor(l, img_w, img_h, layers);
    let unit = wm_unit(img_w, img_h);
    let Some(base) = base_of(l) else {
        return a;
    };
    (a.0 + base.offset_x * unit, a.1 + base.offset_y * unit)
}

/// 文字框锚点在框内的位置（top-left = 左上角原点）。缺省按「居中」处理
fn box_anchor_point(l: &TextLayer, w: f64, h: f64) -> (f64, f64) {
    let ba = l.box_anchor.unwrap_or_default();
    (
        (ba.col() as f64 / 2.0) * w,
        (ba.row() as f64 / 2.0) * h,
    )
}

/// 文字图层的排版度量（字距按字号百分比换算）
pub fn text_metrics_of(l: &TextLayer, font_size: f64) -> TextMetrics {
    let spacing = (l.letter_spacing / 100.0) * font_size;
    fonts::text_metrics(
        &l.content,
        &font_spec(l),
        font_size,
        spacing,
        l.line_height,
    )
}

/// 计算图层在图片坐标系中的包围盒（含旋转前的宽高）。边框 / 背景层为全画布。
/// `layers` 用于解析自定义锚点的父图层。
pub fn measure_layer(
    layer: &WatermarkLayer,
    img_w: f64,
    img_h: f64,
    layers: &[WatermarkLayer],
) -> LayerBox {
    measure_layer_inner(layer, img_w, img_h, layers, &BTreeSet::new())
}

fn measure_layer_inner(
    layer: &WatermarkLayer,
    img_w: f64,
    img_h: f64,
    layers: &[WatermarkLayer],
    seen: &BTreeSet<String>,
) -> LayerBox {
    let full = LayerBox {
        cx: img_w / 2.0,
        cy: img_h / 2.0,
        w: img_w,
        h: img_h,
        rotation: 0.0,
    };
    let Some(base) = base_of(layer) else {
        return full;
    };
    let long = img_w.max(img_h);
    let unit = wm_unit(img_w, img_h);
    let pivot = layer_anchor_inner(layer, img_w, img_h, layers, seen);

    match layer {
        WatermarkLayer::Image(l) => {
            let h = (base.scale / 100.0) * long;
            LayerBox {
                cx: pivot.0 + base.offset_x * unit,
                cy: pivot.1 + base.offset_y * unit,
                w: h * l.aspect,
                h,
                rotation: base.rotation,
            }
        }
        WatermarkLayer::Text(l) => {
            let font_size = font_size_of(l, long);
            let m = text_metrics_of(l, font_size);
            let mut w = m.content_w;
            let mut h = m.content_h;
            if l.background.enabled {
                let pad = (l.background.padding / 100.0) * font_size;
                w += pad * 2.0;
                h += pad * 2.0;
            }
            // 文字框锚点：框上 boxAnchorPoint 处对准定位点（居中时框中心 = 定位点）
            let ap = box_anchor_point(l, w, h);
            LayerBox {
                cx: pivot.0 + base.offset_x * unit + w / 2.0 - ap.0,
                cy: pivot.1 + base.offset_y * unit + h / 2.0 - ap.1,
                w,
                h,
                rotation: base.rotation,
            }
        }
        _ => full,
    }
}

/// 点（图片坐标系）是否落在图层包围盒内（按旋转求逆）
pub fn hit_test(b: &LayerBox, px: f64, py: f64) -> bool {
    let rad = (-b.rotation).to_radians();
    let dx = px - b.cx;
    let dy = py - b.cy;
    let x = dx * rad.cos() - dy * rad.sin();
    let y = dx * rad.sin() + dy * rad.cos();
    x.abs() <= b.w / 2.0 && y.abs() <= b.h / 2.0
}

/// 选中框手柄：四角缩放点 + 顶部旋转点
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum LayerHandleId {
    Nw,
    Ne,
    Se,
    Sw,
    Rotate,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct LayerHandle {
    pub id: LayerHandleId,
    pub x: f64,
    pub y: f64,
}

/// 选中框手柄的唯一几何入口：预览叠加层与工作室样张共用。
/// `rotate_dist` 为旋转手柄离包围盒上沿的距离（图片坐标），调用方按屏幕尺度折算。
pub fn layer_handles(b: &LayerBox, rotate_dist: f64) -> Vec<LayerHandle> {
    let rad = b.rotation.to_radians();
    let (cos, sin) = (rad.cos(), rad.sin());
    let at = |lx: f64, ly: f64| LayerHandle {
        id: LayerHandleId::Nw,
        x: b.cx + lx * cos - ly * sin,
        y: b.cy + lx * sin + ly * cos,
    };
    let mk = |id: LayerHandleId, lx: f64, ly: f64| LayerHandle { id, ..at(lx, ly) };
    vec![
        mk(LayerHandleId::Nw, -b.w / 2.0, -b.h / 2.0),
        mk(LayerHandleId::Ne, b.w / 2.0, -b.h / 2.0),
        mk(LayerHandleId::Se, b.w / 2.0, b.h / 2.0),
        mk(LayerHandleId::Sw, -b.w / 2.0, b.h / 2.0),
        mk(LayerHandleId::Rotate, 0.0, -b.h / 2.0 - rotate_dist),
    ]
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::types::{ImageLayer, TextBackground};

    fn text(id: &str, content: &str) -> TextLayer {
        TextLayer {
            base: BaseLayer {
                id: id.to_string(),
                visible: true,
                scale: 10.0,
                opacity: 100.0,
                ..BaseLayer::default()
            },
            content: content.to_string(),
            font_family: "sans-serif".to_string(),
            font_weight: 400.0,
            line_height: 1.2,
            background: TextBackground::default(),
            ..TextLayer::default()
        }
    }

    fn image(id: &str, aspect: f64) -> ImageLayer {
        ImageLayer {
            base: BaseLayer {
                id: id.to_string(),
                visible: true,
                scale: 20.0,
                opacity: 100.0,
                ..BaseLayer::default()
            },
            aspect,
            asset_id: "a".to_string(),
        }
    }

    #[test]
    fn anchor_point_is_a_third_grid() {
        assert_eq!(anchor_point(AnchorPreset::TopLeft, 100.0, 60.0), (0.0, 0.0));
        assert_eq!(
            anchor_point(AnchorPreset::MiddleCenter, 100.0, 60.0),
            (50.0, 30.0)
        );
        assert_eq!(
            anchor_point(AnchorPreset::BottomRight, 100.0, 60.0),
            (100.0, 60.0)
        );
    }

    #[test]
    fn image_box_centers_on_pivot() {
        let l = WatermarkLayer::Image(image("i", 2.0));
        let b = measure_layer(&l, 1000.0, 500.0, &[]);
        // scale 20% × 长边 1000 = 高 200，宽 = 高 × 2
        assert_eq!((b.w, b.h), (400.0, 200.0));
        assert_eq!((b.cx, b.cy), (500.0, 250.0));
    }

    #[test]
    fn offset_uses_reference_unit() {
        let mut t = text("t", "A");
        t.base.anchor = AnchorPreset::TopLeft;
        t.base.offset_x = 50.0;
        t.base.offset_y = 20.0;
        let l = WatermarkLayer::Text(t);
        // 长边 2000 → unit = 2
        let (x, y) = layer_pivot(&l, 2000.0, 1000.0, &[]);
        assert_eq!((x, y), (100.0, 40.0));
    }

    #[test]
    fn box_anchor_puts_corner_on_pivot() {
        let mut t = text("t", "A");
        t.base.anchor = AnchorPreset::TopLeft;
        t.box_anchor = Some(AnchorPreset::TopLeft);
        let l = WatermarkLayer::Text(t);
        let b = measure_layer(&l, 1000.0, 500.0, &[]);
        // 定位点在 (0,0)，框的左上角对准它 → 框中心在 (w/2, h/2)
        assert!((b.cx - b.w / 2.0).abs() < 1e-9);
        assert!((b.cy - b.h / 2.0).abs() < 1e-9);
    }

    #[test]
    fn layer_anchor_follows_parent_box_and_rotation() {
        let parent = WatermarkLayer::Image(image("p", 1.0));
        let mut child = text("c", "A");
        child.base.anchor_mode = Some(AnchorMode::Layer);
        child.base.anchor_parent_id = Some("p".to_string());
        child.base.anchor_parent = Some(AnchorPreset::BottomRight);
        let child = WatermarkLayer::Text(child);
        let layers = vec![parent.clone(), child.clone()];

        let pb = measure_layer(&parent, 1000.0, 1000.0, &layers);
        let (x, y) = layer_anchor(&child, 1000.0, 1000.0, &layers);
        assert!((x - (pb.cx + pb.w / 2.0)).abs() < 1e-6);
        assert!((y - (pb.cy + pb.h / 2.0)).abs() < 1e-6);

        // 父图层旋转 90°：右下角转到左下
        let mut rotated = image("p", 1.0);
        rotated.base.rotation = 90.0;
        let parent = WatermarkLayer::Image(rotated);
        let layers = vec![parent.clone(), child.clone()];
        let pb = measure_layer(&parent, 1000.0, 1000.0, &layers);
        let (x, y) = layer_anchor(&child, 1000.0, 1000.0, &layers);
        assert!((x - (pb.cx - pb.w / 2.0)).abs() < 1e-6, "x {x}");
        assert!((y - (pb.cy + pb.h / 2.0)).abs() < 1e-6, "y {y}");
    }

    #[test]
    fn anchor_cycle_falls_back_to_own_anchor() {
        let mut a = text("a", "A");
        a.base.anchor_mode = Some(AnchorMode::Layer);
        a.base.anchor_parent_id = Some("b".to_string());
        a.base.anchor = AnchorPreset::TopLeft;
        let mut b = text("b", "B");
        b.base.anchor_mode = Some(AnchorMode::Layer);
        b.base.anchor_parent_id = Some("a".to_string());
        b.base.anchor = AnchorPreset::TopLeft;
        let layers = vec![WatermarkLayer::Text(a), WatermarkLayer::Text(b)];
        // 成环也不死循环：链上第二次遇到自己时退回自身九宫格。
        // a → b（b 的父级 a 已在链上 → b 退回原点），a 落在 b 包围盒的左上角。
        let (x, y) = layer_anchor(&layers[0], 100.0, 100.0, &layers);
        assert!(x.is_finite() && y.is_finite());
        let seen = BTreeSet::from(["a".to_string()]);
        let bb = measure_layer_inner(&layers[1], 100.0, 100.0, &layers, &seen);
        assert!((x - (bb.cx - bb.w / 2.0)).abs() < 1e-9, "x {x}");
        assert!((y - (bb.cy - bb.h / 2.0)).abs() < 1e-9, "y {y}");
    }

    #[test]
    fn missing_parent_falls_back() {
        let mut a = text("a", "A");
        a.base.anchor_mode = Some(AnchorMode::Layer);
        a.base.anchor_parent_id = Some("nope".to_string());
        a.base.anchor = AnchorPreset::BottomRight;
        let l = WatermarkLayer::Text(a);
        assert_eq!(layer_anchor(&l, 100.0, 50.0, &[]), (100.0, 50.0));
    }

    #[test]
    fn custom_anchor_is_percent_of_image() {
        let mut a = text("a", "A");
        a.base.anchor_mode = Some(AnchorMode::Custom);
        a.base.anchor_x = Some(25.0);
        a.base.anchor_y = Some(75.0);
        let l = WatermarkLayer::Text(a);
        assert_eq!(layer_anchor(&l, 200.0, 100.0, &[]), (50.0, 75.0));
    }

    #[test]
    fn border_and_background_fill_the_canvas() {
        let l = WatermarkLayer::Border(crate::core::types::BorderLayer::default());
        let b = measure_layer(&l, 300.0, 200.0, &[]);
        assert_eq!((b.cx, b.cy, b.w, b.h, b.rotation), (150.0, 100.0, 300.0, 200.0, 0.0));
    }

    #[test]
    fn hit_test_respects_rotation() {
        let b = LayerBox {
            cx: 100.0,
            cy: 100.0,
            w: 200.0,
            h: 20.0,
            rotation: 90.0,
        };
        assert!(hit_test(&b, 100.0, 190.0));
        assert!(!hit_test(&b, 190.0, 100.0));
    }

    #[test]
    fn handles_sit_on_rotated_corners() {
        let b = LayerBox {
            cx: 0.0,
            cy: 0.0,
            w: 100.0,
            h: 50.0,
            rotation: 0.0,
        };
        let hs = layer_handles(&b, 10.0);
        assert_eq!(hs.len(), 5);
        assert_eq!((hs[0].x, hs[0].y), (-50.0, -25.0));
        assert_eq!((hs[2].x, hs[2].y), (50.0, 25.0));
        assert_eq!((hs[4].x, hs[4].y), (0.0, -35.0));
        assert_eq!(hs[4].id, LayerHandleId::Rotate);
    }
}
