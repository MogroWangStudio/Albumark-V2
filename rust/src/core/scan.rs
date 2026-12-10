//! 导入前的目录扫描：按扩展名收 JPG / PNG，尺寸与格式只读文件头。
//!
//! 与 V1 的导入语义一致：先按扩展名过滤（`isImportableImage`），内容的真实
//! 格式由魔数决定——扩展名写错（例如被改名的 PNG）在结果里以 `format` 字段
//! 体现，调用方据此提示「无法识别」。

use crate::core::image_meta::{self, ImageFormat, IMAGE_HEAD_BYTES};
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

/// 扫描到的一张可导入图片
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ScannedImage {
    /// 绝对路径
    pub path: String,
    /// 原始文件名（含扩展名），重新链接时的匹配键
    pub name: String,
    /// 去掉最后一个扩展名
    pub base_name: String,
    /// 文件字节数
    pub size: u64,
    /// 显示方向（EXIF Orientation 应用后）的宽度；头部解析不出时为 `None`
    pub width: Option<u32>,
    pub height: Option<u32>,
    /// 魔数优先、扩展名兜底的真实格式
    pub format: Option<ImageFormat>,
}

/// 扫描目录下的可导入图片，结果按路径字典序排列。
///
/// 根目录读不到时返回错误；子目录 / 单个文件读不到时跳过——导入列表里少一张
/// 好过整个扫描失败。符号链接一律不跟随：递归扫描下它可能成环。
pub fn scan_images(dir: &Path, recursive: bool) -> io::Result<Vec<ScannedImage>> {
    let mut files = Vec::new();
    collect(dir, recursive, true, &mut files)?;
    let mut out: Vec<ScannedImage> = files.par_iter().filter_map(|p| describe(p)).collect();
    out.sort_by(|a, b| a.path.cmp(&b.path));
    Ok(out)
}

fn collect(dir: &Path, recursive: bool, is_root: bool, out: &mut Vec<PathBuf>) -> io::Result<()> {
    let entries = match fs::read_dir(dir) {
        Ok(entries) => entries,
        Err(e) if is_root => return Err(e),
        // 子目录读不到（权限 / 消失）：跳过，不阻塞整体导入
        Err(_) => return Ok(()),
    };
    for entry in entries.flatten() {
        let Ok(file_type) = entry.file_type() else {
            continue;
        };
        let path = entry.path();
        if file_type.is_dir() {
            if recursive {
                collect(&path, recursive, false, out)?;
            }
        } else if file_type.is_file() {
            let name = entry.file_name();
            if name.to_str().is_some_and(image_meta::is_importable_image) {
                out.push(path);
            }
        }
    }
    Ok(())
}

/// 单个文件的描述（重新链接、拖入单张图片时用；不按扩展名过滤）
pub fn describe_image(path: &Path) -> Option<ScannedImage> {
    describe(path)
}

fn describe(path: &Path) -> Option<ScannedImage> {
    let name = path.file_name()?.to_str()?.to_string();
    let size = fs::metadata(path).ok()?.len();
    let head = image_meta::read_head(path, IMAGE_HEAD_BYTES).ok()?;
    let dims = image_meta::dimensions_from_head(&head);
    Some(ScannedImage {
        path: path.to_string_lossy().into_owned(),
        base_name: strip_ext(&name),
        format: image_meta::resolve_image_format(&head, &name),
        width: dims.map(|d| d.w),
        height: dims.map(|d| d.h),
        size,
        name,
    })
}

/// 去掉最后一个扩展名（`a.b.jpg` → `a.b`；末尾只有一个点时保持原样）
fn strip_ext(name: &str) -> String {
    match name.rfind('.') {
        Some(i) if i + 1 < name.len() => name[..i].to_string(),
        _ => name.to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(tag: &str) -> PathBuf {
        let mut dir = std::env::temp_dir();
        dir.push(format!("albumark-scan-{tag}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn png(w: u32, h: u32) -> Vec<u8> {
        let mut b = vec![0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
        b.extend_from_slice(&13u32.to_be_bytes());
        b.extend_from_slice(b"IHDR");
        b.extend_from_slice(&w.to_be_bytes());
        b.extend_from_slice(&h.to_be_bytes());
        b.extend_from_slice(&[8, 6, 0, 0, 0]);
        b
    }

    #[test]
    fn strip_ext_matches_v1_regex() {
        assert_eq!(strip_ext("a.b.jpg"), "a.b");
        assert_eq!(strip_ext("noext"), "noext");
        assert_eq!(strip_ext("trailing."), "trailing.");
        assert_eq!(strip_ext(".jpg"), "");
    }

    #[test]
    fn scan_filters_and_reads_head() {
        let dir = temp_dir("flat");
        fs::write(dir.join("b.png"), png(20, 10)).unwrap();
        fs::write(dir.join("a.JPG"), b"not really a jpeg").unwrap();
        fs::write(dir.join("notes.txt"), b"hello").unwrap();
        fs::write(dir.join("c.webp"), b"RIFF").unwrap();

        let found = scan_images(&dir, false).unwrap();
        let names: Vec<&str> = found.iter().map(|f| f.name.as_str()).collect();
        assert_eq!(names, vec!["a.JPG", "b.png"]);

        let b = &found[1];
        assert_eq!(b.base_name, "b");
        assert_eq!(b.format, Some(ImageFormat::Png));
        assert_eq!((b.width, b.height), (Some(20), Some(10)));
        assert_eq!(b.size, png(20, 10).len() as u64);

        // 内容认不出时按扩展名兜底，尺寸为空
        let a = &found[0];
        assert_eq!(a.format, Some(ImageFormat::Jpg));
        assert_eq!((a.width, a.height), (None, None));

        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn recursion_is_opt_in() {
        let dir = temp_dir("deep");
        fs::create_dir_all(dir.join("sub/inner")).unwrap();
        fs::write(dir.join("top.png"), png(4, 4)).unwrap();
        fs::write(dir.join("sub/mid.png"), png(4, 4)).unwrap();
        fs::write(dir.join("sub/inner/deep.png"), png(4, 4)).unwrap();

        assert_eq!(scan_images(&dir, false).unwrap().len(), 1);
        assert_eq!(scan_images(&dir, true).unwrap().len(), 3);

        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn missing_root_is_an_error() {
        let mut dir = std::env::temp_dir();
        dir.push(format!("albumark-scan-absent-{}", std::process::id()));
        assert!(scan_images(&dir, true).is_err());
    }
}
