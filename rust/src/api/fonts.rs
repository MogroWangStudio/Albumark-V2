//! 字体清单。首次调用会扫描系统字体（桌面端可能上百毫秒），之后走缓存，
//! 所以这里一律 `async`——界面启动时先把清单拉一遍，后续的同步测量才不会被卡住。

use crate::core::fonts;

/// 系统字体清单：JSON `[{ "family": "…", "category": "zh" | "latin" | "ja" | "ko" | "mono" | "other" }]`
pub async fn list_system_fonts() -> String {
    serde_json::to_string(&fonts::list_system_fonts()).unwrap_or_else(|_| "[]".into())
}

/// 族名是否存在于系统字体里（设置页用它判断「当前字体」是否仍然可用）
pub async fn has_font_family(name: String) -> bool {
    fonts::has_family(&name)
}
