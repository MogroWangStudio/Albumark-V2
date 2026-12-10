//! EXIF 读取与水印文本里的 EXIF 令牌。

use crate::core::types::ExifSummary;
use crate::core::{exif, tokens};
use anyhow::Result;
use std::path::Path;

/// 读照片的 EXIF 摘要：JSON `ExifSummary`；没有可读元数据时返回 `null`
pub async fn read_exif(path: String) -> Result<String> {
    Ok(match exif::read_exif(Path::new(&path)) {
        Some(summary) => serde_json::to_string(&summary)?,
        None => "null".into(),
    })
}

/// 工作室样张的示例 EXIF（样张没有真实元数据，令牌按示例值解析）
pub fn sample_exif() -> String {
    serde_json::to_string(&tokens::sample_exif()).unwrap_or_else(|_| "null".into())
}

/// 一行式 EXIF 摘要（列表 / 详情里的那行小字）；`null` / 解析失败时返回空串
#[flutter_rust_bridge::frb(sync)]
pub fn exif_summary_line(exif_json: Option<String>) -> String {
    exif::exif_summary_line(parse_exif(exif_json.as_deref()).as_ref())
}

/// 可插入水印文本的令牌：JSON `[{ "key", "label", "sample" }]`
pub fn token_defs() -> String {
    let list: Vec<serde_json::Value> = tokens::TOKENS
        .iter()
        .map(|t| {
            serde_json::json!({ "key": t.key, "label": t.label, "sample": t.sample })
        })
        .collect();
    serde_json::to_string(&list).unwrap_or_else(|_| "[]".into())
}

/// 把文本里的令牌换成实际值。已知令牌缺数据时整段留空，未知令牌保留原文。
#[flutter_rust_bridge::frb(sync)]
pub fn resolve_tokens(
    text: String,
    exif_json: Option<String>,
    file_name: Option<String>,
) -> String {
    tokens::resolve_tokens(
        &text,
        parse_exif(exif_json.as_deref()).as_ref(),
        file_name.as_deref(),
    )
}

/// 内容用到、但当前照片解析不出值的令牌：JSON `[{ "key", "label", "sample" }]`
#[flutter_rust_bridge::frb(sync)]
pub fn missing_tokens(
    text: String,
    exif_json: Option<String>,
    file_name: Option<String>,
) -> String {
    let list: Vec<serde_json::Value> = tokens::missing_tokens(
        &text,
        parse_exif(exif_json.as_deref()).as_ref(),
        file_name.as_deref(),
    )
    .iter()
    .map(|t| serde_json::json!({ "key": t.key, "label": t.label, "sample": t.sample }))
    .collect();
    serde_json::to_string(&list).unwrap_or_else(|_| "[]".into())
}

/// 内容用到等效焦距令牌时的说明：`"same"`（与物理焦距相同）、`"unknown"`
/// （画幅判断不出）、`""`（不需要说明）
#[flutter_rust_bridge::frb(sync)]
pub fn eq_focal_note(text: String, exif_json: Option<String>) -> String {
    tokens::eq_focal_note(&text, parse_exif(exif_json.as_deref()).as_ref()).to_string()
}

/// `null` / 空串 / 解析失败一律当作「没有 EXIF」——界面传什么都不该炸
fn parse_exif(json: Option<&str>) -> Option<ExifSummary> {
    let text = json?.trim();
    if text.is_empty() || text == "null" {
        return None;
    }
    serde_json::from_str(text).ok()
}
