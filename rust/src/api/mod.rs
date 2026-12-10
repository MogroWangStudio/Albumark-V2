//! 暴露给 Dart 的入口（flutter_rust_bridge 的 `rust_input`）。
//!
//! 约定：
//! - 复杂结构一律以 JSON 字符串跨越桥接——Rust 侧用 `serde_json` 解析成
//!   [`crate::core::types`] 里的模型，算完再序列化回去。字段名与 V1 落盘格式
//!   一致，迁移不需要逐字段翻译。
//! - 像素 / 编码后的字节走 `Vec<u8>`（Dart 侧是 `Uint8List`），不塞进 JSON。
//! - 出错一律 `anyhow::Result`，Dart 侧收到 `AnyhowException`（带 `message`）。
//! - 纯几何、纯字符串的小函数标 `#[frb(sync)]`，Dart 侧同步调用（拖拽热路径）；
//!   其余（解码、合成、扫描、打包）都是 `async fn`，由桥接放到工作线程。

pub mod archive;
pub mod exif;
pub mod fonts;
pub mod layout;
pub mod meta;
pub mod render;

/// 核心库版本（与 pubspec.yaml / Cargo.toml 同步，由 scripts/version.mjs 校验）
pub fn core_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}
