//! 图层几何：包围盒、选中框手柄、命中测试。
//!
//! 这三样是预览叠加层与工作室样张共用的唯一几何来源。包围盒要量文字
//! （走字体缓存），所以是 `async`；手柄与命中测试是纯数学，标 `sync`——
//! 拖拽时每一帧都要调，不能等一个线程往返。

use crate::core::layout::{self, LayerBox};
use crate::core::types::{AnchorPreset, Crop, WatermarkLayer};
use anyhow::Result;

/// 可见定位图层的包围盒（图片坐标系）：JSON `[{ id, cx, cy, w, h, rotation }]`，
/// 顺序与传入的图层一致。边框 / 背景层不在其中。
pub async fn layer_boxes(layers_json: String, img_w: f64, img_h: f64) -> Result<String> {
    let layers: Vec<WatermarkLayer> = serde_json::from_str(&layers_json)?;
    let boxes: Vec<serde_json::Value> = layers
        .iter()
        .filter(|l| l.is_positional() && l.visible())
        .map(|l| {
            let b = layout::measure_layer(l, img_w, img_h, &layers);
            serde_json::json!({
                "id": l.id(),
                "cx": b.cx,
                "cy": b.cy,
                "w": b.w,
                "h": b.h,
                "rotation": b.rotation,
            })
        })
        .collect();
    Ok(serde_json::to_string(&boxes)?)
}

/// 单个图层的包围盒（图片坐标系）：JSON `{ cx, cy, w, h, rotation }`。
/// 拖拽缩放时只重量这一个图层。
pub async fn measure_layer(
    layer_json: String,
    layers_json: String,
    img_w: f64,
    img_h: f64,
) -> Result<String> {
    let layer: WatermarkLayer = serde_json::from_str(&layer_json)?;
    let layers: Vec<WatermarkLayer> = serde_json::from_str(&layers_json)?;
    let b = layout::measure_layer(&layer, img_w, img_h, &layers);
    Ok(serde_json::to_string(&b)?)
}

/// 选中框手柄：四角缩放点 + 顶部旋转点。JSON `[{ id, x, y }]`，
/// `id` 为 `"nw" | "ne" | "se" | "sw" | "rotate"`。
/// `rotate_dist` 是旋转手柄离包围盒上沿的距离（图片坐标），调用方按屏幕尺度折算。
#[flutter_rust_bridge::frb(sync)]
pub fn layer_handles(box_json: String, rotate_dist: f64) -> String {
    let Ok(b) = serde_json::from_str::<LayerBox>(&box_json) else {
        return "[]".into();
    };
    serde_json::to_string(&layout::layer_handles(&b, rotate_dist)).unwrap_or_else(|_| "[]".into())
}

/// 点（图片坐标系）是否落在包围盒内（按旋转求逆）
#[flutter_rust_bridge::frb(sync)]
pub fn hit_test(box_json: String, px: f64, py: f64) -> bool {
    serde_json::from_str::<LayerBox>(&box_json)
        .map(|b| layout::hit_test(&b, px, py))
        .unwrap_or(false)
}

/// 文字排版度量：JSON `{ lines, widths, ascent, descent, lh, contentW, contentH }`。
/// 工作室里调字距 / 行高时用来预览文字框的实际尺寸。
pub async fn text_metrics(layer_json: String, img_w: f64, img_h: f64) -> Result<String> {
    let layer: WatermarkLayer = serde_json::from_str(&layer_json)?;
    let WatermarkLayer::Text(text) = &layer else {
        return Ok("null".into());
    };
    let font_size = layout::font_size_of(text, img_w.max(img_h));
    let m = layout::text_metrics_of(text, font_size);
    Ok(serde_json::to_string(&serde_json::json!({
        "lines": m.lines,
        "widths": m.widths,
        "ascent": m.ascent,
        "descent": m.descent,
        "lh": m.lh,
        "contentW": m.content_w,
        "contentH": m.content_h,
    }))?)
}

/// 图层的定位点（锚点 + 偏移，图片坐标系）：JSON `[x, y]`
pub async fn layer_pivot(
    layer_json: String,
    layers_json: String,
    img_w: f64,
    img_h: f64,
) -> Result<String> {
    let layer: WatermarkLayer = serde_json::from_str(&layer_json)?;
    let layers: Vec<WatermarkLayer> = serde_json::from_str(&layers_json)?;
    let (x, y) = layout::layer_pivot(&layer, img_w, img_h, &layers);
    Ok(serde_json::to_string(&[x, y])?)
}

/// 九宫格锚点在图片中的坐标：JSON `[x, y]`。`anchor` 传 V1 的 kebab-case
/// 字面量（`top-left` … `bottom-right`）；认不出时按居中处理。
#[flutter_rust_bridge::frb(sync)]
pub fn anchor_point(anchor: String, img_w: f64, img_h: f64) -> String {
    let preset = AnchorPreset::parse(&anchor).unwrap_or_default();
    let (x, y) = layout::anchor_point(preset, img_w, img_h);
    serde_json::to_string(&[x, y]).unwrap_or_else(|_| "[0,0]".into())
}

/// 裁剪角度的取值范围（度）：UI 滑杆与数值框的上下限
#[flutter_rust_bridge::frb(sync)]
pub fn crop_rot_range() -> Vec<f64> {
    vec![
        crate::core::compose::CROP_ROT_MIN,
        crate::core::compose::CROP_ROT_MAX,
    ]
}

/// 「翻转 + 旋转」后的包围盒尺寸：JSON `[w, h]`（裁剪框的归一化基准）
#[flutter_rust_bridge::frb(sync)]
pub fn transformed_size(w: f64, h: f64, crop_json: Option<String>) -> String {
    let crop = parse_crop(crop_json.as_deref());
    let (tw, th) = crate::core::compose::transformed_size(w, h, crop.as_ref());
    serde_json::to_string(&[tw, th]).unwrap_or_else(|_| "[0,0]".into())
}

/// 裁剪框的旋转角（度）；没有裁剪或数值非法时为 0
#[flutter_rust_bridge::frb(sync)]
pub fn crop_rot(crop_json: Option<String>) -> f64 {
    crate::core::compose::crop_rot(parse_crop(crop_json.as_deref()).as_ref())
}

/// `null` / 空串 / 解析失败一律当作「没有裁剪」
fn parse_crop(json: Option<&str>) -> Option<Crop> {
    let text = json?.trim();
    if text.is_empty() || text == "null" {
        return None;
    }
    serde_json::from_str(text).ok()
}
