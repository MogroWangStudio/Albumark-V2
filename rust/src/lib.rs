//! 辑印 Albumark 的 Rust 核心。
//!
//! 分层约定：
//! - [`core`]：与桥接无关的纯逻辑（影调管线、几何、EXIF、ZIP、扫描……），
//!   可以脱离 Flutter 单独 `cargo test`。
//! - [`api`]：暴露给 Dart 的入口。复杂结构一律以 JSON 字符串跨越桥接，
//!   数据模型由 Dart 侧持有（见 agent.md「Rust 桥接」）。

pub mod api;
pub mod core;

pub use api::*;

/// 桥接生成代码（flutter_rust_bridge_codegen 产出，勿手改）。
pub mod frb_generated;
