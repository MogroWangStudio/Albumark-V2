#!/bin/bash
# 修复 macOS 提示「“AlbumarkV2.app” 已损坏，无法打开」。
# 原因：应用未经 Apple 公证，从网络下载后会被系统打上 quarantine（隔离）标记。
# 本脚本移除该标记，让应用可以正常打开。

APP="/Applications/AlbumarkV2.app"
if [ ! -d "$APP" ]; then
  APP="$(cd "$(dirname "$0")" && pwd)/AlbumarkV2.app"
fi

# 兜底：安装包被改名 / 拖到别处时，取脚本旁边的任意 .app
if [ ! -d "$APP" ]; then
  for candidate in "$(cd "$(dirname "$0")" && pwd)"/*.app; do
    if [ -d "$candidate" ]; then
      APP="$candidate"
      break
    fi
  done
fi

if [ ! -d "$APP" ]; then
  osascript -e 'display alert "未找到 AlbumarkV2.app" message "请先把 AlbumarkV2 拖入「应用程序」文件夹，再运行本脚本。"' >/dev/null 2>&1
  exit 1
fi

if xattr -cr "$APP" 2>/dev/null; then
  osascript -e 'display alert "修复完成" message "已移除隔离标记，现在可以正常打开 AlbumarkV2 了。"' >/dev/null 2>&1
else
  osascript -e 'display alert "修复失败" message "请打开「终端」，手动执行：xattr -cr /Applications/AlbumarkV2.app"' >/dev/null 2>&1
  exit 1
fi
