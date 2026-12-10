#!/usr/bin/env bash
# 把 Albumark V1 的图标同步到 V2 各平台（V1 只读取，不修改）。
#
# 用法：scripts/icons-sync.sh [V1 仓库路径]    # 默认 ../Albumark
#
#   · macOS  ：icon.icns → macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_*.png
#   · Windows：icon.ico  → windows/runner/resources/app_icon.ico
#   · Android：src-tauri/icons/android/** → android/app/src/main/res/**
#
# 图标是品牌资产，不属于「代码逻辑」：以 V1 的 icon.icns / icon.ico / android 目录
# 为唯一来源，避免 V2 自己再画一套导致两代观感不一致。

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
V1="${1:-$ROOT/../Albumark}"
ICONS="$V1/src-tauri/icons"

[ -d "$ICONS" ] || { echo "找不到 V1 图标目录：$ICONS" >&2; exit 1; }

echo "V1 图标来源：$ICONS"

# ---------------------------------------------------------------- macOS
ICNS="$ICONS/icon.icns"
SET="$ROOT/macos/Runner/Assets.xcassets/AppIcon.appiconset"
if [ -f "$ICNS" ]; then
  TMP="$(mktemp -d)"
  iconutil -c iconset "$ICNS" -o "$TMP/AppIcon.iconset"
  cp "$TMP/AppIcon.iconset/icon_16x16.png"      "$SET/app_icon_16.png"
  cp "$TMP/AppIcon.iconset/icon_16x16@2x.png"   "$SET/app_icon_32.png"
  cp "$TMP/AppIcon.iconset/icon_32x32@2x.png"   "$SET/app_icon_64.png"
  cp "$TMP/AppIcon.iconset/icon_128x128.png"    "$SET/app_icon_128.png"
  cp "$TMP/AppIcon.iconset/icon_128x128@2x.png" "$SET/app_icon_256.png"
  cp "$TMP/AppIcon.iconset/icon_256x256@2x.png" "$SET/app_icon_512.png"
  cp "$TMP/AppIcon.iconset/icon_512x512@2x.png" "$SET/app_icon_1024.png"
  rm -rf "$TMP"
  echo "macOS  ：已同步 7 个尺寸"
else
  echo "macOS  ：跳过（缺 icon.icns）"
fi

# ---------------------------------------------------------------- Windows
if [ -f "$ICONS/icon.ico" ]; then
  cp "$ICONS/icon.ico" "$ROOT/windows/runner/resources/app_icon.ico"
  echo "Windows：已同步 app_icon.ico"
else
  echo "Windows：跳过（缺 icon.ico）"
fi

# ---------------------------------------------------------------- Android
if [ -d "$ICONS/android" ]; then
  RES="$ROOT/android/app/src/main/res"
  mkdir -p "$RES"
  (cd "$ICONS/android" && find . -type f -print0) | while IFS= read -r -d '' file; do
    mkdir -p "$RES/$(dirname "$file")"
    cp "$ICONS/android/$file" "$RES/$file"
  done
  echo "Android：已同步 mipmap 与自适应图标"
else
  echo "Android：跳过（缺 android 目录）"
fi

echo "完成。"
