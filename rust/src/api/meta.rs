//! 文件头探测、目录扫描、画幅标签、识别码。

use crate::core::{aspect, hash, image_meta, scan};
use anyhow::Result;
use std::path::Path;

/// 扫描目录下的可导入图片：JSON `ScannedImage[]`（按路径字典序）。
/// 根目录读不到时抛错；子目录 / 单个文件读不到时跳过。
pub async fn scan_images(dir: String, recursive: bool) -> Result<String> {
    let found = scan::scan_images(Path::new(&dir), recursive)?;
    Ok(serde_json::to_string(&found)?)
}

/// 单个文件的描述：JSON `ScannedImage`；读不到 / 不是普通文件时返回 `null`。
/// 不按扩展名过滤——拖进来的单张图片可能是任何名字。
pub async fn describe_image(path: String) -> Result<String> {
    Ok(match scan::describe_image(Path::new(&path)) {
        Some(found) => serde_json::to_string(&found)?,
        None => "null".into(),
    })
}

/// 字节流识别格式：`"jpg"` / `"png"` / `null`（只需头部若干字节）
pub fn sniff_format(bytes: Vec<u8>) -> Option<String> {
    image_meta::sniff_image_format(&bytes).map(|f| f.ext().to_string())
}

/// 扩展名是否属于可导入的图片
pub fn is_importable_image(name: String) -> bool {
    image_meta::is_importable_image(&name)
}

/// 画幅标签：常见比例给 `3:2` 这样的简写，其余给 `1.7:1`（横竖都按长短边在前）
#[flutter_rust_bridge::frb(sync)]
pub fn aspect_label(w: f64, h: f64) -> String {
    aspect::aspect_label(w, h)
}

/// 内容的识别码（sha256 前 32 位十六进制），链接库用它判断「同一张图」
pub async fn code_of_bytes(bytes: Vec<u8>) -> String {
    hash::code_of_bytes(&bytes)
}

/// 磁盘文件的识别码
pub async fn code_of_file(path: String) -> Result<String> {
    Ok(hash::code_of_file(Path::new(&path))?)
}
