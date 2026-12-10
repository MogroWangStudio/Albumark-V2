//! 数据目录与项目路径。
//!
//! 落盘布局与 V1 完全一致，V1 的数据目录可以直接被 V2 接管：
//!
//! ```text
//! <数据根>/AlbumarkData/workdir.json          # 多工作目录记录（version 2）
//! <工作目录>/<项目文件夹>/albumark.json        # 项目清单
//! <工作目录>/<项目文件夹>/images/<id>.jpg|png  # 复制模式落盘的照片
//! ```
//!
//! 数据根按 V1 的优先级解析：设置里选的数据目录 → 可执行文件所在目录
//! （便携版）→ 系统应用数据目录。带参数的函数供测试与桥接层复用，
//! 末尾两个 `platform_*` 才是真正落到当前系统的实现。

use std::path::{Path, PathBuf};

/// 数据子文件夹名
pub const DATA_FOLDER: &str = "AlbumarkData";
/// 多工作目录记录文件
pub const DIR_FILE: &str = "workdir.json";
/// 项目清单文件名
pub const MANIFEST: &str = "albumark.json";
/// 项目内照片文件夹名
pub const IMAGES_DIR: &str = "images";
/// 应用标识（系统应用数据目录下的子文件夹名，与 V1 的 bundle identifier 一致）
pub const APP_IDENTIFIER: &str = "com.mws.albumark";

/// 数据根：`base` 下的 `AlbumarkData`
pub fn data_root(base: &Path) -> PathBuf {
    base.join(DATA_FOLDER)
}

/// 按 V1 的优先级挑出数据根的基准目录；三个候选都为空时返回 `None`
pub fn resolve_base<'a>(
    data_dir: Option<&'a Path>,
    exe_dir: Option<&'a Path>,
    app_data_dir: Option<&'a Path>,
) -> Option<&'a Path> {
    [data_dir, exe_dir, app_data_dir]
        .into_iter()
        .flatten()
        .find(|p| !p.as_os_str().is_empty())
}

/// 数据根（`AlbumarkData`）的完整路径
pub fn resolve_data_root(
    data_dir: Option<&Path>,
    exe_dir: Option<&Path>,
    app_data_dir: Option<&Path>,
) -> Option<PathBuf> {
    resolve_base(data_dir, exe_dir, app_data_dir).map(data_root)
}

/// `workdir.json` 的路径
pub fn registry_path(root: &Path) -> PathBuf {
    root.join(DIR_FILE)
}

/// 工作目录内的项目文件夹
pub fn project_dir(work_dir: &Path, folder_name: &str) -> PathBuf {
    work_dir.join(folder_name)
}

/// 项目清单 `albumark.json` 的路径
pub fn manifest_path(project: &Path) -> PathBuf {
    project.join(MANIFEST)
}

/// 项目内的 `images/` 目录
pub fn images_dir(project: &Path) -> PathBuf {
    project.join(IMAGES_DIR)
}

/// 复制模式照片的落盘路径（`storedAs` 形如 `<id>.jpg`）
pub fn stored_image_path(project: &Path, stored_as: &str) -> PathBuf {
    images_dir(project).join(stored_as)
}

/// 目录 / 项目名合法化：去掉路径分隔符等文件系统不允许的字符。
/// 截断按 UTF-16 码元计，与 V1 的 `slice(0, 60)` 对齐（emoji 算两个单位）。
pub fn sanitize_dir_name(raw: &str) -> String {
    const MAX_UNITS: usize = 60;
    let mut out = String::new();
    let mut units = 0usize;
    for c in raw.trim().chars() {
        if matches!(c, '\\' | '/' | ':' | '*' | '?' | '"' | '<' | '>' | '|') {
            continue;
        }
        let w = c.len_utf16();
        if units + w > MAX_UNITS {
            break;
        }
        units += w;
        out.push(c);
    }
    out
}

/// 可执行文件所在目录（便携版数据根的基准）
pub fn platform_executable_dir() -> Option<PathBuf> {
    std::env::current_exe()
        .ok()?
        .parent()
        .map(Path::to_path_buf)
}

/// 系统应用数据目录（`<系统数据目录>/<应用标识>`）
pub fn platform_app_data_dir() -> Option<PathBuf> {
    dirs::data_dir().map(|d| d.join(APP_IDENTIFIER))
}

/// 当前系统的数据根：`settings_data_dir` 为空时依次退到可执行文件目录、应用数据目录
pub fn platform_data_root(settings_data_dir: Option<&Path>) -> Option<PathBuf> {
    let exe = platform_executable_dir();
    let app = platform_app_data_dir();
    resolve_data_root(settings_data_dir, exe.as_deref(), app.as_deref())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn layout_matches_v1() {
        let base = PathBuf::from("/data");
        let root = data_root(&base);
        assert_eq!(root, base.join("AlbumarkData"));
        assert_eq!(registry_path(&root), base.join("AlbumarkData/workdir.json"));

        let prj = project_dir(Path::new("/work"), "旅行");
        assert_eq!(manifest_path(&prj), prj.join("albumark.json"));
        assert_eq!(images_dir(&prj), prj.join("images"));
        assert_eq!(
            stored_image_path(&prj, "abc.jpg"),
            prj.join("images/abc.jpg")
        );
    }

    #[test]
    fn base_priority_follows_v1() {
        let a = PathBuf::from("/chosen");
        let b = PathBuf::from("/exe");
        let c = PathBuf::from("/appdata");
        assert_eq!(
            resolve_data_root(Some(&a), Some(&b), Some(&c)),
            Some(a.join(DATA_FOLDER))
        );
        assert_eq!(
            resolve_data_root(None, Some(&b), Some(&c)),
            Some(b.join(DATA_FOLDER))
        );
        assert_eq!(
            resolve_data_root(None, None, Some(&c)),
            Some(c.join(DATA_FOLDER))
        );
        // 空路径等同未设置（V1 用真值判断）
        assert_eq!(
            resolve_data_root(Some(Path::new("")), Some(&b), Some(&c)),
            Some(b.join(DATA_FOLDER))
        );
        assert_eq!(resolve_data_root(None, None, None), None);
    }

    #[test]
    fn dir_name_sanitizing() {
        assert_eq!(sanitize_dir_name("  a/b:c*d?e\"f<g>h|i  "), "abcdefghi");
        assert_eq!(sanitize_dir_name("   "), "");
        assert_eq!(sanitize_dir_name("未命名项目"), "未命名项目");
        assert_eq!(sanitize_dir_name(&"x".repeat(80)).len(), 60);
        // emoji 按 UTF-16 码元计：60 个单位里放得下 30 个
        let name = sanitize_dir_name(&"😀".repeat(40));
        assert_eq!(name.chars().count(), 30);
    }
}
