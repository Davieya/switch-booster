#!/bin/bash
# 编译 Swift 代码、下载 mihomo 内核、打包成可双击运行的 SwitchBooster.app
set -euo pipefail
cd "$(dirname "$0")"

# ---- 1. 编译 App 本体 ----
echo "==> swift build -c release"
swift build -c release --disable-sandbox

# ---- 2. 下载 mihomo 内核（固定版本 + sha256 校验，按构建机架构选择） ----
# mihomo 是 Clash Verge 等 GUI 使用的同一款开源内核（GPL-3.0）。
# App 启动时把它作为子进程拉起，只服务局域网里的 Switch；关闭 App 即退出。
MIHOMO_VERSION="v1.19.36"
case "$(uname -m)" in
  arm64)  MIHOMO_ASSET="mihomo-darwin-arm64-${MIHOMO_VERSION}.gz"
          MIHOMO_SHA256="49ef7ee8877093f645c1c3b233af7846411591fca2c02c95e9626ae558536acb" ;;
  x86_64) MIHOMO_ASSET="mihomo-darwin-amd64-compatible-${MIHOMO_VERSION}.gz"
          MIHOMO_SHA256="36cd7990fe964a73fc17d0cfa7faf95e29e2d4cdfbd7c810bdb395f3e34c3f63" ;;
  *)      echo "不支持的架构: $(uname -m)"; exit 1 ;;
esac
MIHOMO_DIR=".build/mihomo"
MIHOMO_BIN="$MIHOMO_DIR/mihomo"
mkdir -p "$MIHOMO_DIR"
if [ ! -x "$MIHOMO_BIN" ]; then
  echo "==> 下载内核 $MIHOMO_ASSET"
  curl -sL -o "$MIHOMO_DIR/$MIHOMO_ASSET" \
    "https://github.com/MetaCubeX/mihomo/releases/download/${MIHOMO_VERSION}/${MIHOMO_ASSET}"
  echo "$MIHOMO_SHA256  $MIHOMO_DIR/$MIHOMO_ASSET" | shasum -a 256 -c -
  gunzip -f "$MIHOMO_DIR/$MIHOMO_ASSET"
  mv "$MIHOMO_DIR/${MIHOMO_ASSET%.gz}" "$MIHOMO_BIN"
  chmod +x "$MIHOMO_BIN"
fi
"$MIHOMO_BIN" -v | head -1

# ---- 3. 打包 .app ----
APP="SwitchBooster.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/SwitchBooster "$APP/Contents/MacOS/"
cp "$MIHOMO_BIN" "$APP/Contents/MacOS/mihomo"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"

# SwiftPM 产物与 Go 二进制都是 linker-signed 的散装 Mach-O；打成 .app 后必须整体重签，
# 否则 Gatekeeper 会报「已损坏」(code has no resources but signature indicates they must be present)
if command -v codesign >/dev/null 2>&1; then
  codesign --force --deep --sign - "$APP"
  echo "==> 已做 ad-hoc 签名"
fi

echo "==> 已生成 $(pwd)/$APP"
echo "    自检：$APP/Contents/MacOS/SwitchBooster --selftest"
