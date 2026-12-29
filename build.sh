#!/bin/bash
# 把 Swift 源码编译成可双击运行的 SwitchBooster.app
set -euo pipefail
cd "$(dirname "$0")"

echo "==> swift build -c release"
swift build -c release --disable-sandbox

APP="SwitchBooster.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/SwitchBooster "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"

echo "==> 已生成 $(pwd)/$APP"
echo "    双击运行，或拖进「应用程序」文件夹。"
