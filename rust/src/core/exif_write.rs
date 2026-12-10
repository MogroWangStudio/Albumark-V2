//! 导出时保留 EXIF：从源 JPEG 提取 Exif APP1 段，修补后拼回导出文件。
//!
//! 画布编码出的 JPEG 不含任何元数据；直接搬运源文件的 Exif 段也不行，
//! 有三处内容相对导出结果已经过时，必须先修补：
//!  1. Orientation——解码时已按方向转正，带着原值（5–8）会让观看端把已经
//!     正立的照片再转一次；
//!  2. 像素尺寸——缩放、裁剪、边框都会改变输出尺寸，IFD0 与 Exif IFD
//!     记录的宽高同步改写（原文件没记的标签不新增）；
//!  3. IFD1 内嵌缩略图——那是加水印前的原图预览，随元数据带出去等于
//!     泄露无水印版本，还徒增体积。
//!
//! 结构解析不了就不冒险：读不出 IFD0（无法确认方向）时整个放弃 EXIF，
//! 只在确认可解析的前提下做修补。

use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::Path;

const INITIAL_HEAD: u64 = 256 * 1024;
const MAX_HEAD_READ: u64 = 2 * 1024 * 1024;

/// 把源照片的 EXIF 修补后拼进导出 JPEG（源为内存字节）。
/// 源文件不是 JPEG、没有 Exif 段或结构异常时原样返回——缺元数据好过元数据出错。
pub fn with_exif(rendered: &[u8], source: &[u8], out_w: u32, out_h: u32) -> Vec<u8> {
    if !is_jpeg(rendered) {
        return rendered.to_vec();
    }
    match scan_exif_segment(source) {
        Scan::Found(seg) => splice(rendered, &seg, out_w, out_h),
        _ => rendered.to_vec(),
    }
}

/// 同 [`with_exif`]，源为磁盘文件：只按需增量读文件头部，不整份解码。
pub fn with_exif_from_file(rendered: &[u8], source: &Path, out_w: u32, out_h: u32) -> Vec<u8> {
    if !is_jpeg(rendered) {
        return rendered.to_vec();
    }
    match read_exif_segment(source) {
        Some(seg) => splice(rendered, &seg, out_w, out_h),
        None => rendered.to_vec(),
    }
}

fn is_jpeg(bytes: &[u8]) -> bool {
    bytes.len() >= 4 && bytes[0] == 0xff && bytes[1] == 0xd8
}

fn splice(rendered: &[u8], seg: &[u8], out_w: u32, out_h: u32) -> Vec<u8> {
    let Some(exif) = normalize_exif_segment(seg, out_w, out_h) else {
        return rendered.to_vec();
    };
    let mut out = Vec::with_capacity(rendered.len() + exif.len());
    out.extend_from_slice(&rendered[..2]); // SOI 之后紧跟 Exif APP1
    out.extend_from_slice(&exif);
    out.extend_from_slice(&rendered[2..]);
    out
}

/// 取源文件的 Exif APP1 段（含标记与长度字段）。
/// 读到上限仍未见分晓（缓冲不够 / 非 JPEG / 纯净文件）返回 `None`。
fn read_exif_segment(path: &Path) -> Option<Vec<u8>> {
    let mut file = File::open(path).ok()?;
    let size = file.metadata().ok()?.len();
    if size < 4 {
        return None;
    }
    let mut end = INITIAL_HEAD.min(size);
    loop {
        file.seek(SeekFrom::Start(0)).ok()?;
        let mut buf = Vec::with_capacity(end as usize);
        file.by_ref().take(end).read_to_end(&mut buf).ok()?;
        match scan_exif_segment(&buf) {
            Scan::Found(seg) => return Some(seg),
            Scan::Absent => return None,
            Scan::NeedMore => {}
        }
        if end >= size || end >= MAX_HEAD_READ {
            return None;
        }
        end = (end * 4).min(size).min(MAX_HEAD_READ);
    }
}

enum Scan {
    /// 段字节：标记 2B + 长度字段 + 载荷
    Found(Vec<u8>),
    /// 确定没有
    Absent,
    /// 缓冲不够、尚无定论
    NeedMore,
}

/// 扫 JPEG 段序列找 Exif APP1（与 V1 的扫描约定一致）
fn scan_exif_segment(b: &[u8]) -> Scan {
    if b.len() < 2 || b[0] != 0xff || b[1] != 0xd8 {
        return Scan::Absent;
    }
    let mut i = 2usize;
    while i + 4 < b.len() {
        // 标记码前允许若干填充 0xFF
        if b[i] != 0xff {
            return Scan::Absent;
        }
        while i < b.len() && b[i] == 0xff {
            i += 1;
        }
        let Some(&marker) = b.get(i) else {
            return Scan::NeedMore;
        };
        i += 1;
        // 独立标记（SOI/EOI/RSTn/TEM）：后随段长度
        if marker == 0x01 || (0xd0..=0xd9).contains(&marker) {
            continue;
        }
        if i + 2 > b.len() {
            return Scan::NeedMore;
        }
        let len = ((b[i] as usize) << 8) | b[i + 1] as usize;
        if len < 2 {
            return Scan::Absent;
        }
        let seg_end = i + len;
        if seg_end > b.len() {
            return Scan::NeedMore;
        }
        // 载荷以 "Exif\0\0" 开头（6 字节头是 Exif 规范要求的完整形式）
        if marker == 0xe1 && seg_end - i >= 8 && b[i + 2..i + 8] == *b"Exif\0\0" {
            return Scan::Found(b[i - 2..seg_end].to_vec());
        }
        i = seg_end;
        // 进入扫描数据：后面不会再有 APP 段
        if marker == 0xda {
            return Scan::Absent;
        }
    }
    Scan::NeedMore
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

fn set_u16(bytes: &mut [u8], at: usize, value: u16, little: bool) {
    let raw = if little {
        value.to_le_bytes()
    } else {
        value.to_be_bytes()
    };
    bytes[at..at + 2].copy_from_slice(&raw);
}

fn set_u32(bytes: &mut [u8], at: usize, value: u32, little: bool) {
    let raw = if little {
        value.to_le_bytes()
    } else {
        value.to_be_bytes()
    };
    bytes[at..at + 4].copy_from_slice(&raw);
}

/// 修补 Exif 段以匹配导出结果：方向置 1、宽高改为实际输出尺寸、去掉 IFD1 缩略图。
/// 结构异常时返回 `None`（调用方放弃 EXIF）。
fn normalize_exif_segment(seg: &[u8], out_w: u32, out_h: u32) -> Option<Vec<u8>> {
    // 段布局：FF E1 | len(2) | "Exif\0\0"(6) | TIFF…
    if seg.len() < 18 {
        return None;
    }
    let mut seg = seg.to_vec();
    let tiff = 10usize;
    let bo = u16_at(&seg, tiff, false)?;
    let little = bo == 0x4949;
    if !little && bo != 0x4d4d {
        return None;
    }
    if u16_at(&seg, tiff + 2, little)? != 42 {
        return None;
    }
    let ifd0 = tiff + u32_at(&seg, tiff + 4, little)? as usize;
    let n0 = ifd_count(&seg, ifd0, little)?;

    patch_tag(&mut seg, ifd0, n0, 0x0112, 1, little); // Orientation → 正立
    patch_tag(&mut seg, ifd0, n0, 0x0100, out_w, little); // ImageWidth
    patch_tag(&mut seg, ifd0, n0, 0x0101, out_h, little); // ImageHeight
    let exif_ifd = tiff + find_value(&seg, ifd0, n0, 0x8769, little) as usize; // Exif IFD 指针
    if exif_ifd > tiff {
        if let Some(n1) = ifd_count(&seg, exif_ifd, little) {
            patch_tag(&mut seg, exif_ifd, n1, 0xa002, out_w, little); // PixelXDimension
            patch_tag(&mut seg, exif_ifd, n1, 0xa003, out_h, little); // PixelYDimension
        }
    }
    drop_thumbnail(seg, tiff, ifd0, n0, little)
}

/// IFD 条目数；越界（段被截断或结构损坏）返回 `None`
fn ifd_count(seg: &[u8], ifd: usize, little: bool) -> Option<u16> {
    if ifd + 2 > seg.len() {
        return None;
    }
    let n = u16_at(seg, ifd, little)?;
    (ifd + 2 + n as usize * 12 + 4 <= seg.len()).then_some(n)
}

/// 找到标签则返回条目起点，否则 `None`
fn find_entry(seg: &[u8], ifd: usize, n: u16, tag: u16, little: bool) -> Option<usize> {
    for e in 0..n as usize {
        let off = ifd + 2 + e * 12;
        if off + 12 > seg.len() {
            return None;
        }
        if u16_at(seg, off, little) == Some(tag) {
            return Some(off);
        }
    }
    None
}

/// 指针型标签的值；标签不存在或类型不是 LONG 时按 0 处理
fn find_value(seg: &[u8], ifd: usize, n: u16, tag: u16, little: bool) -> u32 {
    let Some(entry) = find_entry(seg, ifd, n, tag, little) else {
        return 0;
    };
    match (
        u16_at(seg, entry + 2, little),
        u32_at(seg, entry + 8, little),
    ) {
        (Some(4), Some(v)) => v,
        _ => 0,
    }
}

/// 改写条目内联值（count=1 且类型为 SHORT/LONG 的才有内联值）；没有或不适用就跳过
fn patch_tag(seg: &mut [u8], ifd: usize, n: u16, tag: u16, value: u32, little: bool) {
    let Some(entry) = find_entry(seg, ifd, n, tag, little) else {
        return;
    };
    if u32_at(seg, entry + 4, little) != Some(1) {
        return;
    }
    let ty = u16_at(seg, entry + 2, little);
    if ty == Some(3) && value <= 0xffff {
        set_u16(seg, entry + 8, value as u16, little);
    } else if ty == Some(4) {
        set_u32(seg, entry + 8, value, little);
    }
    // 尺寸标签是 SHORT 而输出又超过 65535 时写不下：保留旧值（多数软件以
    // SOF 里的实际尺寸为准，元数据只是参考）
}

/// 去掉 IFD1 内嵌缩略图：缩略图数据在段尾，把 IFD0 的「下一 IFD」指针清零、
/// 截掉 IFD1 起的尾部即可，之前各 IFD 引用的数据不受影响。
/// 缩略图不在尾部（少见布局）时不动段，宁可多带也不损坏。
fn drop_thumbnail(
    mut seg: Vec<u8>,
    tiff: usize,
    ifd0: usize,
    n0: u16,
    little: bool,
) -> Option<Vec<u8>> {
    let next = ifd0 + 2 + n0 as usize * 12;
    let ifd1_rel = u32_at(&seg, next, little)? as usize;
    if ifd1_rel == 0 || tiff + ifd1_rel >= seg.len() {
        return Some(seg);
    }
    let ifd1 = tiff + ifd1_rel;
    let Some(n1) = ifd_count(&seg, ifd1, little) else {
        return Some(seg);
    };
    if let Some(thumb) = find_entry(&seg, ifd1, n1, 0x0201, little) {
        if u16_at(&seg, thumb + 2, little) == Some(4) {
            let thumb_off = u32_at(&seg, thumb + 8, little)?;
            if thumb_off > 0 && (thumb_off as usize) < ifd1_rel {
                return Some(seg);
            }
        }
    }
    set_u32(&mut seg, next, 0, little);
    // 新总长 = 标记 2B + 长度字段 2B + "Exif\0\0" 6B + TIFF 头 8B + 至 IFD1 前
    let new_len = 10 + ifd1_rel;
    // 段长度字段 = 段总长 - 标记 2B。V1 这里写的是 newLen - 4（少 2 字节），
    // 会让段尾多出两个字节被当成下一个标记，V2 按规范写 newLen - 2。
    set_u16(&mut seg, 2, (new_len - 2) as u16, false); // JPEG 段长度恒为大端
    seg.truncate(new_len);
    Some(seg)
}

#[cfg(test)]
mod tests {
    use super::*;

    const IFD0_OFF: u32 = 8;
    const IFD0_LEN: u32 = 2 + 4 * 12 + 4;
    const EXIF_IFD_OFF: u32 = IFD0_OFF + IFD0_LEN;
    const EXIF_IFD_LEN: u32 = 2 + 2 * 12 + 4;
    const IFD1_OFF: u32 = EXIF_IFD_OFF + EXIF_IFD_LEN;
    const IFD1_LEN: u32 = 2 + 2 * 12 + 4;
    const THUMB_OFF: u32 = IFD1_OFF + IFD1_LEN;

    fn w16(b: &mut Vec<u8>, little: bool, v: u16) {
        b.extend_from_slice(&if little {
            v.to_le_bytes()
        } else {
            v.to_be_bytes()
        });
    }

    fn w32(b: &mut Vec<u8>, little: bool, v: u32) {
        b.extend_from_slice(&if little {
            v.to_le_bytes()
        } else {
            v.to_be_bytes()
        });
    }

    fn entry(b: &mut Vec<u8>, little: bool, tag: u16, ty: u16, count: u32, value: u32) {
        w16(b, little, tag);
        w16(b, little, ty);
        w32(b, little, count);
        w32(b, little, value);
    }

    /// IFD0（宽 / 高 / 方向 / Exif IFD 指针）+ Exif IFD（像素尺寸）+ IFD1 缩略图
    fn tiff(little: bool, orientation: u16, with_ifd1: bool) -> Vec<u8> {
        let mut b = Vec::new();
        w16(&mut b, little, if little { 0x4949 } else { 0x4d4d });
        w16(&mut b, little, 42);
        w32(&mut b, little, IFD0_OFF);
        // IFD0
        w16(&mut b, little, 4);
        entry(&mut b, little, 0x0100, 3, 1, 1000);
        entry(&mut b, little, 0x0101, 3, 1, 800);
        entry(&mut b, little, 0x0112, 3, 1, orientation as u32);
        entry(&mut b, little, 0x8769, 4, 1, EXIF_IFD_OFF);
        w32(&mut b, little, if with_ifd1 { IFD1_OFF } else { 0 });
        // Exif IFD
        w16(&mut b, little, 2);
        entry(&mut b, little, 0xa002, 4, 1, 1000);
        entry(&mut b, little, 0xa003, 4, 1, 800);
        w32(&mut b, little, 0);
        if with_ifd1 {
            w16(&mut b, little, 2);
            entry(&mut b, little, 0x0201, 4, 1, THUMB_OFF);
            entry(&mut b, little, 0x0202, 4, 1, 8);
            w32(&mut b, little, 0);
            b.extend_from_slice(&[0xff, 0xd8, 0xff, 0xd9, 1, 2, 3, 4]);
        }
        b
    }

    fn source_jpeg(tiff: &[u8]) -> Vec<u8> {
        let mut b = vec![0xff, 0xd8];
        b.extend_from_slice(&[0xff, 0xe1]);
        b.extend_from_slice(&((tiff.len() + 8) as u16).to_be_bytes());
        b.extend_from_slice(b"Exif\0\0");
        b.extend_from_slice(tiff);
        b.extend_from_slice(&[0xff, 0xd9]);
        b
    }

    fn rendered() -> Vec<u8> {
        vec![0xff, 0xd8, 0xff, 0xdb, 0x00, 0x04, 0x00, 0x00, 0xff, 0xd9]
    }

    /// 取出拼进渲染结果的那段 APP1（含标记与长度字段）
    fn inserted(out: &[u8]) -> &[u8] {
        assert_eq!(&out[..2], &[0xff, 0xd8]);
        assert_eq!(&out[2..4], &[0xff, 0xe1]);
        let len = u16::from_be_bytes([out[4], out[5]]) as usize;
        &out[2..2 + 2 + len]
    }

    #[test]
    fn splices_normalized_exif_after_soi() {
        for little in [true, false] {
            let src = source_jpeg(&tiff(little, 6, true));
            let out = with_exif(&rendered(), &src, 1920, 1080);
            let seg = inserted(&out);
            // 段尾之外原样保留渲染结果
            assert_eq!(&out[2 + seg.len()..], &rendered()[2..]);

            let tiff = &seg[10..];
            let ifd0 = IFD0_OFF as usize;
            let n0 = u16_at(tiff, ifd0, little).unwrap() as usize;
            assert_eq!(u16_at(tiff, ifd0 + 2 + 2 * 12 + 8, little), Some(1)); // Orientation → 1
            assert_eq!(u16_at(tiff, ifd0 + 2 + 8, little), Some(1920)); // ImageWidth
            assert_eq!(u16_at(tiff, ifd0 + 2 + 12 + 8, little), Some(1080)); // ImageHeight
            let exif_ifd = u32_at(tiff, ifd0 + 2 + 3 * 12 + 8, little).unwrap() as usize;
            assert_eq!(u32_at(tiff, exif_ifd + 2 + 8, little), Some(1920)); // PixelXDimension
            assert_eq!(u32_at(tiff, exif_ifd + 2 + 12 + 8, little), Some(1080)); // PixelYDimension
                                                                                 // IFD1 指针清零、段被截断
            assert_eq!(u32_at(tiff, ifd0 + 2 + n0 * 12, little), Some(0));
            assert_eq!(seg.len(), 10 + IFD1_OFF as usize);
            assert_eq!(u16::from_be_bytes([seg[2], seg[3]]) as usize, seg.len() - 2);
        }
    }

    #[test]
    fn keeps_segment_when_thumbnail_is_not_at_the_tail() {
        // 缩略图数据排在 IFD1 之前：不动段
        let mut t = tiff(true, 1, true);
        let thumb_entry = IFD1_OFF as usize + 2;
        set_u32(&mut t, thumb_entry + 8, 16, true);
        let out = with_exif(&rendered(), &source_jpeg(&t), 100, 50);
        let seg = inserted(&out);
        assert_eq!(seg.len(), 10 + t.len());
    }

    #[test]
    fn short_tag_too_large_keeps_old_value() {
        let src = source_jpeg(&tiff(true, 1, false));
        let out = with_exif(&rendered(), &src, 70_000, 1080);
        let tiff = &inserted(&out)[10..];
        let ifd0 = IFD0_OFF as usize;
        assert_eq!(u16_at(tiff, ifd0 + 2 + 8, true), Some(1000)); // 旧值保留
        assert_eq!(u16_at(tiff, ifd0 + 2 + 12 + 8, true), Some(1080));
        // LONG 型的像素尺寸照常改写
        let exif_ifd = EXIF_IFD_OFF as usize;
        assert_eq!(u32_at(tiff, exif_ifd + 2 + 8, true), Some(70_000));
    }

    #[test]
    fn missing_exif_or_bad_structure_returns_rendered() {
        let r = rendered();
        // 源里没有 Exif 段
        let plain = vec![0xff, 0xd8, 0xff, 0xdb, 0x00, 0x04, 0x00, 0x00, 0xff, 0xd9];
        assert_eq!(with_exif(&r, &plain, 10, 10), r);
        // 字节序标记不对
        let mut bad = tiff(true, 1, false);
        bad[0] = 0x41;
        assert_eq!(with_exif(&r, &source_jpeg(&bad), 10, 10), r);
        // TIFF 魔数不对
        let mut bad = tiff(true, 1, false);
        bad[2] = 0x00;
        assert_eq!(with_exif(&r, &source_jpeg(&bad), 10, 10), r);
        // 渲染结果不是 JPEG
        assert_eq!(
            with_exif(b"PNG!", &source_jpeg(&tiff(true, 1, false)), 10, 10),
            b"PNG!"
        );
        assert_eq!(with_exif(&[0xff, 0xd8], &plain, 10, 10), vec![0xff, 0xd8]);
    }

    #[test]
    fn file_source_reads_head_incrementally() {
        let mut path = std::env::temp_dir();
        path.push(format!("albumark-exif-{}.jpg", std::process::id()));
        // Exif 段排在 256 KB 之后：首轮缓冲不够，扩大读取范围后仍能找到。
        // JPEG 单段最长 65535 字节，所以用若干个 COM 段把 Exif 推到后面。
        let mut src = vec![0xff, 0xd8];
        for _ in 0..5 {
            let filler = vec![0u8; 60_000];
            src.extend_from_slice(&[0xff, 0xfe]);
            src.extend_from_slice(&((filler.len() + 2) as u16).to_be_bytes());
            src.extend_from_slice(&filler);
        }
        let tiff = tiff(true, 8, false);
        src.extend_from_slice(&[0xff, 0xe1]);
        src.extend_from_slice(&((tiff.len() + 8) as u16).to_be_bytes());
        src.extend_from_slice(b"Exif\0\0");
        src.extend_from_slice(&tiff);
        src.extend_from_slice(&[0xff, 0xd9]);
        std::fs::write(&path, &src).unwrap();

        let out = with_exif_from_file(&rendered(), &path, 640, 480);
        let seg = inserted(&out);
        let t = &seg[10..];
        let ifd0 = IFD0_OFF as usize;
        assert_eq!(u16_at(t, ifd0 + 2 + 2 * 12 + 8, true), Some(1));
        assert_eq!(u16_at(t, ifd0 + 2 + 8, true), Some(640));

        // 没有 EXIF 的文件：原样返回
        std::fs::write(&path, &rendered()).unwrap();
        assert_eq!(with_exif_from_file(&rendered(), &path, 1, 1), rendered());

        std::fs::remove_file(&path).unwrap();
    }
}
