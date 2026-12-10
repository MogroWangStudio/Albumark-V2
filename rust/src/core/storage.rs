//! 数据目录占用报告。
//!
//! 与 V1 的 `analyzeStorage` 逐项对齐：软件数据根（`workdir.json` 等顶层文件）
//! 加全部已记录工作目录里的 Albumark 项目。工作目录可能在磁盘任意位置，
//! 所以两处都要扫；只认带 `albumark.json` 的项目文件夹，不碰用户的其他内容——
//! 既避免把无关数据算成 Albumark 占用，也避免误扫整棵大目录。

use serde::{Deserialize, Serialize};
use std::fs;
use std::path::Path;

/// 扫描文件数上限：到顶后剩余部分不计入，报告标记为「部分」
pub const MAX_FILES: usize = 40_000;

/// 单张 / 单个文件的归类：照片、项目清单、其余（缩略图缓存等）
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FileUsage {
    pub files: u64,
    pub image_files: u64,
    pub image_bytes: u64,
    pub manifest_bytes: u64,
    pub other_bytes: u64,
}

impl FileUsage {
    fn add(&mut self, other: &FileUsage) {
        self.files += other.files;
        self.image_files += other.image_files;
        self.image_bytes += other.image_bytes;
        self.manifest_bytes += other.manifest_bytes;
        self.other_bytes += other.other_bytes;
    }

    fn total_bytes(&self) -> u64 {
        self.image_bytes + self.manifest_bytes + self.other_bytes
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProjectUsage {
    pub name: String,
    pub path: String,
    pub bytes: u64,
    #[serde(flatten)]
    pub usage: FileUsage,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DirUsage {
    pub name: String,
    pub path: String,
    pub bytes: u64,
    pub projects: Vec<ProjectUsage>,
    /// 目录里不属于任何项目的顶层文件（只统计一层）
    pub loose_bytes: u64,
    pub unreadable: bool,
    #[serde(flatten)]
    pub usage: FileUsage,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StorageTotals {
    pub bytes: u64,
    pub projects: u64,
    #[serde(flatten)]
    pub usage: FileUsage,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StorageReport {
    pub root: String,
    pub root_bytes: u64,
    pub workdirs: Vec<DirUsage>,
    pub totals: StorageTotals,
    /// 有目录不可读 / 触发文件上限，数字为已扫描部分
    pub partial: bool,
    pub scanned_files: u64,
}

#[derive(Default)]
struct WalkState {
    files: usize,
    partial: bool,
}

fn is_image_name(name: &str) -> bool {
    let ext = name.rsplit('.').next().unwrap_or("").to_ascii_lowercase();
    matches!(
        ext.as_str(),
        "jpg" | "jpeg" | "png" | "webp" | "gif" | "heic" | "heif" | "avif" | "tif" | "tiff"
    )
}

/// 把一个文件计入归类（清单按文件名，照片按扩展名）
fn add_file(u: &mut FileUsage, name: &str, size: u64) {
    u.files += 1;
    if name.eq_ignore_ascii_case("albumark.json") {
        u.manifest_bytes += size;
    } else if is_image_name(name) {
        u.image_files += 1;
        u.image_bytes += size;
    } else {
        u.other_bytes += size;
    }
}

fn walk_files(root: &Path, u: &mut FileUsage, state: &mut WalkState) {
    let mut dirs = vec![root.to_path_buf()];
    while let Some(dir) = dirs.pop() {
        let Ok(entries) = fs::read_dir(&dir) else {
            state.partial = true;
            continue;
        };
        for entry in entries.flatten() {
            let Ok(file_type) = entry.file_type() else {
                continue;
            };
            if file_type.is_dir() {
                dirs.push(entry.path());
                continue;
            }
            if !file_type.is_file() {
                continue;
            }
            if state.files >= MAX_FILES {
                state.partial = true;
                return;
            }
            state.files += 1;
            let Some(name) = entry.file_name().to_str().map(str::to_owned) else {
                continue;
            };
            match fs::metadata(entry.path()) {
                Ok(meta) => add_file(u, &name, meta.len()),
                Err(_) => state.partial = true,
            }
        }
    }
}

/// 目录是不是 Albumark 项目：有 `albumark.json`，且其中的 `images` 是数组。
/// 返回清单里的显示名（空 / 非字符串时返回 `None`，调用方退回文件夹名）。
fn project_display_name(project: &Path) -> Option<Option<String>> {
    let text = fs::read_to_string(project.join("albumark.json")).ok()?;
    let value: serde_json::Value = serde_json::from_str(&text).ok()?;
    if !value.is_object() || !value.get("images").is_some_and(|v| v.is_array()) {
        return None;
    }
    let name = value
        .get("name")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned);
    Some(name)
}

fn scan_work_dir(path: &Path, name: &str) -> DirUsage {
    let mut u = DirUsage {
        name: name.to_string(),
        path: path.to_string_lossy().into_owned(),
        bytes: 0,
        projects: Vec::new(),
        loose_bytes: 0,
        unreadable: false,
        usage: FileUsage::default(),
    };
    let Ok(entries) = fs::read_dir(path) else {
        u.unreadable = true;
        return u;
    };
    let entries: Vec<_> = entries.flatten().collect();

    for entry in &entries {
        let Ok(file_type) = entry.file_type() else {
            continue;
        };
        let Some(folder) = entry.file_name().to_str().map(str::to_owned) else {
            continue;
        };
        if !file_type.is_dir() || folder.starts_with('.') {
            continue;
        }
        let project_path = entry.path();
        let Some(display) = project_display_name(&project_path) else {
            continue;
        };
        let mut pu = ProjectUsage {
            name: display.unwrap_or(folder),
            path: project_path.to_string_lossy().into_owned(),
            bytes: 0,
            usage: FileUsage::default(),
        };
        let mut state = WalkState::default();
        walk_files(&project_path, &mut pu.usage, &mut state);
        pu.bytes = pu.usage.total_bytes();
        u.usage.add(&pu.usage);
        u.projects.push(pu);
        if state.partial {
            u.unreadable = true;
        }
    }

    // 目录顶层的零散文件（如用户自己的 index 文件）：只统计一层，不递归
    for entry in &entries {
        let Ok(file_type) = entry.file_type() else {
            continue;
        };
        if file_type.is_dir() {
            continue;
        }
        let Some(name) = entry.file_name().to_str().map(str::to_owned) else {
            continue;
        };
        match fs::metadata(entry.path()) {
            Ok(meta) => {
                u.loose_bytes += meta.len();
                add_file(&mut u.usage, &name, meta.len());
            }
            Err(_) => u.unreadable = true,
        }
    }

    u.bytes = u.usage.total_bytes();
    u.projects.sort_by(|a, b| b.bytes.cmp(&a.bytes));
    u
}

/// 数据根自身的元数据占用：只统计顶层文件。
/// 全新安装时数据根还没建出来——这是「空」而不是「读不到」，不该标记部分不可读。
fn scan_root(root: &Path) -> (u64, FileUsage, bool) {
    let mut usage = FileUsage::default();
    if !root.exists() {
        return (0, usage, false);
    }
    let Ok(entries) = fs::read_dir(root) else {
        return (0, usage, true);
    };
    for entry in entries.flatten() {
        let Ok(file_type) = entry.file_type() else {
            continue;
        };
        if file_type.is_dir() {
            continue;
        }
        let Some(name) = entry.file_name().to_str().map(str::to_owned) else {
            continue;
        };
        // 单个文件读不到不影响整体报告
        if let Ok(meta) = fs::metadata(entry.path()) {
            add_file(&mut usage, &name, meta.len());
        }
    }
    (usage.total_bytes(), usage, false)
}

/// 生成数据目录的占用报告。`dirs` 是已记录的工作目录（路径 + 显示名）。
pub fn analyze_storage(root: &Path, dirs: &[(String, String)]) -> StorageReport {
    let (root_bytes, root_usage, root_unreadable) = scan_root(root);
    let mut workdirs: Vec<DirUsage> = dirs
        .iter()
        .map(|(path, name)| scan_work_dir(Path::new(path), name))
        .collect();
    workdirs.sort_by(|a, b| b.bytes.cmp(&a.bytes));

    let mut usage = root_usage;
    let mut bytes = root_bytes;
    let mut projects = 0u64;
    let mut partial = root_unreadable;
    for d in &workdirs {
        usage.add(&d.usage);
        bytes += d.bytes;
        projects += d.projects.len() as u64;
        if d.unreadable {
            partial = true;
        }
    }

    StorageReport {
        root: root.to_string_lossy().into_owned(),
        root_bytes,
        workdirs,
        totals: StorageTotals {
            bytes,
            projects,
            usage,
        },
        partial,
        scanned_files: usage.files,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn temp_dir(tag: &str) -> PathBuf {
        let mut dir = std::env::temp_dir();
        dir.push(format!("albumark-storage-{tag}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn classifies_files_like_v1() {
        let mut u = FileUsage::default();
        add_file(&mut u, "albumark.json", 10);
        add_file(&mut u, "a.JPG", 100);
        add_file(&mut u, "b.tiff", 50);
        add_file(&mut u, "cache.bin", 7);
        assert_eq!(u.files, 4);
        assert_eq!(u.manifest_bytes, 10);
        assert_eq!((u.image_files, u.image_bytes), (2, 150));
        assert_eq!(u.other_bytes, 7);
        assert_eq!(u.total_bytes(), 167);
    }

    #[test]
    fn only_folders_with_a_manifest_count_as_projects() {
        let dir = temp_dir("work");
        let work = dir.join("work");
        fs::create_dir_all(work.join("旅行/images")).unwrap();
        let manifest = br#"{"name":"  ","images":[]}"#;
        fs::write(work.join("旅行/albumark.json"), manifest).unwrap();
        fs::write(work.join("旅行/images/a.jpg"), b"12345").unwrap();
        fs::create_dir_all(work.join("下载")).unwrap();
        fs::write(work.join("下载/big.zip"), b"0123456789").unwrap();
        fs::write(work.join("index.txt"), b"x").unwrap();

        let report = analyze_storage(
            &dir,
            &[(work.to_string_lossy().into_owned(), "工作".into())],
        );
        let w = &report.workdirs[0];
        assert_eq!(w.projects.len(), 1);
        // 清单里的显示名是空白时退回文件夹名
        assert_eq!(w.projects[0].name, "旅行");
        assert_eq!(w.projects[0].bytes, manifest.len() as u64 + 5);
        // 顶层零散文件只统计一层，不递归进「下载」
        assert_eq!(w.loose_bytes, 1);
        assert_eq!(w.bytes, manifest.len() as u64 + 6);
        assert_eq!(report.totals.projects, 1);
        assert!(!report.partial);
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn manifest_display_name_wins() {
        let dir = temp_dir("name");
        let work = dir.join("work");
        fs::create_dir_all(work.join("p1")).unwrap();
        fs::write(
            work.join("p1/albumark.json"),
            r#"{"name":"川西","images":[]}"#,
        )
        .unwrap();

        let report = analyze_storage(
            &dir,
            &[(work.to_string_lossy().into_owned(), "工作".into())],
        );
        assert_eq!(report.workdirs[0].projects[0].name, "川西");
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn missing_root_is_empty_not_unreadable() {
        let mut root = std::env::temp_dir();
        root.push(format!("albumark-storage-absent-{}", std::process::id()));
        let report = analyze_storage(&root, &[]);
        assert_eq!(report.root_bytes, 0);
        assert!(!report.partial);
        assert_eq!(report.scanned_files, 0);
    }

    #[test]
    fn unreadable_workdir_is_flagged() {
        let dir = temp_dir("gone");
        let report = analyze_storage(
            &dir,
            &[(dir.join("nope").to_string_lossy().into_owned(), "x".into())],
        );
        assert!(report.workdirs[0].unreadable);
        assert!(report.partial);
        fs::remove_dir_all(&dir).unwrap();
    }
}
