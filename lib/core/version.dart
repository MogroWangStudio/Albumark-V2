// 应用版本号：发布时与 pubspec.yaml / rust/Cargo.toml / rust/Cargo.lock 保持一致，
// 用 `node scripts/version.mjs --check` 校验四处同步。
//
// pubspec 的 `version: X.Y.Z+BUILD` 是唯一权威来源，kVersion 只取 X.Y.Z
// （构建号给 Android 的 versionCode 用，不参与版本比较）。
// 声明不要带类型：scripts/version.mjs 按无类型的常量声明字面形式读取。
const kVersion = '0.1.0';
