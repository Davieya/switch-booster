#!/bin/bash
# 交叉编译 Windows 版（在 macOS / Linux / Windows 上均可运行）。
# 产物：dist/SwitchBooster-windows-amd64.exe（单文件，内嵌 mihomo 内核）
set -euo pipefail
cd "$(dirname "$0")"
export CGO_ENABLED=0 GOOS=windows GOARCH=amd64
mkdir -p dist
go build -trimpath -ldflags "-s -w -H windowsgui" -o dist/SwitchBooster-windows-amd64.exe .
ls -la dist/SwitchBooster-windows-amd64.exe
echo "自测（需在 Windows 上运行）：dist/SwitchBooster-windows-amd64-console.exe --selftest"
