//! 水印文本里的 EXIF 令牌：导出时按每张照片的实际信息替换。
//!
//! 已知令牌缺数据时整段留空——界面早就这么承诺了（「对应令牌会留空」
//! 「画幅判断不出时留空」），未知令牌保留原文以便发现拼写问题。

use crate::core::crop_factor::{eq_focal_same, focal_text};
use crate::core::exif::format_shutter;
use crate::core::types::ExifSummary;
use regex::Regex;
use std::sync::OnceLock;

pub struct TokenDef {
    pub key: &'static str,
    pub label: &'static str,
    pub sample: &'static str,
}

/// 可插入水印文本的 EXIF 令牌
pub const TOKENS: &[TokenDef] = &[
    TokenDef {
        key: "Model",
        label: "机型",
        sample: "iPhone 17 Pro",
    },
    TokenDef {
        key: "Lens",
        label: "镜头",
        sample: "6.765mm f/1.6",
    },
    TokenDef {
        key: "Aperture",
        label: "光圈",
        sample: "f/1.6",
    },
    TokenDef {
        key: "Shutter",
        label: "快门",
        sample: "1/120s",
    },
    TokenDef {
        key: "ISO",
        label: "感光度",
        sample: "ISO 100",
    },
    TokenDef {
        key: "FocalLength",
        label: "焦距",
        sample: "7mm",
    },
    TokenDef {
        key: "FocalLength35",
        label: "等效焦距",
        sample: "24mm",
    },
    TokenDef {
        key: "DateTime",
        label: "拍摄日期",
        sample: "2026-09-18 10:24",
    },
    TokenDef {
        key: "Artist",
        label: "作者",
        sample: "MogroWang",
    },
    TokenDef {
        key: "FileName",
        label: "文件名",
        sample: "DSC01234",
    },
];

fn js_round(v: f64) -> f64 {
    (v + 0.5).floor()
}

fn round1(n: f64) -> String {
    let v = js_round(n * 10.0) / 10.0;
    if v == v.trunc() {
        format!("{}", v as i64)
    } else {
        format!("{v:.1}")
    }
}

fn resolve_token(key: &str, exif: Option<&ExifSummary>, file_name: Option<&str>) -> Option<String> {
    let e = exif;
    match key {
        "Model" => e?.model.clone(),
        "Make" => e?.make.clone(),
        "Lens" => e?.lens.clone(),
        "Aperture" => Some(format!("f/{}", round1(e?.f_number?))),
        "Shutter" => Some(format_shutter(e?.exposure_time?)),
        "ISO" => Some(format!("ISO {}", e?.iso?)),
        "FocalLength" => Some(focal_text(e?.focal_length?)),
        "FocalLength35" => Some(focal_text(e?.focal_length35?)),
        "DateTime" => e?.date_time.clone(),
        "Artist" => e?.artist.clone(),
        "FileName" => file_name.map(|s| s.to_string()),
        _ => None,
    }
}

/// 能解析的令牌名（含没列进 TOKENS 的 `Make`）
fn is_known_token(key: &str) -> bool {
    key == "Make" || TOKENS.iter().any(|t| t.key == key)
}

/// 令牌占位符：`{` + ASCII 单词字符 + `}`（与 JS 的 `\{(\w+)\}` 一致）
fn token_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"\{([A-Za-z0-9_]+)\}").expect("令牌正则必须能编译"))
}

/// 已知令牌缺失信息时替换为空串，未知令牌保留原文
pub fn resolve_tokens(text: &str, exif: Option<&ExifSummary>, file_name: Option<&str>) -> String {
    token_re()
        .replace_all(text, |caps: &regex::Captures| {
            let key = &caps[1];
            if !is_known_token(key) {
                return caps[0].to_string();
            }
            resolve_token(key, exif, file_name).unwrap_or_default()
        })
        .into_owned()
}

/// 工作室样张的示例 EXIF：样张没有真实元数据，令牌按示例值解析，
/// 让模板预览呈现接近成品的观感（各值与 TOKENS 的 sample 一致）。
/// 焦距按 iPhone 的真实写法：物理 6.765mm，35mm 等效 24mm——
/// 「焦距」与「等效焦距」两个令牌在样张上就能看出区别。
pub fn sample_exif() -> ExifSummary {
    ExifSummary {
        make: Some("Apple".into()),
        model: Some("iPhone 17 Pro".into()),
        lens: Some("6.765mm f/1.6".into()),
        f_number: Some(1.6),
        exposure_time: Some(1.0 / 120.0),
        iso: Some(100),
        focal_length: Some(6.765),
        focal_length35: Some(24.0),
        date_time: Some("2026-09-18 10:24".into()),
        artist: Some("MogroWang".into()),
    }
}

/// 内容用到等效焦距令牌时的说明：与物理焦距相同（same）、或画幅无法判断
/// （unknown）；不需要说明时返回空串
pub fn eq_focal_note(text: &str, exif: Option<&ExifSummary>) -> &'static str {
    if !text.contains("{FocalLength35}") {
        return "";
    }
    if eq_focal_same(exif) {
        return "same";
    }
    if let Some(e) = exif {
        if e.focal_length.is_some() && e.focal_length35.is_none() {
            return "unknown";
        }
    }
    ""
}

/// 找出内容中用到、但当前照片解析不出值的令牌（用于常驻缺失警告）
pub fn missing_tokens(
    text: &str,
    exif: Option<&ExifSummary>,
    file_name: Option<&str>,
) -> Vec<&'static TokenDef> {
    let mut keys: Vec<&str> = Vec::new();
    for caps in token_re().captures_iter(text) {
        let k = caps.get(1).map(|m| m.as_str()).unwrap_or("");
        if !keys.contains(&k) {
            keys.push(k);
        }
    }
    TOKENS
        .iter()
        .filter(|t| keys.contains(&t.key) && resolve_token(t.key, exif, file_name).is_none())
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resolves_all_tokens() {
        let e = sample_exif();
        let out = resolve_tokens(
            "{Model} {Aperture} {Shutter} {ISO} {FocalLength} {FocalLength35} {DateTime}",
            Some(&e),
            None,
        );
        assert_eq!(
            out,
            "iPhone 17 Pro f/1.6 1/120s ISO 100 7mm 24mm 2026-09-18 10:24"
        );
    }

    #[test]
    fn missing_known_token_becomes_empty() {
        let out = resolve_tokens("a{ISO}b", None, None);
        assert_eq!(out, "ab");
    }

    #[test]
    fn unknown_token_is_kept() {
        let out = resolve_tokens("{Bogus}", None, None);
        assert_eq!(out, "{Bogus}");
    }

    #[test]
    fn file_name_token() {
        let out = resolve_tokens("{FileName}", None, Some("DSC01234"));
        assert_eq!(out, "DSC01234");
    }

    #[test]
    fn eq_focal_note_states() {
        let e = sample_exif();
        assert_eq!(eq_focal_note("{FocalLength35}", Some(&e)), "");
        assert_eq!(eq_focal_note("{FocalLength}", Some(&e)), "");
        let same = ExifSummary {
            focal_length: Some(24.0),
            focal_length35: Some(24.0),
            ..Default::default()
        };
        assert_eq!(eq_focal_note("{FocalLength35}", Some(&same)), "same");
        let unknown = ExifSummary {
            focal_length: Some(50.0),
            focal_length35: None,
            ..Default::default()
        };
        assert_eq!(eq_focal_note("{FocalLength35}", Some(&unknown)), "unknown");
    }

    #[test]
    fn missing_tokens_lists_only_used_and_unresolvable() {
        let e = ExifSummary {
            model: Some("X".into()),
            ..Default::default()
        };
        let miss = missing_tokens("{Model} {ISO} {Lens}", Some(&e), None);
        let keys: Vec<&str> = miss.iter().map(|t| t.key).collect();
        assert_eq!(keys, vec!["Lens", "ISO"]);
    }
}
