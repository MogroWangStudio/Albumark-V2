//! 归档、路径与数据目录占用。
//!
//! 文件的常规读写（列目录、复制、删除普通文件）由 Dart 的 `dart:io` 完成；
//! 这里只放 Dart 做不到或做不好的：系统回收站、流式 ZIP、数据根解析、
//! 占用报告。

use crate::core::{paths, storage, zip_io};
use anyhow::{anyhow, Result};
use serde::Deserialize;
use std::path::{Path, PathBuf};

/// 平台路径：JSON `{ exeDir, exePath, appDataDir }`（取不到的字段为 `null`）
pub fn platform_paths() -> String {
    let exe = std::env::current_exe().ok();
    serde_json::json!({
        "exeDir": paths::platform_executable_dir().map(|p| p.to_string_lossy().into_owned()),
        "exePath": exe.map(|p| p.to_string_lossy().into_owned()),
        "appDataDir": paths::platform_app_data_dir().map(|p| p.to_string_lossy().into_owned()),
    })
    .to_string()
}

/// 数据根（`AlbumarkData`）：设置里选的数据目录优先，其次可执行文件所在目录
/// （便携版），最后系统应用数据目录。三个候选都为空时返回 `null`。
pub fn data_root(settings_data_dir: Option<String>) -> Option<String> {
    let chosen = settings_data_dir
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(PathBuf::from);
    paths::platform_data_root(chosen.as_deref()).map(|p| p.to_string_lossy().into_owned())
}

/// 目录 / 项目名合法化：去掉路径分隔符等文件系统不允许的字符，按 60 个
/// UTF-16 码元截断（与 V1 的 `slice(0, 60)` 对齐）
#[flutter_rust_bridge::frb(sync)]
pub fn sanitize_dir_name(raw: String) -> String {
    paths::sanitize_dir_name(&raw)
}

/// 删除文件 / 文件夹：`use_trash` 为真时移入系统回收站（可找回），
/// 否则直接从磁盘删除（移动端没有系统回收站）。
pub async fn delete_path(path: String, use_trash: bool) -> Result<()> {
    // trash crate 不支持 android 目标，所以这条分支只在桌面编译；
    // 安卓上宁可报错也不能悄悄改成永久删除。
    #[cfg(not(target_os = "android"))]
    if use_trash {
        trash::delete(&path).map_err(|e| anyhow!("移入回收站失败：{e}"))?;
        return Ok(());
    }
    #[cfg(target_os = "android")]
    if use_trash {
        return Err(anyhow!("安卓没有系统回收站"));
    }
    let p = Path::new(&path);
    let meta = std::fs::metadata(p).map_err(|e| anyhow!("删除失败：{e}"))?;
    if meta.is_dir() {
        std::fs::remove_dir_all(p).map_err(|e| anyhow!("删除失败：{e}"))?;
    } else {
        std::fs::remove_file(p).map_err(|e| anyhow!("删除失败：{e}"))?;
    }
    Ok(())
}

/// 文件夹的文件数与总字节：JSON `{ files, bytes }`（导出确认对话框的文件详情）
pub async fn stat_folder(root: String) -> Result<String> {
    Ok(serde_json::to_string(&zip_io::stat_folder(Path::new(
        &root,
    )))?)
}

/// 把整个文件夹流式打成 ZIP，返回写入的条目数。照片本就是压缩格式，
/// 条目直存不二次压缩。
pub async fn zip_folder(root: String, out: String) -> Result<u32> {
    Ok(zip_io::zip_folder_to_path(Path::new(&root), Path::new(&out))? as u32)
}

#[derive(Deserialize)]
#[flutter_rust_bridge::frb(ignore)]
struct NamedRoot {
    name: String,
    path: String,
}

/// 多项目批量导出：每个项目作为 ZIP 顶层的独立文件夹；同名顶层名自动去重。
/// `roots`：`[{ name, path }]`
pub async fn zip_folders(roots: String, out: String) -> Result<u32> {
    let list: Vec<NamedRoot> = serde_json::from_str(&roots)?;
    let packed: Vec<(String, PathBuf)> = list
        .into_iter()
        .map(|r| (r.name, PathBuf::from(r.path)))
        .collect();
    Ok(zip_io::zip_folders_to_path(&packed, Path::new(&out))? as u32)
}

/// 探测 ZIP 内的项目清单：JSON `{ prefix, manifest }`；多包裹 / 无清单时为 `null`。
/// `prefix` 是项目根在 ZIP 内的路径前缀（`""` = 根层即项目根）。
pub async fn probe_zip_manifest(zip_path: String) -> Result<String> {
    let mut archive = zip_io::open_zip(Path::new(&zip_path))?;
    let Some(probe) = zip_io::probe_zip_manifest(&mut archive)? else {
        return Ok("null".into());
    };
    Ok(serde_json::json!({
        "prefix": probe.prefix,
        "manifest": String::from_utf8_lossy(&probe.bytes),
    })
    .to_string())
}

/// 批量归档探测：ZIP 顶层有多个项目文件夹时逐个返回。JSON `[{ prefix, manifest }]`
pub async fn probe_zip_batch(zip_path: String) -> Result<String> {
    let mut archive = zip_io::open_zip(Path::new(&zip_path))?;
    let probes = zip_io::probe_zip_batch(&mut archive)?;
    let list: Vec<serde_json::Value> = probes
        .into_iter()
        .map(|p| {
            serde_json::json!({
                "prefix": p.prefix,
                "manifest": String::from_utf8_lossy(&p.bytes),
            })
        })
        .collect();
    Ok(serde_json::to_string(&list)?)
}

/// 流式解压到目标目录，返回写盘文件数。
///
/// - `prefix` 之前的包裹层条目跳过，只剥掉第一层路径；
/// - `manifest` 提供时，清单条目流过即弃，最后以提供的文本覆写
///   （导入要重生成项目 id）。
pub async fn unzip_to(
    zip_path: String,
    dest: String,
    prefix: String,
    manifest: Option<String>,
) -> Result<u32> {
    let mut archive = zip_io::open_zip(Path::new(&zip_path))?;
    let override_bytes = manifest.as_deref().map(str::as_bytes);
    Ok(zip_io::extract_to_dir(
        &mut archive,
        Path::new(&dest),
        &prefix,
        override_bytes,
        zip_io::ZipLimits::default(),
    )? as u32)
}

#[derive(Deserialize)]
#[flutter_rust_bridge::frb(ignore)]
struct NamedDir {
    path: String,
    name: String,
}

/// 数据目录占用报告。
///
/// `dirs` 是已记录的工作目录：`[{ path, name }]`。只认带 `albumark.json` 的
/// 项目文件夹，不碰用户的其他内容。
pub async fn storage_report(root: String, dirs: String) -> Result<String> {
    let list: Vec<NamedDir> = serde_json::from_str(&dirs)?;
    let named: Vec<(String, String)> = list.into_iter().map(|d| (d.path, d.name)).collect();
    Ok(serde_json::to_string(&storage::analyze_storage(
        Path::new(&root),
        &named,
    ))?)
}
