//! 等效焦距换算：物理焦距 × 机身裁切系数 = 35mm 等效焦距。
//!
//! 系数按可靠程度依次取自三处，取到即止——
//! 1. 相机自己写的 FocalLengthIn35mmFormat：同一机身换镜头、开数码变焦时
//!    系数各不相同，只有相机给的值是准的（手机、无人机、运动相机基本都写）；
//! 2. 机身画幅表：厂商标称的换算倍率（APS-C 约 1.5 / 1.6、4/3 画幅 2、
//!    全画幅 1），输出与相机宣传口径一致，也不受照片被缩放过的干扰；
//! 3. 焦平面分辨率 + EXIF 像素尺寸 → 传感器物理尺寸：画幅表没收录的机身
//!    （徕卡 M、电影机等）用这个；照片被第三方工具缩放且没同步改焦平面
//!    分辨率时会偏，所以只在有机型可查时不采信。

use crate::core::types::ExifSummary;
use regex::Regex;
use std::sync::OnceLock;

/// 35mm 全画幅对角线（mm）：√(36² + 24²)
const FULL_FRAME_DIAG: f64 = 43.266_615_305_567_875;

const FF: f64 = 1.0;
const CROP_15: f64 = 1.5;
const CROP_16: f64 = 1.6;
const MFT: f64 = 2.0;
const ONE_INCH: f64 = 2.7;
/// 44×33 中画幅
const MF_4433: f64 = 0.79;
/// 53×40 中画幅
const MF_5340: f64 = 0.65;

/// 焦平面分辨率单位（EXIF FocalPlaneResolutionUnit）
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FocalPlaneUnit {
    Inch,
    Centimeter,
    Millimeter,
    Micrometer,
    /// 1「无绝对单位」或未知取值：分辨率数字没有意义
    Unknown,
}

impl FocalPlaneUnit {
    pub fn from_exif(code: u16) -> FocalPlaneUnit {
        match code {
            2 => FocalPlaneUnit::Inch,
            3 => FocalPlaneUnit::Centimeter,
            4 => FocalPlaneUnit::Millimeter,
            5 => FocalPlaneUnit::Micrometer,
            _ => FocalPlaneUnit::Unknown,
        }
    }
}

/// 解析等效焦距所需的原始 EXIF 字段
#[derive(Debug, Clone, Default)]
pub struct FocalPlaneTags {
    pub make: Option<String>,
    pub model: Option<String>,
    pub focal_length_in_35mm_format: Option<f64>,
    pub focal_plane_x_resolution: Option<f64>,
    pub focal_plane_y_resolution: Option<f64>,
    pub focal_plane_resolution_unit: Option<FocalPlaneUnit>,
    pub exif_image_width: Option<u32>,
    pub exif_image_height: Option<u32>,
    pub image_width: Option<u32>,
    pub image_height: Option<u32>,
}

fn positive(n: Option<f64>) -> Option<f64> {
    match n {
        Some(v) if v.is_finite() && v > 0.0 => Some(v),
        _ => None,
    }
}

/// JS `Math.round`：半数向上（`.5` 进位），与 Rust 的「半数远离零」在负数上不同
fn js_round(v: f64) -> f64 {
    (v + 0.5).floor()
}

/// 焦距文本：取整到 1mm；不足 0.5mm 的极端值保留一位小数，不输出 0mm
pub fn focal_text(mm: f64) -> String {
    let r = js_round(mm);
    if r > 0.0 {
        format!("{}mm", r as i64)
    } else {
        format!("{}mm", js_round(mm * 10.0) / 10.0)
    }
}

/// FocalPlaneResolutionUnit → 每单位多少毫米；缺省按 EXIF 规范视为英寸
fn unit_mm(unit: Option<FocalPlaneUnit>) -> Option<f64> {
    match unit {
        None => Some(25.4),
        Some(FocalPlaneUnit::Inch) => Some(25.4),
        Some(FocalPlaneUnit::Centimeter) => Some(10.0),
        Some(FocalPlaneUnit::Millimeter) => Some(1.0),
        Some(FocalPlaneUnit::Micrometer) => Some(0.001),
        Some(FocalPlaneUnit::Unknown) => None,
    }
}

/// 焦平面分辨率 → 传感器物理尺寸 → 裁切系数。
/// 算出离谱的画幅（比 44×33 中画幅还大、比手机长焦还小）视为数据不自洽。
pub fn crop_from_focal_plane(t: &FocalPlaneTags) -> Option<f64> {
    let x_res = positive(t.focal_plane_x_resolution)?;
    let y_res = positive(t.focal_plane_y_resolution)?;
    let unit = unit_mm(t.focal_plane_resolution_unit)?;
    let w = positive(t.exif_image_width.map(|v| v as f64))
        .or_else(|| positive(t.image_width.map(|v| v as f64)))?;
    let h = positive(t.exif_image_height.map(|v| v as f64))
        .or_else(|| positive(t.image_height.map(|v| v as f64)))?;
    let crop = FULL_FRAME_DIAG / ((w / x_res) * unit).hypot((h / y_res) * unit);
    if (0.5..=20.0).contains(&crop) {
        Some(crop)
    } else {
        None
    }
}

/* ---------- 机身画幅表 ---------- */

enum ModelPat {
    Re(Regex),
    /// 含负向前瞻的两条规则（Rust 正则不支持前瞻），改写成闭包
    Olympus43,
    SamsungNx,
}

struct BodyRule {
    make: Regex,
    model: ModelPat,
    crop: f64,
}

fn re(pattern: &str, case_insensitive: bool) -> Regex {
    let p = if case_insensitive {
        format!("(?i){pattern}")
    } else {
        pattern.to_string()
    };
    Regex::new(&p).expect("机身画幅表的正则必须能编译")
}

fn starts_ci(s: &str, prefix: &str) -> bool {
    s.len() >= prefix.len() && s.as_bytes()[..prefix.len()].eq_ignore_ascii_case(prefix.as_bytes())
}

/// `^(OM-|E-(?!10$|20)|PEN|EM\b)`：E-10 / E-20 是例外，其余 E- 系列都是 4/3 画幅
fn olympus_43(model: &str) -> bool {
    if starts_ci(model, "OM-") || starts_ci(model, "PEN") {
        return true;
    }
    if starts_ci(model, "E-") {
        let rest = &model[2..];
        return !rest.eq_ignore_ascii_case("10") && !rest.eq_ignore_ascii_case("20");
    }
    if starts_ci(model, "EM") {
        // \b：紧随其后要么到头，要么不是单词字符
        return match model[2..].chars().next() {
            None => true,
            Some(c) => !(c.is_alphanumeric() || c == '_'),
        };
    }
    false
}

/// `^NX(?! ?MINI)`：NX MINI 是小底，不算 APS-C
fn samsung_nx(model: &str) -> bool {
    if !starts_ci(model, "NX") {
        return false;
    }
    let rest = &model[2..];
    !starts_ci(rest, "MINI") && !starts_ci(rest, " MINI")
}

/// 常见机身的标称裁切系数，自上而下首条命中即止。
/// 只收录画幅明确、型号规律清楚的机身；小巧的 DC 与手机不收
/// （同一机身多颗镜头、系数各不相同，只能靠相机给的 35mm 等效值）。
/// 新增机型时保持「全画幅 / 特例在前，宽泛规则在后」的顺序。
fn body_rules() -> &'static [BodyRule] {
    static RULES: OnceLock<Vec<BodyRule>> = OnceLock::new();
    RULES.get_or_init(|| {
        vec![
            // 富士：GFX 为中画幅；X 卡口与 X100 系列为 APS-C
            BodyRule { make: re("FUJIFILM", true), model: ModelPat::Re(re("^GFX", false)), crop: MF_4433 },
            BodyRule {
                make: re("FUJIFILM", true),
                model: ModelPat::Re(re("^(FINEPIX )?X(-(T|H|E|PRO|M|A)\\d|100|70|-S\\d{2})", true)),
                crop: CROP_15,
            },
            // 奥之心 / 奥林巴斯：OM、E-M、E-P、PEN 与早期 4/3 单反同为 4/3 画幅
            BodyRule {
                make: re("OLYMPUS|OM SYSTEM|OM DIGITAL", true),
                model: ModelPat::Olympus43,
                crop: MFT,
            },
            // 佳能 EOS（型号带 Canon 前缀）：全画幅
            BodyRule {
                make: re("CANON", true),
                model: ModelPat::Re(re(
                    "^(CANON )?EOS[- ](1D|3D|5D|6D|R1\\b|R3\\b|R5\\b|R6\\b|R8\\b|RP\\b|R\\b)",
                    true,
                )),
                crop: FF,
            },
            // 佳能 EOS：APS-C（RF-S 机型、M 系列、单反与 Rebel / Kiss）
            BodyRule {
                make: re("CANON", true),
                model: ModelPat::Re(re(
                    "^(CANON )?EOS[- ](R7\\b|R10\\b|R50(V)?\\b|R100\\b|M(\\d|Mark\\b|\\b)|REBEL|KISS|DIGITAL|\\d+D[A-Z]?\\b|D(30|60)\\b)",
                    true,
                )),
                crop: CROP_16,
            },
            // 尼康 Z（型号带 NIKON 前缀）：DX 机型在前，其余（Z5 / Z6 / Z7 / Z8 / Z9 / Zf）为全画幅
            BodyRule {
                make: re("NIKON", true),
                model: ModelPat::Re(re("^NIKON\\s?Z\\s?(30|40|50|FC)(II)?$", true)),
                crop: CROP_15,
            },
            BodyRule { make: re("NIKON", true), model: ModelPat::Re(re("^NIKON\\s?Z", true)), crop: FF },
            // 尼康 1：1 英寸
            BodyRule {
                make: re("NIKON", true),
                model: ModelPat::Re(re("^(NIKON\\s?1\\s?)?[JSV]\\s?\\d$|^(NIKON\\s?1\\s?)?AW1$", true)),
                crop: ONE_INCH,
            },
            // 尼康单反：1/2/3/4/5/6 系与 Df / D6xx / D7xx / D8xx 为全画幅，其余 DX
            BodyRule {
                make: re("NIKON", true),
                model: ModelPat::Re(re(
                    "^(NIKON )?D(1|2|3|4|5|6)(H|X|S)?S?$|^(NIKON )?D(F|700|750|780|800E?|810A?|850|600|610)$",
                    true,
                )),
                crop: FF,
            },
            BodyRule {
                make: re("NIKON", true),
                model: ModelPat::Re(re("^(NIKON )?D\\d{2,4}[A-Z]{0,2}$", true)),
                crop: CROP_15,
            },
            // 索尼 E 卡口：型号首位 1 / 7 / 9 为全画幅，3–6 为 APS-C
            BodyRule { make: re("SONY", true), model: ModelPat::Re(re("^ILCE-(1|7|9)", true)), crop: FF },
            BodyRule { make: re("SONY", true), model: ModelPat::Re(re("^ILCE-[3456Q]", true)), crop: CROP_15 },
            BodyRule {
                make: re("SONY", true),
                model: ModelPat::Re(re("^ILME-(FX3|FX2|FR7|FR8)\\b", true)),
                crop: FF,
            },
            BodyRule {
                make: re("SONY", true),
                model: ModelPat::Re(re("^ILME-FX30|^NEX-|^ILCA-", true)),
                crop: CROP_15,
            },
            BodyRule {
                make: re("SONY", true),
                model: ModelPat::Re(re("^ZV-E1\\b|^DSC-RX1(R(M2| II)?)?\\b", true)),
                crop: FF,
            },
            BodyRule { make: re("SONY", true), model: ModelPat::Re(re("^ZV-E10", true)), crop: CROP_15 },
            BodyRule {
                make: re("SONY", true),
                model: ModelPat::Re(re("^ZV-1|^DSC-RX(0|10|100)", true)),
                crop: ONE_INCH,
            },
            // 索尼 A 卡口：A900 / A850 / A99 为全画幅，其余 APS-C
            BodyRule {
                make: re("SONY", true),
                model: ModelPat::Re(re("^(SLT-|DSLR-)?A(99|850|900)(II|V)?\\b", true)),
                crop: FF,
            },
            BodyRule {
                make: re("SONY", true),
                model: ModelPat::Re(re("^(SLT-|DSLR-)?A\\d{2,3}(II|V)?$", true)),
                crop: CROP_15,
            },
            // 松下：G 系列为 4/3 画幅，S 系列为全画幅
            BodyRule { make: re("PANASONIC", true), model: ModelPat::Re(re("^(DC|DMC)-G", true)), crop: MFT },
            BodyRule { make: re("PANASONIC", true), model: ModelPat::Re(re("^(DC|DMC)-S", true)), crop: FF },
            // 宾得（理光映像时代的 Make 是 RICOH，型号仍以 PENTAX 开头）
            BodyRule {
                make: re("PENTAX|RICOH", true),
                model: ModelPat::Re(re("^PENTAX\\s?645", true)),
                crop: MF_4433,
            },
            BodyRule {
                make: re("PENTAX|RICOH", true),
                model: ModelPat::Re(re("^PENTAX\\s?K-?1\\b", true)),
                crop: FF,
            },
            BodyRule {
                make: re("PENTAX|RICOH", true),
                model: ModelPat::Re(re("^PENTAX\\s?K(-|\\d|[A-Z]{1,2}\\b)", true)),
                crop: CROP_15,
            },
            // 理光 GR（APS-C）；更早的 GR DIGITAL 是小底，不在此列
            BodyRule {
                make: re("RICOH", true),
                model: ModelPat::Re(re("RICOH GR( III| IIIx| II)?$", true)),
                crop: CROP_15,
            },
            // 三星 NX
            BodyRule { make: re("SAMSUNG", true), model: ModelPat::SamsungNx, crop: CROP_15 },
            // 适马 fp
            BodyRule { make: re("SIGMA", true), model: ModelPat::Re(re("^FP( L)?$", true)), crop: FF },
            // 哈苏
            BodyRule {
                make: re("HASSELBLAD", true),
                model: ModelPat::Re(re("^(X1D|X2D|907X|CFV II|H6D-50C|H5D-50C)", true)),
                crop: MF_4433,
            },
            BodyRule {
                make: re("HASSELBLAD", true),
                model: ModelPat::Re(re("^(H6D-100C|H6D-400C|H5D-60|H4D-60)", true)),
                crop: MF_5340,
            },
            // 徕卡：M8 是 APS-H 特例，其余数码 M 与 Q / SL 为全画幅
            BodyRule { make: re("LEICA", true), model: ModelPat::Re(re("^M8", true)), crop: 1.33 },
            BodyRule { make: re("LEICA", true), model: ModelPat::Re(re("^M|^Q|^SL", true)), crop: FF },
            BodyRule { make: re("LEICA", true), model: ModelPat::Re(re("^S[23]\\b", true)), crop: 0.8 },
            BodyRule {
                make: re("LEICA", true),
                model: ModelPat::Re(re("^(CL|TL|T\\b|D-LUX 7)", true)),
                crop: CROP_15,
            },
        ]
    })
}

/// 机身画幅表：返回标称裁切系数，没收录返回 None。
pub fn body_crop_factor(make: Option<&str>, model: Option<&str>) -> Option<f64> {
    let m = make?.trim();
    let p = model?.trim();
    if m.is_empty() || p.is_empty() {
        return None;
    }
    for rule in body_rules() {
        if !rule.make.is_match(m) {
            continue;
        }
        let hit = match &rule.model {
            ModelPat::Re(re) => re.is_match(p),
            ModelPat::Olympus43 => olympus_43(p),
            ModelPat::SamsungNx => samsung_nx(p),
        };
        if hit {
            return Some(rule.crop);
        }
    }
    None
}

/// 解析 35mm 等效焦距（mm）。三级来源见文件头；三处都取不到返回 None。
pub fn equivalent_focal_length(raw: &FocalPlaneTags, focal_length: Option<f64>) -> Option<f64> {
    if let Some(declared) = positive(raw.focal_length_in_35mm_format) {
        return Some(declared);
    }
    let focal = positive(focal_length)?;
    if let Some(nominal) = body_crop_factor(raw.make.as_deref(), raw.model.as_deref()) {
        return Some(focal * nominal);
    }
    let measured = crop_from_focal_plane(raw)?;
    Some(focal * measured)
}

/// 等效焦距与物理焦距输出一致（全画幅机身，或相机把两者写成同一个值）。
pub fn eq_focal_same(exif: Option<&ExifSummary>) -> bool {
    match exif {
        Some(e) => match (e.focal_length, e.focal_length35) {
            (Some(f), Some(f35)) => js_round(f) == js_round(f35),
            _ => false,
        },
        None => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tags(make: &str, model: &str) -> FocalPlaneTags {
        FocalPlaneTags {
            make: Some(make.to_string()),
            model: Some(model.to_string()),
            ..Default::default()
        }
    }

    #[test]
    fn focal_text_rounds_to_mm() {
        assert_eq!(focal_text(24.4), "24mm");
        assert_eq!(focal_text(6.765), "7mm");
        assert_eq!(focal_text(0.3), "0.3mm");
    }

    #[test]
    fn full_frame_bodies() {
        for (make, model) in [
            ("Canon", "Canon EOS R5"),
            ("NIKON CORPORATION", "NIKON Z 8"),
            ("SONY", "ILCE-7RM5"),
            ("LEICA CAMERA AG", "Q3"),
            ("SIGMA", "fp L"),
        ] {
            assert_eq!(
                body_crop_factor(Some(make), Some(model)),
                Some(1.0),
                "{model}"
            );
        }
    }

    #[test]
    fn apsc_bodies() {
        for (make, model) in [
            ("FUJIFILM", "X-T5"),
            ("NIKON CORPORATION", "NIKON Z 50"),
            ("SONY", "ILCE-6700"),
            ("RICOH IMAGING COMPANY, LTD.", "RICOH GR IIIx"),
            ("SAMSUNG", "NX500"),
        ] {
            assert_eq!(
                body_crop_factor(Some(make), Some(model)),
                Some(1.5),
                "{model}"
            );
        }
    }

    #[test]
    fn canon_apsc_is_16() {
        assert_eq!(
            body_crop_factor(Some("Canon"), Some("Canon EOS 5D Mark IV")),
            Some(1.0)
        );
        assert_eq!(
            body_crop_factor(Some("Canon"), Some("Canon EOS 850D")),
            Some(1.6)
        );
        assert_eq!(
            body_crop_factor(Some("Canon"), Some("Canon EOS RP")),
            Some(1.0)
        );
    }

    #[test]
    fn medium_format() {
        assert_eq!(
            body_crop_factor(Some("FUJIFILM"), Some("GFX100 II")),
            Some(0.79)
        );
        assert_eq!(
            body_crop_factor(Some("HASSELBLAD"), Some("X2D 100C")),
            Some(0.79)
        );
        assert_eq!(
            body_crop_factor(Some("HASSELBLAD"), Some("H6D-100C")),
            Some(0.65)
        );
    }

    #[test]
    fn leica_m8_is_aps_h() {
        let make = Some("LEICA CAMERA AG");
        assert_eq!(body_crop_factor(make, Some("M8.2")), Some(1.33));
        assert_eq!(body_crop_factor(make, Some("M11")), Some(1.0));
        assert_eq!(body_crop_factor(make, Some("SL2-S")), Some(1.0));
        // 型号带 LEICA 前缀时规则不命中，与 V1 一致：交由焦平面分辨率兜底
        assert_eq!(body_crop_factor(make, Some("LEICA M11")), None);
    }

    #[test]
    fn olympus_lookahead_exceptions() {
        let make = Some("OLYMPUS IMAGING CORP.");
        assert_eq!(body_crop_factor(make, Some("E-M10")), Some(2.0));
        assert_eq!(body_crop_factor(make, Some("E-M1")), Some(2.0));
        assert_eq!(body_crop_factor(make, Some("E-P7")), Some(2.0));
        // E-10 / E-20 是早期小底单反，不算 4/3
        assert_eq!(body_crop_factor(make, Some("E-10")), None);
        assert_eq!(body_crop_factor(make, Some("E-20")), None);
        assert_eq!(body_crop_factor(make, Some("E-100")), Some(2.0));
    }

    #[test]
    fn samsung_nx_mini_excluded() {
        let make = Some("SAMSUNG");
        assert_eq!(body_crop_factor(make, Some("NX MINI")), None);
        assert_eq!(body_crop_factor(make, Some("NXMINI")), None);
        assert_eq!(body_crop_factor(make, Some("NX300")), Some(1.5));
    }

    #[test]
    fn unknown_body_falls_back_to_focal_plane() {
        let mut t = tags("SomeMaker", "SomeModel");
        t.focal_plane_x_resolution = Some(4000.0);
        t.focal_plane_y_resolution = Some(4000.0);
        t.focal_plane_resolution_unit = Some(FocalPlaneUnit::Inch);
        t.exif_image_width = Some(6000);
        t.exif_image_height = Some(4000);
        let eq = equivalent_focal_length(&t, Some(50.0)).unwrap();
        // 6000/4000 inch = 38.1mm 宽 → 对角线 ≈ 46.1mm → 系数 ≈ 0.94
        assert!((eq - 50.0 * 0.938).abs() < 1.0, "eq={eq}");
    }

    #[test]
    fn declared_35mm_wins() {
        let mut t = tags("Apple", "iPhone 17 Pro");
        t.focal_length_in_35mm_format = Some(24.0);
        assert_eq!(equivalent_focal_length(&t, Some(6.765)), Some(24.0));
    }

    #[test]
    fn absurd_sensor_size_is_rejected() {
        let mut t = tags("SomeMaker", "SomeModel");
        t.focal_plane_x_resolution = Some(1.0);
        t.focal_plane_y_resolution = Some(1.0);
        t.focal_plane_resolution_unit = Some(FocalPlaneUnit::Millimeter);
        t.exif_image_width = Some(6000);
        t.exif_image_height = Some(4000);
        assert_eq!(crop_from_focal_plane(&t), None);
    }

    #[test]
    fn eq_focal_same_rounds() {
        let e = ExifSummary {
            focal_length: Some(24.2),
            focal_length35: Some(24.0),
            ..Default::default()
        };
        assert!(eq_focal_same(Some(&e)));
        let e2 = ExifSummary {
            focal_length: Some(6.765),
            focal_length35: Some(24.0),
            ..Default::default()
        };
        assert!(!eq_focal_same(Some(&e2)));
    }
}
