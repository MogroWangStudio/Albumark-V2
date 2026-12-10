//! 纯逻辑模块：与桥接、与 Flutter 都无关，可单独 `cargo test`。

pub mod adjust;
pub mod aspect;
pub mod asset;
pub mod bg;
pub mod canvas;
pub mod compose;
pub mod crop_factor;
pub mod draw;
pub mod exif;
pub mod exif_write;
pub mod fonts;
pub mod hash;
pub mod image_meta;
pub mod imageio;
pub mod layout;
pub mod paths;
pub mod scan;
pub mod storage;
pub mod svg;
pub mod thumb;
pub mod tokens;
pub mod types;
pub mod wm_units;
pub mod zip_io;

pub use types::*;
