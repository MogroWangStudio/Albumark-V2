//! 跨桥接的数据模型。
//!
//! 字段名与 V1（Vue 版）的 JSON 完全一致：V1 落盘的水印 / 调节数据可以直接
//! 读入，迁移不需要逐字段翻译。Rust 侧只在需要时反序列化，用完即弃。

use serde::{Deserialize, Serialize};

/* ------------------------------------------------------------------ 调节 */

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Curves {
    pub rgb: Option<Vec<f64>>,
    pub r: Option<Vec<f64>>,
    pub g: Option<Vec<f64>>,
    pub b: Option<Vec<f64>>,
}

/// 8 色带 [红, 橙, 黄, 绿, 青, 蓝, 紫, 洋红] 的分色偏移
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct HslShift {
    pub h: Vec<f64>,
    pub s: Vec<f64>,
    pub l: Vec<f64>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum DenoiseMethod {
    Smooth,
    Edge,
    Median,
}

impl Default for DenoiseMethod {
    fn default() -> Self {
        DenoiseMethod::Edge
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum VignetteShape {
    Ellipse,
    Circle,
}

impl Default for VignetteShape {
    fn default() -> Self {
        VignetteShape::Ellipse
    }
}

/// 调节参数。滑杆一律 -100~100；曲线为 0–1 的扁平控制点。
///
/// 可选字段「缺省 = 中性」：V1 的重置会把键删掉而不是写 0 / 50，
/// 这里用 `Option` 保持同一语义，避免迁移后参数被悄悄改写。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Adjustments {
    pub brightness: f64,
    pub exposure: f64,
    pub contrast: f64,
    pub shadows: f64,
    pub highlights: f64,
    pub temperature: f64,
    pub tint: f64,
    pub vibrance: f64,
    pub saturation: f64,
    pub vignette: f64,
    pub dehaze: f64,
    pub clarity: f64,
    pub sharpen: f64,
    pub grain: f64,
    /// 旧数据只有这一条合成曲线
    pub curve: Option<Vec<f64>>,
    pub curves: Option<Curves>,
    pub hsl: Option<HslShift>,
    pub denoise: Option<f64>,
    pub denoise_method: Option<DenoiseMethod>,
    pub vignette_radius: Option<f64>,
    pub vignette_feather: Option<f64>,
    pub vignette_shape: Option<VignetteShape>,
}

/// 裁剪：x/y/w/h 归一化到「翻转 + 旋转后的包围盒」，rot 为角度（-359~360）。
///
/// 字段名与 V1 完全一致（V1 落盘的是 `rot`）；`rotation` 只是别名，
/// 容忍早期 V2 草稿写出的数据。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Crop {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
    #[serde(alias = "rotation", skip_serializing_if = "Option::is_none")]
    pub rot: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub flip_h: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub flip_v: Option<bool>,
}

/* ------------------------------------------------------------------ EXIF */

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct ExifSummary {
    pub make: Option<String>,
    pub model: Option<String>,
    pub lens: Option<String>,
    pub f_number: Option<f64>,
    pub exposure_time: Option<f64>,
    pub iso: Option<u32>,
    pub focal_length: Option<f64>,
    pub focal_length35: Option<f64>,
    pub date_time: Option<String>,
    pub artist: Option<String>,
}

/* ------------------------------------------------------------------ 水印 */

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum AnchorPreset {
    TopLeft,
    TopCenter,
    TopRight,
    MiddleLeft,
    MiddleCenter,
    MiddleRight,
    BottomLeft,
    BottomCenter,
    BottomRight,
}

impl Default for AnchorPreset {
    fn default() -> Self {
        AnchorPreset::MiddleCenter
    }
}

impl AnchorPreset {
    /// 九宫格列（0 左 / 1 中 / 2 右）
    pub fn col(self) -> u8 {
        match self {
            AnchorPreset::TopLeft | AnchorPreset::MiddleLeft | AnchorPreset::BottomLeft => 0,
            AnchorPreset::TopCenter
            | AnchorPreset::MiddleCenter
            | AnchorPreset::BottomCenter => 1,
            _ => 2,
        }
    }

    /// 九宫格行（0 上 / 1 中 / 2 下）
    pub fn row(self) -> u8 {
        match self {
            AnchorPreset::TopLeft | AnchorPreset::TopCenter | AnchorPreset::TopRight => 0,
            AnchorPreset::MiddleLeft
            | AnchorPreset::MiddleCenter
            | AnchorPreset::MiddleRight => 1,
            _ => 2,
        }
    }

    pub fn parse(s: &str) -> Option<AnchorPreset> {
        Some(match s {
            "top-left" => AnchorPreset::TopLeft,
            "top-center" => AnchorPreset::TopCenter,
            "top-right" => AnchorPreset::TopRight,
            "middle-left" => AnchorPreset::MiddleLeft,
            "middle-center" => AnchorPreset::MiddleCenter,
            "middle-right" => AnchorPreset::MiddleRight,
            "bottom-left" => AnchorPreset::BottomLeft,
            "bottom-center" => AnchorPreset::BottomCenter,
            "bottom-right" => AnchorPreset::BottomRight,
            _ => return None,
        })
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum BlendMode {
    Normal,
    Multiply,
    Screen,
    Overlay,
    SoftLight,
    Difference,
    Luminosity,
}

impl Default for BlendMode {
    fn default() -> Self {
        BlendMode::Normal
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum AnchorMode {
    Image,
    Layer,
    Custom,
}

impl Default for AnchorMode {
    fn default() -> Self {
        AnchorMode::Image
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct TileOptions {
    pub enabled: bool,
    /// 水平间距，占图层宽度的百分比
    pub gap_x: f64,
    /// 垂直间距，占图层高度的百分比
    pub gap_y: f64,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct TextShadow {
    pub enabled: bool,
    pub blur: f64,
    pub opacity: f64,
    pub x: f64,
    pub y: f64,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct TextStroke {
    pub enabled: bool,
    pub width: f64,
    pub color: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct TextBackground {
    pub enabled: bool,
    pub color: String,
    pub opacity: f64,
    pub padding: f64,
    pub radius: f64,
}

/// 多行文字在框内的水平对齐
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum TextAlign {
    Left,
    Center,
    Right,
}

impl Default for TextAlign {
    fn default() -> Self {
        TextAlign::Left
    }
}

/// 文本 / 图片图层的公共几何字段
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct BaseLayer {
    pub id: String,
    pub name: String,
    pub visible: bool,
    pub anchor: AnchorPreset,
    pub anchor_mode: Option<AnchorMode>,
    pub anchor_parent_id: Option<String>,
    pub anchor_parent: Option<AnchorPreset>,
    pub anchor_x: Option<f64>,
    pub anchor_y: Option<f64>,
    /// 长边 1000px 参考画布上的设计像素
    pub offset_x: f64,
    pub offset_y: f64,
    /// 基准尺寸占图片长边的百分比
    pub scale: f64,
    pub rotation: f64,
    pub opacity: f64,
    pub blend: BlendMode,
    pub tile: TileOptions,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct TextLayer {
    #[serde(flatten)]
    pub base: BaseLayer,
    pub content: String,
    pub font_family: String,
    pub font_weight: f64,
    pub italic: bool,
    pub color: String,
    /// 字距（字号百分比）
    pub letter_spacing: f64,
    pub line_height: f64,
    pub align: TextAlign,
    pub box_anchor: Option<AnchorPreset>,
    pub shadow: TextShadow,
    pub stroke: TextStroke,
    pub background: TextBackground,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct ImageLayer {
    #[serde(flatten)]
    pub base: BaseLayer,
    pub asset_id: String,
    /// 宽高比（宽/高）
    pub aspect: f64,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct BorderLayer {
    pub id: String,
    pub name: String,
    pub visible: bool,
    pub linked: Option<bool>,
    pub top: f64,
    pub right: f64,
    pub bottom: f64,
    pub left: f64,
    pub color_top: String,
    pub color_right: String,
    pub color_bottom: String,
    pub color_left: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum BgSource {
    /// V1 落盘的字面量是 `self`（Rust 保留字，枚举名加下划线后缀）
    #[serde(rename = "self")]
    Self_,
    Custom,
}

impl Default for BgSource {
    fn default() -> Self {
        BgSource::Self_
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum BgFit {
    Background,
    Custom,
}

impl Default for BgFit {
    fn default() -> Self {
        BgFit::Background
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct BackgroundLayer {
    pub id: String,
    pub name: String,
    pub visible: bool,
    pub source: BgSource,
    pub asset_id: Option<String>,
    pub aspect: Option<f64>,
    pub fit: BgFit,
    pub ratio: Option<String>,
    pub expand: f64,
    pub expand_x: f64,
    pub expand_y: f64,
    pub blur: f64,
    pub overlay_color: Option<String>,
    pub overlay_opacity: Option<f64>,
    pub photo_scale: f64,
    pub offset_x: f64,
    pub offset_y: f64,
    pub radius: f64,
    pub shadow: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "lowercase")]
pub enum WatermarkLayer {
    Text(TextLayer),
    Image(ImageLayer),
    Border(BorderLayer),
    Background(BackgroundLayer),
}

impl WatermarkLayer {
    pub fn id(&self) -> &str {
        match self {
            WatermarkLayer::Text(l) => &l.base.id,
            WatermarkLayer::Image(l) => &l.base.id,
            WatermarkLayer::Border(l) => &l.id,
            WatermarkLayer::Background(l) => &l.id,
        }
    }

    pub fn visible(&self) -> bool {
        match self {
            WatermarkLayer::Text(l) => l.base.visible,
            WatermarkLayer::Image(l) => l.base.visible,
            WatermarkLayer::Border(l) => l.visible,
            WatermarkLayer::Background(l) => l.visible,
        }
    }

    /// 边框 / 背景层没有独立位置，不参与框选与整组拖动
    pub fn is_positional(&self) -> bool {
        matches!(self, WatermarkLayer::Text(_) | WatermarkLayer::Image(_))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// V1 落盘的水印图层（字段名与取值字面量照抄 V1 的 store 默认值）
    const V1_LAYERS: &str = r##"[
      {
        "id": "t1", "type": "text", "name": "文本水印", "visible": true,
        "anchor": "bottom-right", "anchorMode": "layer", "anchorParentId": "i1",
        "anchorParent": "top-left", "offsetX": -40, "offsetY": -40, "scale": 3.6,
        "rotation": 0, "opacity": 100, "blend": "soft-light",
        "tile": { "enabled": true, "gapX": 120, "gapY": 90 },
        "content": "{Model} · {FocalLength}", "boxAnchor": "bottom-right",
        "fontFamily": "-apple-system, BlinkMacSystemFont, \"PingFang SC\", sans-serif",
        "fontWeight": 600, "italic": false, "color": "#FFFFFF",
        "letterSpacing": 4, "lineHeight": 1.45, "align": "center",
        "shadow": { "enabled": true, "blur": 18, "opacity": 55, "x": 0, "y": 8 },
        "stroke": { "enabled": false, "width": 6, "color": "#000000" },
        "background": { "enabled": false, "color": "#000000", "opacity": 45, "padding": 6, "radius": 14 }
      },
      { "id": "i1", "type": "image", "name": "图片水印", "visible": true,
        "anchor": "middle-center", "anchorMode": "custom", "anchorX": 30, "anchorY": 70,
        "offsetX": 0, "offsetY": 0, "scale": 12, "rotation": 15, "opacity": 80,
        "blend": "normal", "tile": { "enabled": false, "gapX": 0, "gapY": 0 },
        "assetId": "a1", "aspect": 1.5 },
      { "id": "b1", "type": "border", "name": "边框", "visible": true, "linked": false,
        "top": 24, "right": 12, "bottom": 24, "left": 12,
        "colorTop": "#FFFFFF", "colorRight": "#000000", "colorBottom": "#FFFFFF", "colorLeft": "#000000" },
      { "id": "g1", "type": "background", "name": "背景水印", "visible": true,
        "source": "self", "fit": "background", "ratio": "4:5", "expand": 30,
        "expandX": 12, "expandY": 12, "blur": 35, "overlayColor": "#101010", "overlayOpacity": 40,
        "photoScale": 100, "offsetX": 0, "offsetY": 0, "radius": 8, "shadow": 25 }
    ]"##;

    #[test]
    fn reads_v1_layers_verbatim() {
        let layers: Vec<WatermarkLayer> = serde_json::from_str(V1_LAYERS).expect("V1 图层应当能直接读入");
        assert_eq!(layers.len(), 4);

        let WatermarkLayer::Text(t) = &layers[0] else {
            panic!("第一层是文本")
        };
        assert_eq!(t.base.id, "t1");
        assert_eq!(t.base.anchor, AnchorPreset::BottomRight);
        assert_eq!(t.base.anchor_mode, Some(AnchorMode::Layer));
        assert_eq!(t.base.anchor_parent_id.as_deref(), Some("i1"));
        assert_eq!(t.base.anchor_parent, Some(AnchorPreset::TopLeft));
        assert_eq!((t.base.offset_x, t.base.offset_y), (-40.0, -40.0));
        assert_eq!(t.base.blend, BlendMode::SoftLight);
        assert!(t.base.tile.enabled);
        assert_eq!((t.base.tile.gap_x, t.base.tile.gap_y), (120.0, 90.0));
        assert_eq!(t.content, "{Model} · {FocalLength}");
        assert_eq!(t.box_anchor, Some(AnchorPreset::BottomRight));
        assert_eq!(t.font_weight, 600.0);
        assert_eq!(t.align, TextAlign::Center);
        assert_eq!(t.shadow.blur, 18.0);
        assert_eq!(t.stroke.width, 6.0);
        assert_eq!(t.background.padding, 6.0);

        let WatermarkLayer::Image(i) = &layers[1] else {
            panic!("第二层是图片")
        };
        assert_eq!(i.base.anchor_mode, Some(AnchorMode::Custom));
        assert_eq!((i.base.anchor_x, i.base.anchor_y), (Some(30.0), Some(70.0)));
        assert_eq!(i.base.rotation, 15.0);
        assert_eq!(i.asset_id, "a1");
        assert_eq!(i.aspect, 1.5);

        let WatermarkLayer::Border(b) = &layers[2] else {
            panic!("第三层是边框")
        };
        assert_eq!(b.linked, Some(false));
        assert_eq!((b.top, b.right, b.bottom, b.left), (24.0, 12.0, 24.0, 12.0));
        assert_eq!(b.color_right, "#000000");

        let WatermarkLayer::Background(g) = &layers[3] else {
            panic!("第四层是背景")
        };
        assert_eq!(g.source, BgSource::Self_);
        assert_eq!(g.fit, BgFit::Background);
        assert_eq!(g.ratio.as_deref(), Some("4:5"));
        assert_eq!(g.overlay_color.as_deref(), Some("#101010"));
        assert_eq!(g.overlay_opacity, Some(40.0));
        assert_eq!((g.photo_scale, g.radius, g.shadow), (100.0, 8.0, 25.0));
    }

    #[test]
    fn writes_back_the_same_json() {
        let layers: Vec<WatermarkLayer> = serde_json::from_str(V1_LAYERS).expect("读入");
        let again: Vec<WatermarkLayer> =
            serde_json::from_str(&serde_json::to_string(&layers).expect("写出")).expect("再读");
        assert_eq!(
            serde_json::to_value(&layers).unwrap(),
            serde_json::to_value(&again).unwrap()
        );
        // 关键字面量不能被改写：V1 认 `self` / `rot` / `4:5`
        let out = serde_json::to_string(&layers).unwrap();
        assert!(out.contains("\"source\":\"self\""));
        assert!(out.contains("\"anchorMode\":\"layer\""));
    }

    #[test]
    fn crop_uses_v1_field_names() {
        let c: Crop = serde_json::from_str(
            r##"{ "x": 0.1, "y": 0.2, "w": 0.5, "h": 0.5, "rot": 12.5, "flipH": true, "flipV": false }"##,
        )
        .expect("V1 裁剪");
        assert_eq!(c.rot, Some(12.5));
        assert_eq!(c.flip_h, Some(true));
        // 早期 V2 草稿写的是 rotation：别名仍能读入
        let alias: Crop = serde_json::from_str(r##"{ "x": 0, "y": 0, "w": 1, "h": 1, "rotation": 30 }"##)
            .expect("别名");
        assert_eq!(alias.rot, Some(30.0));
    }

    #[test]
    fn missing_optional_fields_stay_neutral() {
        // V1 的重置是删键而不是写 0：缺省必须读成中性，而不是报错
        let a: Adjustments = serde_json::from_str(r##"{ "brightness": 10 }"##).expect("部分调节");
        assert_eq!(a.brightness, 10.0);
        assert_eq!(a.contrast, 0.0);
        assert!(a.curve.is_none() && a.curves.is_none() && a.hsl.is_none());
        assert!(a.denoise.is_none() && a.denoise_method.is_none());
    }
}
