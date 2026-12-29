#!/bin/bash
# 把 Swift 源码编译成可双击运行的 SwitchBooster.app
set -euo pipefail
cd "$(dirname "$0")"

echo "==> swift build -c release"
swift build -c release --disable-sandbox

APP="SwitchBooster.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/SwitchBooster "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp Resources/MenuIcon.png "$APP/Contents/Resources/"

# SwiftPM 产物是 linker-signed 的散装 Mach-O；打成 .app 后必须整体重签，
# 否则 Gatekeeper 会报「已损坏」(code has no resources but signature indicates they must be present)
if command -v codesign >/dev/null 2>&1; then
    codesign --force --deep --sign - "$APP"
    echo "==> 已做 ad-hoc 签名"
fi

echo "==> 已生成 $(pwd)/$APP"
echo "    双击运行，或拖进「应用程序」文件夹。"
