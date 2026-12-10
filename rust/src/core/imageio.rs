//! 图片解码：按 EXIF 方向转正，输出直通（非预乘）RGBA8。
//!
//! V1 的每个解码点都用 `createImageBitmap(blob, { imageOrientation: 'from-image' })`，
//! 拿到的位图已经是显示方向；`image` crate 的解码器不做这一步，所以这里补上。
//! 之后所有几何（裁剪、水印单位、包围盒）都作用在显示尺寸上。

use crate::core::image_meta;
use image::imageops::{flip_horizontal, flip_vertical, rotate180, rotate270, rotate90};
use image::RgbaImage;
use std::path::Path;

/// 解码后的一张图：直通 RGBA8，已按 EXIF 方向转正
#[derive(Debug, Clone)]
pub struct SourceImage {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

impl SourceImage {
    pub fn from_rgba(img: RgbaImage) -> SourceImage {
        let (width, height) = img.dimensions();
        SourceImage {
            width,
            height,
            rgba: img.into_raw(),
        }
    }

    pub fn to_pixmap(&self) -> Option<tiny_skia::Pixmap> {
        crate::core::canvas::pixmap_from_rgba8(self.width, self.height, &self.rgba)
    }

    /// 交出像素缓冲（零拷贝）：整图直出时合成阶段直接沿用这份数据
    pub fn into_rgba(self) -> RgbaImage {
        RgbaImage::from_raw(self.width, self.height, self.rgba)
            .unwrap_or_else(|| RgbaImage::new(self.width, self.height))
    }
}

/// 按 EXIF Orientation（1-8）把传感器原始方向转成显示方向
pub fn apply_orientation(img: RgbaImage, orientation: u16) -> RgbaImage {
    match orientation {
        2 => flip_horizontal(&img),
        3 => rotate180(&img),
        4 => flip_vertical(&img),
        5 => transpose(&img),
        6 => rotate90(&img),
        7 => transverse(&img),
        8 => rotate270(&img),
        _ => img,
    }
}

/// 沿主对角线镜像：`(x, y) → (y, x)`
fn transpose(img: &RgbaImage) -> RgbaImage {
    let (w, h) = img.dimensions();
    let src = img.as_raw();
    let mut out = vec![0u8; src.len()];
    for y in 0..h {
        for x in 0..w {
            let s = ((y * w + x) * 4) as usize;
            let d = ((x * h + y) * 4) as usize;
            out[d..d + 4].copy_from_slice(&src[s..s + 4]);
        }
    }
    RgbaImage::from_raw(h, w, out).unwrap_or_else(|| img.clone())
}

/// 沿副对角线镜像：`(x, y) → (h-1-y, w-1-x)`
fn transverse(img: &RgbaImage) -> RgbaImage {
    let (w, h) = img.dimensions();
    let src = img.as_raw();
    let mut out = vec![0u8; src.len()];
    for y in 0..h {
        for x in 0..w {
            let s = ((y * w + x) * 4) as usize;
            let dx = h - 1 - y;
            let dy = w - 1 - x;
            let d = ((dy * h + dx) * 4) as usize;
            out[d..d + 4].copy_from_slice(&src[s..s + 4]);
        }
    }
    RgbaImage::from_raw(h, w, out).unwrap_or_else(|| img.clone())
}

/// 解码内存字节（格式由魔数判定），并按给定方向转正
pub fn decode_bytes(bytes: &[u8], orientation: u16) -> Option<SourceImage> {
    let img = image::load_from_memory(bytes).ok()?.to_rgba8();
    Some(SourceImage::from_rgba(apply_orientation(img, orientation)))
}

/// 解码磁盘文件：方向取自文件头（PNG / 无 EXIF 为 1）
pub fn decode_file(path: &Path) -> Option<SourceImage> {
    let orientation = image_meta::orientation_of_file(path);
    let img = image::open(path).ok()?.to_rgba8();
    Some(SourceImage::from_rgba(apply_orientation(img, orientation)))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 4×2 的测试图：每个像素编码成自己的坐标，方便校验搬运方向
    fn sample() -> RgbaImage {
        let mut img = RgbaImage::new(4, 2);
        for y in 0..2 {
            for x in 0..4 {
                img.put_pixel(x, y, image::Rgba([x as u8 * 10, y as u8 * 100, 7, 255]));
            }
        }
        img
    }

    fn at(img: &RgbaImage, x: u32, y: u32) -> [u8; 4] {
        img.get_pixel(x, y).0
    }

    #[test]
    fn orientation_1_is_identity() {
        let img = apply_orientation(sample(), 1);
        assert_eq!(img.dimensions(), (4, 2));
        assert_eq!(at(&img, 3, 1), [30, 100, 7, 255]);
    }

    #[test]
    fn orientation_2_mirrors_horizontally() {
        let img = apply_orientation(sample(), 2);
        assert_eq!(img.dimensions(), (4, 2));
        assert_eq!(at(&img, 0, 0), [30, 0, 7, 255]);
        assert_eq!(at(&img, 3, 1), [0, 100, 7, 255]);
    }

    #[test]
    fn orientation_4_mirrors_vertically() {
        let img = apply_orientation(sample(), 4);
        assert_eq!(at(&img, 0, 0), [0, 100, 7, 255]);
        assert_eq!(at(&img, 3, 1), [30, 0, 7, 255]);
    }

    #[test]
    fn orientation_3_rotates_180() {
        let img = apply_orientation(sample(), 3);
        assert_eq!(at(&img, 0, 0), [30, 100, 7, 255]);
        assert_eq!(at(&img, 3, 1), [0, 0, 7, 255]);
    }

    #[test]
    fn orientation_6_rotates_90_clockwise() {
        let img = apply_orientation(sample(), 6);
        // 4×2 → 2×4；原左上角 (0,0) 落到右上角
        assert_eq!(img.dimensions(), (2, 4));
        assert_eq!(at(&img, 1, 0), [0, 0, 7, 255]);
        assert_eq!(at(&img, 0, 3), [30, 100, 7, 255]);
    }

    #[test]
    fn orientation_8_rotates_270_clockwise() {
        let img = apply_orientation(sample(), 8);
        assert_eq!(img.dimensions(), (2, 4));
        assert_eq!(at(&img, 0, 3), [0, 0, 7, 255]);
        assert_eq!(at(&img, 1, 0), [30, 100, 7, 255]);
    }

    #[test]
    fn orientation_5_transposes() {
        let img = apply_orientation(sample(), 5);
        assert_eq!(img.dimensions(), (2, 4));
        // (x, y) → (y, x)
        assert_eq!(at(&img, 0, 3), [30, 0, 7, 255]);
        assert_eq!(at(&img, 1, 0), [0, 100, 7, 255]);
    }

    #[test]
    fn orientation_7_transverses() {
        let img = apply_orientation(sample(), 7);
        assert_eq!(img.dimensions(), (2, 4));
        // (x, y) → (h-1-y, w-1-x)
        assert_eq!(at(&img, 1, 3), [0, 0, 7, 255]);
        assert_eq!(at(&img, 0, 0), [30, 100, 7, 255]);
    }

    #[test]
    fn unknown_orientation_is_identity() {
        let img = apply_orientation(sample(), 0);
        assert_eq!(img.dimensions(), (4, 2));
        let img = apply_orientation(sample(), 9);
        assert_eq!(img.dimensions(), (4, 2));
    }

    #[test]
    fn decode_bytes_rejects_garbage() {
        assert!(decode_bytes(b"not an image", 1).is_none());
    }

    #[test]
    fn decode_png_roundtrip() {
        let mut img = RgbaImage::new(3, 2);
        img.put_pixel(1, 1, image::Rgba([1, 2, 3, 255]));
        let mut bytes = Vec::new();
        image::DynamicImage::ImageRgba8(img)
            .write_to(
                &mut std::io::Cursor::new(&mut bytes),
                image::ImageFormat::Png,
            )
            .unwrap();
        let src = decode_bytes(&bytes, 1).unwrap();
        assert_eq!((src.width, src.height), (3, 2));
        let i = (1 * 3 + 1) * 4;
        assert_eq!(&src.rgba[i..i + 4], &[1, 2, 3, 255]);
    }
}
