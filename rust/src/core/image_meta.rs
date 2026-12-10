//! 图片格式判定与头部尺寸解析。
//!
//! 格式以**文件头魔数**为准，扩展名只作兜底——扩展名与内容不一致的文件
//! （改名、导出器写错后缀）如果只按名字判断，落盘后缀会与真实编码不符，
//! 之后解码、缩略图有损编码、导出都会走错分支。
//!
//! 尺寸只扫文件头：SOF 里的宽高是传感器原始方向，竖拍照片靠 EXIF
//! Orientation（5–8）旋转 90° 显示——不换算的话，所有按宽高推比例的几何
//! （裁剪内接框、按需解码的目标尺寸）都会错位。

use image::ImageReader;
use serde::{Deserialize, Serialize};
use std::fs::File;
use std::io::{self, Read};
use std::path::Path;

/// 导入 / 缩略图阶段读取的文件头长度（与 V1 的 `IMAGE_HEAD_BYTES` 一致）
pub const IMAGE_HEAD_BYTES: usize = 262_144;

/// 项目只接受 JPG / PNG 两种源文件
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ImageFormat {
    Jpg,
    Png,
}

impl ImageFormat {
    /// Blob 的 MIME：解码器按它选分支，PNG 必须给 image/png 才能保住 alpha
    pub fn mime(self) -> &'static str {
        match self {
            ImageFormat::Jpg => "image/jpeg",
            ImageFormat::Png => "image/png",
        }
    }

    /// 项目 `images/` 内的落盘后缀（与真实编码一致）
    pub fn ext(self) -> &'static str {
        match self {
            ImageFormat::Jpg => "jpg",
            ImageFormat::Png => "png",
        }
    }
}

/// 显示方向（EXIF Orientation 应用后）的像素尺寸
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct ImageSize {
    pub w: u32,
    pub h: u32,
}

const PNG_SIGNATURE: [u8; 8] = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];

/// 从字节流识别格式（只需头部若干字节）；认不出返回 `None`
pub fn sniff_image_format(bytes: &[u8]) -> Option<ImageFormat> {
    // JPEG：SOI 标记 FF D8 后紧跟一个标记 FF（3 字节即可定性）
    if bytes.len() >= 3 && bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff {
        return Some(ImageFormat::Jpg);
    }
    if bytes.len() >= 8 && bytes[..8] == PNG_SIGNATURE {
        return Some(ImageFormat::Png);
    }
    None
}

/// 按扩展名判定（拿不到字节时的兜底）
pub fn format_of_name(name: &str) -> Option<ImageFormat> {
    let lower = name.to_lowercase();
    if lower.ends_with(".jpg") || lower.ends_with(".jpeg") {
        Some(ImageFormat::Jpg)
    } else if lower.ends_with(".png") {
        Some(ImageFormat::Png)
    } else {
        None
    }
}

/// 是否为可导入的图片文件名：导入前先过滤，杂项文件不应计入待导入张数
pub fn is_importable_image(name: &str) -> bool {
    format_of_name(name).is_some()
}

/// 字节优先、名字兜底的最终判定
pub fn resolve_image_format(bytes: &[u8], name: &str) -> Option<ImageFormat> {
    sniff_image_format(bytes).or_else(|| format_of_name(name))
}

fn u16_at(bytes: &[u8], at: usize, little: bool) -> Option<u16> {
    let b = bytes.get(at..at + 2)?;
    Some(if little {
        u16::from_le_bytes([b[0], b[1]])
    } else {
        u16::from_be_bytes([b[0], b[1]])
    })
}

fn u32_at(bytes: &[u8], at: usize, little: bool) -> Option<u32> {
    let b = bytes.get(at..at + 4)?;
    Some(if little {
        u32::from_le_bytes([b[0], b[1], b[2], b[3]])
    } else {
        u32::from_be_bytes([b[0], b[1], b[2], b[3]])
    })
}

/// 读 APP1 内 TIFF 结构的 IFD0 Orientation（0x0112）；解析失败按 1（正常）处理
fn exif_orientation(bytes: &[u8], tiff: usize) -> u16 {
    let Some(bo) = u16_at(bytes, tiff, false) else {
        return 1;
    };
    let little = bo == 0x4949;
    if !little && bo != 0x4d4d {
        return 1;
    }
    if u16_at(bytes, tiff + 2, little) != Some(42) {
        return 1;
    }
    let Some(rel) = u32_at(bytes, tiff + 4, little) else {
        return 1;
    };
    let ifd0 = tiff + rel as usize;
    let Some(n) = u16_at(bytes, ifd0, little) else {
        return 1;
    };
    for e in 0..n as usize {
        let off = ifd0 + 2 + e * 12;
        if off + 12 > bytes.len() {
            return 1;
        }
        if u16_at(bytes, off, little) == Some(0x0112) {
            return u16_at(bytes, off + 8, little)
                .filter(|v| *v != 0)
                .unwrap_or(1);
        }
    }
    1
}

/// 从 JPEG 字节流（通常传入文件头部若干 KB 即可）解析显示尺寸；解析不出返回 `None`
pub fn jpeg_size(bytes: &[u8]) -> Option<ImageSize> {
    if bytes.len() < 4 || bytes[0] != 0xff || bytes[1] != 0xd8 {
        return None;
    }
    let mut orientation = 1u16;
    let mut i = 2usize;
    while i + 4 < bytes.len() {
        // 标记码前允许若干填充 0xFF
        if bytes[i] != 0xff {
            return None;
        }
        while i < bytes.len() && bytes[i] == 0xff {
            i += 1;
        }
        let marker = *bytes.get(i)?;
        i += 1;
        // 独立标记（SOI/EOI/RSTn/TEM）：后随段长度
        if marker == 0x01 || (0xd0..=0xd9).contains(&marker) {
            continue;
        }
        if i + 2 > bytes.len() {
            return None;
        }
        let len = ((bytes[i] as usize) << 8) | bytes[i + 1] as usize;
        // EXIF 方向：第一个以 "Exif" 开头的 APP1 段（缩略图等嵌套 JPEG 在段内，扫段逻辑不会误入）
        if marker == 0xe1 && orientation == 1 && i + 8 < bytes.len() {
            if bytes[i + 2] == 0x45
                && bytes[i + 3] == 0x78
                && bytes[i + 4] == 0x69
                && bytes[i + 5] == 0x66
            {
                orientation = exif_orientation(bytes, i + 8);
            }
        }
        // SOF0–SOF15（跳过 DHT/JPG/DAC）：段内为 精度(1) 高(2) 宽(2) …
        if (0xc0..=0xcf).contains(&marker) && marker != 0xc4 && marker != 0xc8 && marker != 0xcc {
            if i + 7 > bytes.len() {
                return None;
            }
            let h = ((bytes[i + 3] as u32) << 8) | bytes[i + 4] as u32;
            let w = ((bytes[i + 5] as u32) << 8) | bytes[i + 6] as u32;
            if w == 0 || h == 0 {
                return None;
            }
            // Orientation 5–8 表示显示时旋转 90°：宽高互换
            return Some(if (5..=8).contains(&orientation) {
                ImageSize { w: h, h: w }
            } else {
                ImageSize { w, h }
            });
        }
        // 到扫描数据仍未见到 SOF：结构异常
        if marker == 0xda {
            return None;
        }
        i += len;
    }
    None
}

/// 从 PNG 字节流（头部即可）解析 IHDR 尺寸；解析不出返回 `None`。
/// PNG 无方向元数据，IHDR 宽高即显示尺寸。
pub fn png_size(bytes: &[u8]) -> Option<ImageSize> {
    // 签名 8 字节 + 块头 8 字节 + IHDR 里的宽高 8 字节 = 24 字节
    if bytes.len() < 24 || bytes[..8] != PNG_SIGNATURE {
        return None;
    }
    // 第一个块必须是 IHDR：长度 13 + 类型 'IHDR'
    if u32_at(bytes, 8, false) != Some(13) || &bytes[12..16] != b"IHDR" {
        return None;
    }
    let w = u32_at(bytes, 16, false)?;
    let h = u32_at(bytes, 20, false)?;
    if w == 0 || h == 0 {
        return None;
    }
    Some(ImageSize { w, h })
}

/// 文件头里的显示尺寸：JPEG 优先，其次 PNG
pub fn dimensions_from_head(bytes: &[u8]) -> Option<ImageSize> {
    jpeg_size(bytes).or_else(|| png_size(bytes))
}

/// 读文件头部最多 `max` 字节
pub fn read_head(path: &Path, max: usize) -> io::Result<Vec<u8>> {
    let mut buf = Vec::new();
    File::open(path)?.take(max as u64).read_to_end(&mut buf)?;
    Ok(buf)
}

/// 文件的 EXIF 方向（1-8）；PNG / 无 EXIF / 解析不出为 1
pub fn orientation_of_file(path: &Path) -> u16 {
    read_head(path, IMAGE_HEAD_BYTES)
        .map(|head| jpeg_orientation(&head))
        .unwrap_or(1)
}

/// 文件的显示尺寸：先读 256 KB 头部解析，两个头部解析都失败才整图解码。
/// 解码器给的是传感器原始方向，所以仍要按头部里的 EXIF 方向补一次换算。
pub fn dimensions_of_file(path: &Path) -> Option<ImageSize> {
    let head = read_head(path, IMAGE_HEAD_BYTES).ok()?;
    if let Some(size) = dimensions_from_head(&head) {
        return Some(size);
    }
    let (w, h) = ImageReader::open(path)
        .ok()?
        .with_guessed_format()
        .ok()?
        .into_dimensions()
        .ok()?;
    Some(if (5..=8).contains(&jpeg_orientation(&head)) {
        ImageSize { w: h, h: w }
    } else {
        ImageSize { w, h }
    })
}

/// JPEG 头部里第一个 Exif APP1 段的 IFD0 Orientation（没有 / 解析不出为 1）
pub fn jpeg_orientation(bytes: &[u8]) -> u16 {
    if bytes.len() < 4 || bytes[0] != 0xff || bytes[1] != 0xd8 {
        return 1;
    }
    let mut i = 2usize;
    while i + 4 < bytes.len() {
        if bytes[i] != 0xff {
            return 1;
        }
        while i < bytes.len() && bytes[i] == 0xff {
            i += 1;
        }
        let Some(&marker) = bytes.get(i) else {
            return 1;
        };
        i += 1;
        if marker == 0x01 || (0xd0..=0xd9).contains(&marker) {
            continue;
        }
        if i + 2 > bytes.len() {
            return 1;
        }
        let len = ((bytes[i] as usize) << 8) | bytes[i + 1] as usize;
        if marker == 0xe1 && i + 8 < bytes.len() && bytes[i + 2] == 0x45 && bytes[i + 3] == 0x78 {
            return exif_orientation(bytes, i + 8);
        }
        if marker == 0xda {
            return 1;
        }
        i += len;
    }
    1
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 最小 JPEG：SOI + 可选 Exif APP1 + SOF0 + EOI
    fn jpeg(sof_w: u16, sof_h: u16, orientation: Option<(bool, u16)>) -> Vec<u8> {
        let mut b = vec![0xff, 0xd8];
        if let Some((little, value)) = orientation {
            let tiff = exif_tiff(little, value);
            // 段长度含长度字段本身（2）+ "Exif\0\0"（6）+ TIFF
            let len = (tiff.len() + 8) as u16;
            b.extend_from_slice(&[0xff, 0xe1]);
            b.extend_from_slice(&len.to_be_bytes());
            b.extend_from_slice(b"Exif\0\0");
            b.extend_from_slice(&tiff);
        }
        b.extend_from_slice(&[0xff, 0xc0, 0x00, 0x11, 0x08]);
        b.extend_from_slice(&sof_h.to_be_bytes());
        b.extend_from_slice(&sof_w.to_be_bytes());
        b.extend_from_slice(&[0x03, 0xff, 0xd9]);
        b
    }

    /// 只含 Orientation 一个条目的 IFD0（小端 / 大端由 `little` 决定）
    fn exif_tiff(little: bool, value: u16) -> Vec<u8> {
        let mut t = Vec::new();
        let u16b = |v: u16, out: &mut Vec<u8>| {
            if little {
                out.extend_from_slice(&v.to_le_bytes())
            } else {
                out.extend_from_slice(&v.to_be_bytes())
            }
        };
        let u32b = |v: u32, out: &mut Vec<u8>| {
            if little {
                out.extend_from_slice(&v.to_le_bytes())
            } else {
                out.extend_from_slice(&v.to_be_bytes())
            }
        };
        u16b(if little { 0x4949 } else { 0x4d4d }, &mut t);
        u16b(42, &mut t);
        u32b(8, &mut t);
        u16b(1, &mut t);
        u16b(0x0112, &mut t);
        u16b(3, &mut t);
        u32b(1, &mut t);
        u16b(value, &mut t);
        u16b(0, &mut t);
        u32b(0, &mut t);
        t
    }

    fn png(w: u32, h: u32) -> Vec<u8> {
        let mut b = PNG_SIGNATURE.to_vec();
        b.extend_from_slice(&13u32.to_be_bytes());
        b.extend_from_slice(b"IHDR");
        b.extend_from_slice(&w.to_be_bytes());
        b.extend_from_slice(&h.to_be_bytes());
        b.extend_from_slice(&[8, 6, 0, 0, 0]);
        b
    }

    #[test]
    fn sniff_prefers_magic() {
        assert_eq!(
            sniff_image_format(&[0xff, 0xd8, 0xff]),
            Some(ImageFormat::Jpg)
        );
        assert_eq!(sniff_image_format(&[0xff, 0xd8, 0x00]), None);
        assert_eq!(sniff_image_format(&png(1, 1)), Some(ImageFormat::Png));
        // 8 字节签名必须全对
        assert_eq!(
            sniff_image_format(&[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x00]),
            None
        );
        assert_eq!(sniff_image_format(b"GIF89a"), None);
        assert_eq!(sniff_image_format(&[]), None);
    }

    #[test]
    fn extension_fallback() {
        assert_eq!(format_of_name("a.JPG"), Some(ImageFormat::Jpg));
        assert_eq!(format_of_name("a.jpeg"), Some(ImageFormat::Jpg));
        assert_eq!(format_of_name("a.png"), Some(ImageFormat::Png));
        assert_eq!(format_of_name("a.webp"), None);
        assert_eq!(format_of_name("a.png.txt"), None);
        assert!(is_importable_image("照片.JPEG"));
        assert!(!is_importable_image("notes.txt"));
        // 魔数压过扩展名
        assert_eq!(
            resolve_image_format(&png(2, 2), "a.jpg"),
            Some(ImageFormat::Png)
        );
        assert_eq!(
            resolve_image_format(b"nope", "a.jpg"),
            Some(ImageFormat::Jpg)
        );
        assert_eq!(resolve_image_format(b"nope", "a.gif"), None);
    }

    #[test]
    fn mime_and_ext() {
        assert_eq!(ImageFormat::Jpg.mime(), "image/jpeg");
        assert_eq!(ImageFormat::Png.mime(), "image/png");
        assert_eq!(ImageFormat::Jpg.ext(), "jpg");
        assert_eq!(ImageFormat::Png.ext(), "png");
    }

    #[test]
    fn jpeg_size_reads_sof() {
        let b = jpeg(4000, 3000, None);
        assert_eq!(jpeg_size(&b), Some(ImageSize { w: 4000, h: 3000 }));
    }

    #[test]
    fn jpeg_size_swaps_on_orientation_5_to_8() {
        for value in 5..=8u16 {
            for little in [true, false] {
                let b = jpeg(4000, 3000, Some((little, value)));
                assert_eq!(jpeg_size(&b), Some(ImageSize { w: 3000, h: 4000 }));
            }
        }
        for value in [1u16, 2, 3, 4] {
            let b = jpeg(4000, 3000, Some((true, value)));
            assert_eq!(jpeg_size(&b), Some(ImageSize { w: 4000, h: 3000 }));
        }
    }

    #[test]
    fn jpeg_size_rejects_bad_input() {
        assert_eq!(jpeg_size(b""), None);
        assert_eq!(jpeg_size(&[0xff, 0xd8]), None);
        assert_eq!(jpeg_size(&[0xff, 0xd8, 0xff, 0xd9]), None);
        // 头部被截断在 SOF 之前：宁可返回 None 也不猜
        let mut truncated = jpeg(100, 100, None);
        truncated.truncate(4);
        assert_eq!(jpeg_size(&truncated), None);
        // SOF 里宽高为 0
        assert_eq!(jpeg_size(&jpeg(0, 100, None)), None);
    }

    #[test]
    fn png_size_reads_ihdr() {
        assert_eq!(
            png_size(&png(1920, 1080)),
            Some(ImageSize { w: 1920, h: 1080 })
        );
        assert_eq!(png_size(&png(1, 1)[..20]), None);
        let mut bad = png(10, 10);
        bad[12] = b'X';
        assert_eq!(png_size(&bad), None);
    }

    #[test]
    fn head_dispatch() {
        assert_eq!(
            dimensions_from_head(&jpeg(10, 20, None)),
            Some(ImageSize { w: 10, h: 20 })
        );
        assert_eq!(
            dimensions_from_head(&png(10, 20)),
            Some(ImageSize { w: 10, h: 20 })
        );
        assert_eq!(dimensions_from_head(b"not an image"), None);
    }

    #[test]
    fn file_dimensions_from_head() {
        let mut path = std::env::temp_dir();
        path.push(format!("albumark-meta-{}.jpg", std::process::id()));
        std::fs::write(&path, jpeg(4000, 3000, Some((true, 6)))).unwrap();
        assert_eq!(
            dimensions_of_file(&path),
            Some(ImageSize { w: 3000, h: 4000 })
        );
        std::fs::remove_file(&path).unwrap();
    }
}
