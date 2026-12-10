# 更新日志

本项目沿用 V1 的写法：每个版本一段 `## [x.y.z]`，发布说明由
`scripts/release-notes.mjs` 从对应段落提取。版本号以 `pubspec.yaml` 为准，
`node scripts/version.mjs --check` 校验四处同步。

## [0.1.0]

首个可运行版本（V2 重写：Flutter 界面 + Rust 内核）。

- 界面：标题栏、工作目录页、工作项目页、预览画布、底部图库条与设置页
- 工作区：目录 / 项目的建立、扫描、导入（文件夹 / ZIP）、重命名与删除
- 照片：导入（JPG / PNG，复制或链接）、渐进补齐缩略图与 EXIF、失联标记
- 预览：Rust 侧合成（裁剪 / 调色 / 水印图层），拖滑杆防抖重渲染
- 水印：项目级文字水印（内容 / 九宫格位置 / 字号 / 不透明度 / 颜色）
- 设置：11 套主题、界面缩放、预览质量、8 种语言、数据根目录与版本信息
- 平台：macOS（arm64）、Windows（x64 便携版）、Android（已签名 APK）
- 图标：统一使用 Albumark V1 的图标集（macOS / Windows / Android）
- 构建：GitHub Actions 三平台构建，产物名统一为 `AlbumarkV2_<版本>_<平台>`
