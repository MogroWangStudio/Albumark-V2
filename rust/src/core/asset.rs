//! 水印素材的「可持久化形态」（对应 V1 的 `core/assetData.ts`）。
//!
//! 渲染用原图，入库（模板文件、项目存档）用压缩版：模板要在各设备之间传来
//! 传去，一张 12MP 背景图原样塞进去就是几 MB。背景水印最终要经过大半径
//! 模糊，图片水印在成片里也只占很小一块，1600px 以内的入库图在观感上没有
//! 区别。

use crate::core::canvas::{encode_jpeg, encode_png, resize_premultiplied};

/// 入库体积预算。V1 的口径是 data URL 字符数 480 000（base64 膨胀 4/3），
/// 折算成二进制约 360KB。
pub const STORE_MAX_BYTES: usize = 360_000;

/// 逐级降采样：先小改，不够再明显缩；命中预算即停（长边, JPEG 质量）
pub const STORE_STEPS: &[(u32, u8)] = &[(1600, 86), (1100, 82), (720, 78)];

/// 入库素材：字节 + MIME
#[derive(Debug, Clone, PartialEq)]
pub struct Storable {
    pub bytes: Vec<u8>,
    pub mime: &'static str,
}

/// 透明素材必须留在 PNG：JPEG 会把 alpha 拍成黑块
fn needs_alpha(mime: &str) -> bool {
    matches!(mime, "image/png" | "image/svg+xml" | "image/webp")
}

fn encode_at(
    src: &crate::core::imageio::SourceImage,
    edge: u32,
    quality: u8,
    alpha: bool,
) -> Option<Vec<u8>> {
    let pix = src.to_pixmap()?;
    let long = pix.width().max(pix.height()) as f64;
    let k = (edge as f64 / long.max(1.0)).min(1.0);
    let w = ((pix.width() as f64 * k).round()).max(1.0) as u32;
    let h = ((pix.height() as f64 * k).round()).max(1.0) as u32;
    let scaled = if (w, h) == (pix.width(), pix.height()) {
        pix
    } else {
        resize_premultiplied(&pix, w, h)
    };
    let bytes = if alpha {
        encode_png(&scaled)
    } else {
        encode_jpeg(&scaled, quality)
    };
    if bytes.is_empty() {
        None
    } else {
        Some(bytes)
    }
}

/// 素材 → 可入库形态：够小就原样返回（不重新编码、不损失画质）；超预算则按
/// `STORE_STEPS` 逐级缩小，返回第一份落进预算的结果。全部失败时返回已生成
/// 的最小一份——宁可多占一点空间，也不让素材直接丢掉。
pub fn storable_asset(bytes: &[u8], mime: &str) -> Storable {
    let alpha = needs_alpha(mime);
    let out_mime = if alpha { "image/png" } else { "image/jpeg" };
    if bytes.len() <= STORE_MAX_BYTES {
        return Storable {
            bytes: bytes.to_vec(),
            mime: if alpha { "image/png" } else { "image/jpeg" },
        };
    }
    let Some(src) = crate::core::imageio::decode_bytes(bytes, 1) else {
        // 解不出来就原样带着：调用方自己判断能不能用
        return Storable {
            bytes: bytes.to_vec(),
            mime: if alpha { "image/png" } else { "image/jpeg" },
        };
    };
    let mut smallest: Option<Vec<u8>> = None;
    for (edge, quality) in STORE_STEPS {
        let Some(out) = encode_at(&src, *edge, *quality, alpha) else {
            continue;
        };
        if out.len() <= STORE_MAX_BYTES {
            return Storable {
                bytes: out,
                mime: out_mime,
            };
        }
        if smallest.as_ref().map_or(true, |s| out.len() < s.len()) {
            smallest = Some(out);
        }
    }
    Storable {
        bytes: smallest.unwrap_or_else(|| bytes.to_vec()),
        mime: out_mime,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::RgbaImage;

    fn noisy(w: u32, h: u32, alpha: u8) -> Vec<u8> {
        let mut img = RgbaImage::new(w, h);
        for y in 0..h {
            for x in 0..w {
                // 高频噪点：JPEG 压不动，才能造出超预算的素材
                let v = ((x * 7919 + y * 104729) % 256) as u8;
                img.put_pixel(
                    x,
                    y,
                    image::Rgba([v, v.wrapping_mul(3), v.wrapping_mul(7), alpha]),
                );
            }
        }
        let mut out = std::io::Cursor::new(Vec::new());
        img.write_to(&mut out, image::ImageFormat::Png)
            .expect("png");
        out.into_inner()
    }

    #[test]
    fn small_assets_pass_through_untouched() {
        let bytes = noisy(64, 64, 255);
        assert!(bytes.len() <= STORE_MAX_BYTES);
        let out = storable_asset(&bytes, "image/png");
        assert_eq!(out.bytes, bytes);
        assert_eq!(out.mime, "image/png");
    }

    #[test]
    fn oversized_jpeg_assets_are_downscaled() {
        let bytes = noisy(3000, 2000, 255);
        assert!(bytes.len() > STORE_MAX_BYTES, "测试素材必须超预算");
        let out = storable_asset(&bytes, "image/jpeg");
        assert_eq!(out.mime, "image/jpeg");
        assert!(out.bytes.len() < bytes.len());
        let img = image::load_from_memory(&out.bytes).expect("decode");
        assert!(img.width() <= 1600 && img.height() <= 1600);
    }

    #[test]
    fn transparent_assets_stay_png() {
        let bytes = noisy(2000, 2000, 128);
        let out = storable_asset(&bytes, "image/png");
        assert_eq!(out.mime, "image/png");
        assert_eq!(&out.bytes[0..4], &[0x89, b'P', b'N', b'G']);
        let img = image::load_from_memory(&out.bytes)
            .expect("decode")
            .to_rgba8();
        assert!(img.get_pixel(5, 5).0[3] < 255, "alpha 必须保留");
    }

    #[test]
    fn undecodable_bytes_are_kept_as_is() {
        let bytes = vec![0u8; STORE_MAX_BYTES + 10];
        let out = storable_asset(&bytes, "image/png");
        assert_eq!(out.bytes, bytes);
    }
}
