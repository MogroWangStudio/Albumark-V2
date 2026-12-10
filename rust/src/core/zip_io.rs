//! ZIP 打包（STORE）与解包。
//!
//! 打包与 V1 的 `fflate.zipSync({level: 0})` 对齐：条目直存不二次压缩
//! （照片本就是压缩格式），条目名用 UTF-8。解包侧的条目名不可信，
//! 一律先清洗（[`sanitize_entry`]）再落盘。

use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;
use std::fs::{self, File};
use std::io::{self, BufReader, BufWriter, Cursor, Read, Seek, Write};
use std::path::Path;
use thiserror::Error;
use zip::write::SimpleFileOptions;
use zip::{CompressionMethod, ZipArchive, ZipWriter};

/// 项目清单文件名（与工作区约定的 `albumark.json` 一致）
pub const MANIFEST_NAME: &str = "albumark.json";

/// 解包时允许的最大条目数：沿用 V1 扫描侧的文件数上限（`MAX_FILES`）
pub const MAX_ZIP_ENTRIES: usize = 40_000;

#[derive(Debug, Error)]
pub enum ZipIoError {
    #[error("ZIP 读写失败：{0}")]
    Zip(#[from] zip::result::ZipError),
    #[error("文件读写失败：{0}")]
    Io(#[from] io::Error),
    #[error("ZIP 条目数超过上限（{0}）")]
    TooManyEntries(usize),
    #[error("ZIP 解压后超过上限（{0} 字节）")]
    TooLarge(u64),
}

/// 解包限额。V1 的项目 ZIP 导入没有设过体积上限，默认不限；
/// 需要防压缩炸弹时由调用方收紧。
#[derive(Debug, Clone, Copy)]
pub struct ZipLimits {
    pub max_entries: usize,
    pub max_unpacked_bytes: u64,
}

impl Default for ZipLimits {
    fn default() -> Self {
        ZipLimits {
            max_entries: MAX_ZIP_ENTRIES,
            max_unpacked_bytes: u64::MAX,
        }
    }
}

/// 条目名清洗：反斜杠归一、拒绝盘符 / 绝对路径 / `..` 穿越（zip 内不可信）。
/// 返回 `None` 表示整条丢弃（清洗后为空的名字同样丢弃）。
pub fn sanitize_entry(name: &str) -> Option<String> {
    let mut out: Vec<&str> = Vec::new();
    for seg in name.split(['/', '\\']) {
        if seg.is_empty() || seg == "." {
            continue;
        }
        if seg == ".." || is_drive(seg) {
            return None;
        }
        out.push(seg);
    }
    if out.is_empty() {
        return None;
    }
    Some(out.join("/"))
}

/// `/^[a-zA-Z]:$/`
fn is_drive(seg: &str) -> bool {
    let b = seg.as_bytes();
    b.len() == 2 && b[1] == b':' && b[0].is_ascii_alphabetic()
}

fn write_entries<W: Write + Seek>(writer: W, files: &[(&str, &[u8])]) -> Result<W, ZipIoError> {
    let mut zip = ZipWriter::new(writer);
    let options = SimpleFileOptions::default().compression_method(CompressionMethod::Stored);
    for (name, bytes) in files {
        zip.start_file(*name, options)?;
        zip.write_all(bytes)?;
    }
    Ok(zip.finish()?)
}

/// 打成内存中的 ZIP 字节
pub fn zip_to_vec(files: &[(&str, &[u8])]) -> Result<Vec<u8>, ZipIoError> {
    Ok(write_entries(Cursor::new(Vec::new()), files)?.into_inner())
}

/// 直接流式写盘：条目逐个写入，不在内存里拼整包
pub fn zip_to_path(path: &Path, files: &[(&str, &[u8])]) -> Result<(), ZipIoError> {
    let mut out = write_entries(BufWriter::new(File::create(path)?), files)?;
    out.flush()?;
    Ok(())
}

/// 打开磁盘上的 ZIP
pub fn open_zip(path: &Path) -> Result<ZipArchive<BufReader<File>>, ZipIoError> {
    Ok(ZipArchive::new(BufReader::new(File::open(path)?))?)
}

/* ------------------------------------------------------------------ 目录归档 */

/// 文件夹的文件数与总字节（导出确认对话框的文件详情）
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ArchiveStats {
    pub files: u64,
    pub bytes: u64,
}

/// 递归列出文件夹内全部文件的相对路径（POSIX 斜杠，可直接作条目名），按字典序。
/// 子目录读不到（权限 / 消失）时跳过，不阻塞整体导出。
pub fn list_folder(root: &Path) -> Vec<String> {
    let mut out = Vec::new();
    walk(root, "", &mut out);
    out.sort();
    out
}

fn walk(dir: &Path, rel: &str, out: &mut Vec<String>) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let Ok(file_type) = entry.file_type() else {
            continue;
        };
        let Some(name) = entry.file_name().to_str().map(str::to_owned) else {
            continue;
        };
        let child_rel = if rel.is_empty() {
            name
        } else {
            format!("{rel}/{name}")
        };
        if file_type.is_dir() {
            walk(&entry.path(), &child_rel, out);
        } else if file_type.is_file() {
            out.push(child_rel);
        }
    }
}

/// 递归统计文件数与总字节；单个文件读不到大小时按 0 计入
pub fn stat_folder(root: &Path) -> ArchiveStats {
    let files = list_folder(root);
    let bytes = files
        .iter()
        .map(|rel| fs::metadata(root.join(rel)).map(|m| m.len()).unwrap_or(0))
        .sum();
    ArchiveStats {
        files: files.len() as u64,
        bytes,
    }
}

fn write_folder_entries<W: Write + Seek>(
    writer: W,
    packed: &[(String, std::path::PathBuf)],
) -> Result<W, ZipIoError> {
    let mut zip = ZipWriter::new(writer);
    let options = SimpleFileOptions::default().compression_method(CompressionMethod::Stored);
    for (name, path) in packed {
        zip.start_file(name.as_str(), options)?;
        io::copy(&mut BufReader::new(File::open(path)?), &mut zip)?;
    }
    Ok(zip.finish()?)
}

/// 把整个文件夹流式打成 ZIP：条目逐个从磁盘读，峰值内存 ≈ 单个文件。
/// 导出语义是「原样备份」——解压到任意工作目录下即可被重新识别打开。
pub fn zip_folder_to_path(root: &Path, out: &Path) -> Result<usize, ZipIoError> {
    let packed: Vec<(String, std::path::PathBuf)> = list_folder(root)
        .into_iter()
        .map(|rel| {
            let path = root.join(&rel);
            (rel, path)
        })
        .collect();
    let count = packed.len();
    let mut writer = write_folder_entries(BufWriter::new(File::create(out)?), &packed)?;
    writer.flush()?;
    Ok(count)
}

/// 多项目批量导出：每个项目作为 ZIP 顶层的独立文件夹（`{name}/albumark.json`、
/// `{name}/images/…`）。顶层名在同一 ZIP 内必须唯一——两个工作目录下的同名项目
/// 若共用一个前缀，条目会混进同一个文件夹，导入时互相覆盖。
pub fn zip_folders_to_path(
    roots: &[(String, std::path::PathBuf)],
    out: &Path,
) -> Result<usize, ZipIoError> {
    let mut seen: std::collections::HashMap<String, usize> = std::collections::HashMap::new();
    let mut packed: Vec<(String, std::path::PathBuf)> = Vec::new();
    for (raw_name, root) in roots {
        let base = raw_name.trim();
        let base = if base.is_empty() { "Albumark" } else { base };
        let n = seen
            .entry(base.to_string())
            .and_modify(|c| *c += 1)
            .or_insert(1);
        let name = if *n == 1 {
            base.to_string()
        } else {
            format!("{base} {n}")
        };
        for rel in list_folder(root) {
            packed.push((format!("{name}/{rel}"), root.join(&rel)));
        }
    }
    let count = packed.len();
    let mut writer = write_folder_entries(BufWriter::new(File::create(out)?), &packed)?;
    writer.flush()?;
    Ok(count)
}

/// ZIP 内找到的一份项目清单
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ZipManifestProbe {
    /// 项目根在 ZIP 内的路径前缀：`""` = 根层即项目根，`"folder/"` = 顶层包裹文件夹
    pub prefix: String,
    /// `albumark.json` 的原始字节（导入时解析并重生成为新项目 id）
    pub bytes: Vec<u8>,
}

/// 探测单个项目的清单：优先根层 `albumark.json`；否则要求顶层只有唯一包裹文件夹
/// （多包裹 / 无清单返回 `None`）。只读清单条目，其余条目不碰。
pub fn probe_zip_manifest<R: Read + Seek>(
    archive: &mut ZipArchive<R>,
) -> Result<Option<ZipManifestProbe>, ZipIoError> {
    let mut candidates: Vec<ZipManifestProbe> = Vec::new();
    let mut tops: BTreeSet<String> = BTreeSet::new();
    for i in 0..archive.len() {
        let mut file = archive.by_index(i)?;
        if file.is_dir() {
            continue;
        }
        let name = file.name()?.into_owned();
        let Some(clean) = sanitize_entry(&name) else {
            continue;
        };
        let slash = clean.find('/');
        if let Some(s) = slash {
            tops.insert(clean[..s].to_string());
        }
        let is_manifest =
            clean == MANIFEST_NAME || slash.is_some_and(|s| clean[s + 1..] == *MANIFEST_NAME);
        if !is_manifest {
            continue;
        }
        let prefix = slash.map(|s| clean[..=s].to_string()).unwrap_or_default();
        let mut bytes = Vec::new();
        file.read_to_end(&mut bytes)?;
        candidates.push(ZipManifestProbe { prefix, bytes });
    }
    if let Some(root) = candidates.iter().find(|c| c.prefix.is_empty()) {
        return Ok(Some(root.clone()));
    }
    // 顶层唯一时才认；多个顶层各有清单 = 结构不识别
    if !candidates.is_empty() && tops.len() == 1 {
        let best = candidates.iter().min_by_key(|c| c.prefix.len()).unwrap();
        return Ok(Some(best.clone()));
    }
    Ok(None)
}

/// 批量归档探测：ZIP 顶层有多个项目文件夹（各有 `albumark.json`）时逐个返回
/// 其前缀与清单字节。根层清单不属于批量结构。
pub fn probe_zip_batch<R: Read + Seek>(
    archive: &mut ZipArchive<R>,
) -> Result<Vec<ZipManifestProbe>, ZipIoError> {
    let mut out = Vec::new();
    for i in 0..archive.len() {
        let mut file = archive.by_index(i)?;
        if file.is_dir() {
            continue;
        }
        let name = file.name()?.into_owned();
        let Some(clean) = sanitize_entry(&name) else {
            continue;
        };
        let Some(slash) = clean.find('/') else {
            continue;
        };
        if clean[slash + 1..] != *MANIFEST_NAME {
            continue;
        }
        let mut bytes = Vec::new();
        file.read_to_end(&mut bytes)?;
        out.push(ZipManifestProbe {
            prefix: clean[..=slash].to_string(),
            bytes,
        });
    }
    Ok(out)
}

/// 流式解压到目标目录，返回写盘文件数。
///
/// - `prefix` 之前的包裹层条目跳过，只剥掉第一层路径；
/// - `manifest_bytes` 提供时，清单条目流过即弃，最后以提供的字节覆写
///   （导入要重生成项目 id）；此时清单条目不计入返回值；
/// - 目录条目与清洗不通过的条目（穿越 / 盘符 / 绝对路径）一律丢弃。
pub fn extract_to_dir<R: Read + Seek>(
    archive: &mut ZipArchive<R>,
    dest: &Path,
    prefix: &str,
    manifest_bytes: Option<&[u8]>,
    limits: ZipLimits,
) -> Result<usize, ZipIoError> {
    if archive.len() > limits.max_entries {
        return Err(ZipIoError::TooManyEntries(limits.max_entries));
    }
    let mut files = 0usize;
    let mut saw_manifest = false;
    let mut unpacked = 0u64;
    for i in 0..archive.len() {
        let mut file = archive.by_index(i)?;
        if file.is_dir() {
            continue;
        }
        let name = file.name()?.into_owned();
        let Some(clean) = sanitize_entry(&name) else {
            continue;
        };
        if !prefix.is_empty() && !clean.starts_with(prefix) {
            continue;
        }
        let rel = if prefix.is_empty() {
            &clean[..]
        } else {
            &clean[prefix.len()..]
        };
        if rel == MANIFEST_NAME {
            saw_manifest = true;
            if manifest_bytes.is_some() {
                continue;
            }
        }
        // rel 已无 `..` / 盘符 / 前导斜杠，拼上 dest 不会逃出目标目录
        let abs = dest.join(rel);
        if let Some(parent) = abs.parent() {
            fs::create_dir_all(parent)?;
        }
        let mut out = BufWriter::new(File::create(&abs)?);
        let mut buf = vec![0u8; 64 * 1024];
        loop {
            let n = file.read(&mut buf)?;
            if n == 0 {
                break;
            }
            unpacked += n as u64;
            if unpacked > limits.max_unpacked_bytes {
                return Err(ZipIoError::TooLarge(limits.max_unpacked_bytes));
            }
            out.write_all(&buf[..n])?;
        }
        out.flush()?;
        files += 1;
    }
    if let Some(bytes) = manifest_bytes {
        if saw_manifest {
            fs::write(dest.join(MANIFEST_NAME), bytes)?;
        }
    }
    Ok(files)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(tag: &str) -> std::path::PathBuf {
        let mut dir = std::env::temp_dir();
        dir.push(format!("albumark-zip-{tag}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn sanitize_matches_v1_rules() {
        assert_eq!(sanitize_entry("a\\b/c.jpg").as_deref(), Some("a/b/c.jpg"));
        assert_eq!(sanitize_entry("./a//b.jpg").as_deref(), Some("a/b.jpg"));
        assert_eq!(sanitize_entry("C:/x.jpg"), None);
        assert_eq!(sanitize_entry("../evil.jpg"), None);
        assert_eq!(sanitize_entry("/etc/passwd").as_deref(), Some("etc/passwd"));
        assert_eq!(sanitize_entry("/"), None);
        assert_eq!(sanitize_entry(".."), None);
    }

    #[test]
    fn store_only_and_utf8_names() {
        let bytes =
            zip_to_vec(&[("albumark.json", b"{}"), ("images/一.jpg", b"\xff\xd8\xff")]).unwrap();
        let mut archive = ZipArchive::new(Cursor::new(bytes)).unwrap();
        assert_eq!(archive.len(), 2);
        {
            let f = archive.by_index(0).unwrap();
            assert_eq!(f.compression(), CompressionMethod::Stored);
            assert_eq!(f.name().unwrap(), "albumark.json");
        }
        let f = archive.by_index(1).unwrap();
        assert_eq!(f.compression(), CompressionMethod::Stored);
        assert_eq!(f.name().unwrap(), "images/一.jpg");
    }

    #[test]
    fn zip_to_path_roundtrips() {
        let dir = temp_dir("write");
        let path = dir.join("out.zip");
        zip_to_path(&path, &[("a.txt", b"hello"), ("sub/b.txt", b"world")]).unwrap();
        let mut archive = open_zip(&path).unwrap();
        let mut buf = String::new();
        archive
            .by_index(0)
            .unwrap()
            .read_to_string(&mut buf)
            .unwrap();
        assert_eq!(buf, "hello");
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn probe_prefers_root_manifest() {
        let bytes = zip_to_vec(&[
            ("albumark.json", b"root"),
            ("wrap/albumark.json", b"nested"),
            ("wrap/images/a.jpg", b"x"),
        ])
        .unwrap();
        let mut archive = ZipArchive::new(Cursor::new(bytes)).unwrap();
        let probe = probe_zip_manifest(&mut archive).unwrap().unwrap();
        assert_eq!(probe.prefix, "");
        assert_eq!(probe.bytes, b"root");
    }

    #[test]
    fn probe_accepts_single_wrapper_and_rejects_many() {
        let single = zip_to_vec(&[
            ("wrap/albumark.json", b"nested"),
            ("wrap/images/a.jpg", b"x"),
        ])
        .unwrap();
        let mut archive = ZipArchive::new(Cursor::new(single)).unwrap();
        let probe = probe_zip_manifest(&mut archive).unwrap().unwrap();
        assert_eq!(probe.prefix, "wrap/");
        assert_eq!(probe.bytes, b"nested");

        let multi = zip_to_vec(&[("a/albumark.json", b"1"), ("b/albumark.json", b"2")]).unwrap();
        let mut archive = ZipArchive::new(Cursor::new(multi)).unwrap();
        assert!(probe_zip_manifest(&mut archive).unwrap().is_none());

        let batch = probe_zip_batch(&mut archive).unwrap();
        assert_eq!(batch.len(), 2);
        assert_eq!(batch[0].prefix, "a/");
        assert_eq!(batch[1].prefix, "b/");

        let none = zip_to_vec(&[("images/a.jpg", b"x")]).unwrap();
        let mut archive = ZipArchive::new(Cursor::new(none)).unwrap();
        assert!(probe_zip_manifest(&mut archive).unwrap().is_none());
        assert!(probe_zip_batch(&mut archive).unwrap().is_empty());
    }

    #[test]
    fn extract_strips_prefix_and_overrides_manifest() {
        let dir = temp_dir("extract");
        let dest = dir.join("dest");
        let bytes = zip_to_vec(&[
            ("wrap/albumark.json", b"{\"old\":true}"),
            ("wrap/images/a.jpg", b"binary"),
            ("other/b.jpg", b"skipped"),
        ])
        .unwrap();
        let mut archive = ZipArchive::new(Cursor::new(bytes)).unwrap();
        let files = extract_to_dir(
            &mut archive,
            &dest,
            "wrap/",
            Some(b"{\"id\":\"new\"}"),
            ZipLimits::default(),
        )
        .unwrap();
        // 被覆写的清单条目不计数
        assert_eq!(files, 1);
        assert_eq!(fs::read(dest.join("images/a.jpg")).unwrap(), b"binary");
        assert_eq!(
            fs::read(dest.join("albumark.json")).unwrap(),
            b"{\"id\":\"new\"}"
        );
        assert!(!dest.join("other/b.jpg").exists());
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn extract_without_manifest_bytes_keeps_entry() {
        let dir = temp_dir("keep");
        let dest = dir.join("dest");
        let bytes = zip_to_vec(&[("albumark.json", b"{}")]).unwrap();
        let mut archive = ZipArchive::new(Cursor::new(bytes)).unwrap();
        let files = extract_to_dir(&mut archive, &dest, "", None, ZipLimits::default()).unwrap();
        assert_eq!(files, 1);
        assert_eq!(fs::read(dest.join("albumark.json")).unwrap(), b"{}");
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn extract_drops_traversal_and_directory_entries() {
        let dir = temp_dir("slip");
        let dest = dir.join("dest");
        let mut zip = ZipWriter::new(Cursor::new(Vec::new()));
        let options = SimpleFileOptions::default().compression_method(CompressionMethod::Stored);
        zip.start_file("../escape.txt", options).unwrap();
        zip.write_all(b"nope").unwrap();
        zip.start_file("C:/abs.txt", options).unwrap();
        zip.write_all(b"nope").unwrap();
        zip.add_directory("images", options).unwrap();
        zip.start_file("ok.txt", options).unwrap();
        zip.write_all(b"yes").unwrap();
        let bytes = zip.finish().unwrap().into_inner();

        let mut archive = ZipArchive::new(Cursor::new(bytes)).unwrap();
        let files = extract_to_dir(&mut archive, &dest, "", None, ZipLimits::default()).unwrap();
        assert_eq!(files, 1);
        assert_eq!(fs::read(dest.join("ok.txt")).unwrap(), b"yes");
        assert!(!dir.join("escape.txt").exists());
        assert!(!dest.join("images").exists());
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn limits_are_enforced() {
        let dir = temp_dir("limits");
        let dest = dir.join("dest");
        let bytes = zip_to_vec(&[("a.txt", b"12345"), ("b.txt", b"67890")]).unwrap();

        let mut archive = ZipArchive::new(Cursor::new(bytes.clone())).unwrap();
        let err = extract_to_dir(
            &mut archive,
            &dest,
            "",
            None,
            ZipLimits {
                max_entries: 1,
                max_unpacked_bytes: u64::MAX,
            },
        )
        .unwrap_err();
        assert!(matches!(err, ZipIoError::TooManyEntries(1)));

        let mut archive = ZipArchive::new(Cursor::new(bytes)).unwrap();
        let err = extract_to_dir(
            &mut archive,
            &dest,
            "",
            None,
            ZipLimits {
                max_entries: MAX_ZIP_ENTRIES,
                max_unpacked_bytes: 4,
            },
        )
        .unwrap_err();
        assert!(matches!(err, ZipIoError::TooLarge(4)));
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn folder_listing_is_sorted_and_posix() {
        let dir = temp_dir("list");
        fs::create_dir_all(dir.join("images")).unwrap();
        fs::write(dir.join("albumark.json"), b"{}").unwrap();
        fs::write(dir.join("images/b.jpg"), b"22").unwrap();
        fs::write(dir.join("images/a.jpg"), b"1").unwrap();

        assert_eq!(
            list_folder(&dir),
            vec!["albumark.json", "images/a.jpg", "images/b.jpg"]
        );
        assert_eq!(stat_folder(&dir), ArchiveStats { files: 3, bytes: 5 });
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn zip_folder_roundtrips_through_extract() {
        let dir = temp_dir("folder");
        let root = dir.join("prj");
        fs::create_dir_all(root.join("images")).unwrap();
        fs::write(root.join("albumark.json"), b"{\"id\":\"x\"}").unwrap();
        fs::write(root.join("images/a.jpg"), b"binary").unwrap();

        let out = dir.join("prj.zip");
        assert_eq!(zip_folder_to_path(&root, &out).unwrap(), 2);

        let dest = dir.join("dest");
        let mut archive = open_zip(&out).unwrap();
        let probe = probe_zip_manifest(&mut archive).unwrap().unwrap();
        assert_eq!(probe.prefix, "");
        assert_eq!(
            extract_to_dir(&mut archive, &dest, "", None, ZipLimits::default()).unwrap(),
            2
        );
        assert_eq!(fs::read(dest.join("images/a.jpg")).unwrap(), b"binary");
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn batch_export_dedupes_top_level_names() {
        let dir = temp_dir("batch");
        let a = dir.join("wa/旅行");
        let b = dir.join("wb/旅行");
        for p in [&a, &b] {
            fs::create_dir_all(p).unwrap();
            fs::write(p.join("albumark.json"), b"{}").unwrap();
        }
        let out = dir.join("batch.zip");
        zip_folders_to_path(
            &[
                ("旅行".to_string(), a.clone()),
                ("旅行".to_string(), b.clone()),
            ],
            &out,
        )
        .unwrap();

        let mut archive = open_zip(&out).unwrap();
        let batch = probe_zip_batch(&mut archive).unwrap();
        let prefixes: Vec<&str> = batch.iter().map(|p| p.prefix.as_str()).collect();
        assert_eq!(prefixes, vec!["旅行/", "旅行 2/"]);
        fs::remove_dir_all(&dir).unwrap();
    }
}
