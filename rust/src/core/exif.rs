//! EXIF 读取与文本格式化。
//!
//! 读取结果与 V1 的 `ExifSummary` 字段一一对应；缺失字段一律不写（`None`），
//! 水印令牌遇到缺项时整段留空（见 core/tokens.rs）。

use crate::core::crop_factor::{equivalent_focal_length, FocalPlaneTags, FocalPlaneUnit};
use crate::core::types::ExifSummary;
use exif::{Exif, In, Tag, Value};
use std::fs::File;
use std::io::BufReader;
use std::path::Path;

/// 全部按 `In::PRIMARY` 查：kamadak-exif 把 Exif 子 IFD 的字段挂在与 IFD0 相同的
/// 编号下（`Tag` 自带 Context，足以区分 TIFF / Exif 标签），IFD1 才是 THUMBNAIL。
const IFD: In = In::PRIMARY;

fn js_round(v: f64) -> f64 {
    (v + 0.5).floor()
}

fn ascii(v: &Value) -> Option<String> {
    let Value::Ascii(parts) = v else { return None };
    let joined: Vec<u8> = parts.iter().flatten().copied().collect();
    let s = String::from_utf8_lossy(&joined).replace('\0', "");
    let t = s.trim();
    if t.is_empty() {
        None
    } else {
        Some(t.to_string())
    }
}

fn rational(v: &Value) -> Option<f64> {
    match v {
        Value::Rational(rs) => {
            let r = rs.first()?;
            if r.denom == 0 {
                return None;
            }
            Some(r.num as f64 / r.denom as f64)
        }
        Value::SRational(rs) => {
            let r = rs.first()?;
            if r.denom == 0 {
                return None;
            }
            Some(r.num as f64 / r.denom as f64)
        }
        Value::Short(vs) => vs.first().map(|v| *v as f64),
        Value::Long(vs) => vs.first().map(|v| *v as f64),
        _ => None,
    }
}

fn uint(v: &Value) -> Option<u32> {
    match v {
        Value::Short(vs) => vs.first().map(|v| *v as u32),
        Value::Long(vs) => vs.first().copied(),
        Value::Byte(vs) => vs.first().map(|v| *v as u32),
        _ => None,
    }
}

fn field_str(e: &Exif, tag: Tag) -> Option<String> {
    ascii(&e.get_field(tag, IFD)?.value)
}

fn field_f64(e: &Exif, tag: Tag) -> Option<f64> {
    rational(&e.get_field(tag, IFD)?.value)
}

fn field_u32(e: &Exif, tag: Tag) -> Option<u32> {
    uint(&e.get_field(tag, IFD)?.value)
}

/// EXIF 日期（`2026:09:18 10:24:33`）→ `2026-09-18 10:24`
pub fn format_exif_date(raw: &str) -> Option<String> {
    let t = raw.trim().replace('\0', "");
    if t.len() < 16 {
        return None;
    }
    let bytes: Vec<char> = t.chars().collect();
    // 形如 YYYY:MM:DD HH:MM…
    let date: String = bytes[..10].iter().collect();
    let time: String = bytes[11..16].iter().collect();
    let date = date.replace(':', "-");
    let ok =
        date.split('-').count() == 3 && date.chars().next().is_some_and(|c| c.is_ascii_digit());
    if ok {
        Some(format!("{date} {time}"))
    } else {
        None
    }
}

/// 快门文本：≥1s 写成 `1.5s`，否则写成 `1/120s`
pub fn format_shutter(t: f64) -> String {
    if t >= 1.0 {
        format!("{}s", js_round(t * 10.0) / 10.0)
    } else {
        format!("1/{}s", js_round(1.0 / t) as i64)
    }
}

/// 摘要一行：机型 · 焦距 光圈 快门 感光度（缺项自动略过）
pub fn exif_summary_line(e: Option<&ExifSummary>) -> String {
    let Some(e) = e else { return String::new() };
    let mut parts: Vec<String> = Vec::new();
    if let Some(model) = e.model.as_ref().filter(|s| !s.is_empty()) {
        parts.push(model.clone());
    }
    let mut shoot: Vec<String> = Vec::new();
    if let Some(f) = e.focal_length {
        shoot.push(format!("{}mm", js_round(f) as i64));
    }
    if let Some(n) = e.f_number {
        shoot.push(format!("f/{}", js_round(n * 10.0) / 10.0));
    }
    if let Some(t) = e.exposure_time {
        shoot.push(format_shutter(t));
    }
    if let Some(iso) = e.iso {
        shoot.push(format!("ISO {iso}"));
    }
    if !shoot.is_empty() {
        parts.push(shoot.join(" "));
    }
    parts.join(" · ")
}

fn summary_from_exif(e: &Exif) -> Option<ExifSummary> {
    let mut s = ExifSummary::default();
    s.make = field_str(e, Tag::Make);
    s.model = field_str(e, Tag::Model);
    s.lens = field_str(e, Tag::LensModel);
    if let Some(v) = field_f64(e, Tag::FNumber).filter(|v| *v > 0.0) {
        s.f_number = Some(v);
    }
    if let Some(v) = field_f64(e, Tag::ExposureTime).filter(|v| *v > 0.0) {
        s.exposure_time = Some(v);
    }
    if let Some(v) = field_u32(e, Tag::PhotographicSensitivity).filter(|v| *v > 0) {
        s.iso = Some(v);
    }
    if let Some(v) = field_f64(e, Tag::FocalLength).filter(|v| *v > 0.0) {
        s.focal_length = Some(v);
    }
    if let Some(raw) = field_str(e, Tag::DateTimeOriginal) {
        s.date_time = format_exif_date(&raw);
    }
    s.artist = field_str(e, Tag::Artist);

    let tags = FocalPlaneTags {
        make: s.make.clone(),
        model: s.model.clone(),
        focal_length_in_35mm_format: field_u32(e, Tag::FocalLengthIn35mmFilm).map(|v| v as f64),
        focal_plane_x_resolution: field_f64(e, Tag::FocalPlaneXResolution),
        focal_plane_y_resolution: field_f64(e, Tag::FocalPlaneYResolution),
        focal_plane_resolution_unit: field_u32(e, Tag::FocalPlaneResolutionUnit)
            .map(|v| FocalPlaneUnit::from_exif(v as u16)),
        exif_image_width: field_u32(e, Tag::PixelXDimension),
        exif_image_height: field_u32(e, Tag::PixelYDimension),
        image_width: field_u32(e, Tag::ImageWidth),
        image_height: field_u32(e, Tag::ImageLength),
    };
    s.focal_length35 = equivalent_focal_length(&tags, s.focal_length);

    let empty = s.make.is_none()
        && s.model.is_none()
        && s.lens.is_none()
        && s.f_number.is_none()
        && s.exposure_time.is_none()
        && s.iso.is_none()
        && s.focal_length.is_none()
        && s.focal_length35.is_none()
        && s.date_time.is_none()
        && s.artist.is_none();
    if empty {
        None
    } else {
        Some(s)
    }
}

/// 读文件 EXIF；读不到（无 EXIF / 格式不支持 / 文件损坏）返回 None
pub fn read_exif(path: &Path) -> Option<ExifSummary> {
    let file = File::open(path).ok()?;
    let mut reader = BufReader::new(file);
    let exif = exif::Reader::new().read_from_container(&mut reader).ok()?;
    summary_from_exif(&exif)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shutter_text() {
        assert_eq!(format_shutter(1.0 / 120.0), "1/120s");
        assert_eq!(format_shutter(2.0), "2s");
        assert_eq!(format_shutter(1.55), "1.6s");
        assert_eq!(format_shutter(0.5), "1/2s");
    }

    #[test]
    fn exif_date_text() {
        assert_eq!(
            format_exif_date("2026:09:18 10:24:33").as_deref(),
            Some("2026-09-18 10:24")
        );
        assert_eq!(
            format_exif_date("2026-09-18 10:24:33").as_deref(),
            Some("2026-09-18 10:24")
        );
        assert_eq!(format_exif_date("garbage"), None);
    }

    #[test]
    fn summary_line_skips_missing() {
        let e = ExifSummary {
            model: Some("iPhone 17 Pro".into()),
            focal_length: Some(6.765),
            f_number: Some(1.6),
            exposure_time: Some(1.0 / 120.0),
            iso: Some(100),
            ..Default::default()
        };
        assert_eq!(
            exif_summary_line(Some(&e)),
            "iPhone 17 Pro · 7mm f/1.6 1/120s ISO 100"
        );
        assert_eq!(exif_summary_line(None), "");
    }
}
