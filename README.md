# Switch Booster

一个 macOS 桌面小应用（带菜单栏入口），让 Nintendo Switch 2 的下载流量走 Mac 上 Clash Verge 的代理线路，用来加速 eShop / 游戏下载。

**核心约束：绝不改动 macOS 的系统网络配置。** 不改系统代理、DNS、路由表、防火墙、IP 转发，也不写 Clash Verge 的配置文件。应用只通过 Clash Verge 内核的运行时 API 调整 `allow-lan` 与 `mode`，退出时自动恢复，并打印系统网络配置前后一致性自检。

## 功能

- 双击应用打开桌面窗口（macOS 标准窗口，可关闭、可最小化）
- 菜单栏常驻标准手柄图标，点击弹出同一套图形面板，深浅模式自动着色
- 开启/关闭与实时监控都在后台线程执行，界面不会卡住
- 一键「开启加速 / 关闭并恢复」
- 实时显示 Switch 下载速率（MB/s、Mbps）、连接数、累计下载、当前节点、VPN 出口
- 内置 Clash Verge 与 Switch 2 两侧的配置指引
- 关闭时自动恢复 Clash 运行时参数，并自检系统网络配置是否被改动
- 不常驻端口、不起服务、不改任何系统设置

## 下载（推荐 DMG）

去 [Releases](https://github.com/Davieya/switch-booster/releases) 下载 **`SwitchBooster.dmg`**：

1. 双击挂载，窗口里有 `SwitchBooster` 和「应用程序」快捷方式
2. 把 `SwitchBooster` 拖进「应用程序」
3. 首次打开若被 Gatekeeper 拦截（提示「Apple 无法验证…是否包含可能危害 Mac 安全或泄漏隐私的恶意软件」）：右键 → 打开，或 系统设置 → 隐私与安全性 → 仍要打开

> **为什么会有这个提示**：本项目没有加入 Apple Developer Program，因此没有 Developer ID 签名、也没有做 Apple 公证（notarization），构建时只做了 ad-hoc 签名（`codesign --sign -`）。Gatekeeper 对所有「未经 Apple 验证的开发者」的应用都会显示这句话，含义是**「无法验证来源」，不是「检测到恶意软件」**。全部源码在仓库里公开，也可以按下面的编译步骤在本地自己构建，得到的是同一份代码。

也提供 `SwitchBooster.app.zip`（解压即用，不拖也能跑）。两种提示不一样，都属正常：

| 提示 | 含义 | 处理 |
|---|---|---|
| Apple 无法验证…恶意软件 | 无 Developer ID / 公证，Apple 没验证过开发者 | 右键 → 打开；或 隐私与安全性 → 仍要打开 |
| …已损坏，无法打开 | 签名资源不完整，或 quarantine 属性未清除 | 装 DMG 版本；或执行 `xattr -cr` |

```bash
xattr -cr /Applications/SwitchBooster.app
```

- Release 由 GitHub Actions 在 macOS arm64 runner 上构建并做 ad-hoc 签名，适用于 Apple Silicon Mac；Intel Mac 请用下面的源码编译方式。
- `.app` 本身就是一个文件夹式的 bundle，解压/拖出后已经是完整应用；拖进「应用程序」只是换个存放位置，不是"变成 app"。

## 编译

需要 macOS 13+ 与 Xcode / Swift 6（命令行工具即可），无第三方依赖。

```bash
git clone https://github.com/Davieya/switch-booster.git
cd switch-booster
./build.sh
```

生成 `SwitchBooster.app`，双击运行或拖进「应用程序」文件夹。

## 使用

### 首次配置（只需一次）

**Clash Verge 侧**

1. 设置里打开「允许局域网连接 / Allow LAN」
2. 混合端口 Mixed Port = `7897`
3. 模式选「全局 / Global」，节点建议香港或日本
4. 不需要开 TUN 模式，不需要动 macOS 系统代理

**Switch 2 侧**

1. 设置 → 网络 → 网络设置 → 选当前 WiFi → 更改设置
2. 代理服务器设置（Proxy Settings）→ 启用
   - 服务器：`192.168.0.10`（你的 Mac 局域网 IP）
   - 端口：`7897`
3. DNS 设置：自动（或 `119.29.29.29` / `180.76.76.76`）
4. 保存 → 连接测试

前提：Switch 与 Mac 在同一 WiFi，IP 属于同一网段（`192.168.0.x`）。

### 日常使用

双击应用打开窗口，或点菜单栏图标弹出面板 →「一键开启加速」。应用会在必要时启动 Clash Verge、把运行时参数切到 `allow-lan=true` / `global`，然后每 2 秒刷新速率；面板会依次提示「正在准备… / 正在启动 Clash Verge… / 加速已开启」。

关掉窗口后再双击应用（或点 Dock 图标）会重新显示同一个窗口。

用完点「关闭并恢复」，或直接退出应用（退出时自动恢复）。想彻底停用加速，在 Switch 里把 Proxy Settings 关掉即可 —— 应用无法、也不会去改设备或系统网络设置。

## 原理

```
Switch 2 ──HTTP 代理──> Mac:7897 (Clash Verge mixed-port)
                          │  按 Clash 自己的规则/全局模式分流
                          └──> 代理节点 ──> 任天堂 CDN (Akamai)
```

Switch 的下载域名 `atum.*.d4c.srv.nintendo.net` 会 CNAME 到 Akamai。国内直连这些境外节点延迟高、晚高峰拥塞；改 DNS 只能换 CDN 落点，收益有限。让流量走一条好的代理线路才是关键，而 Switch 2 原生支持 HTTP 代理，所以不需要在 Mac 上开 NAT、TUN 全局路由或改系统代理。

应用通过 Clash Verge 的 Unix socket API 读取状态与连接数据：

| 用途 | 接口 |
|---|---|
| 运行时配置 | `GET /configs`、`PATCH /configs` |
| 实时连接与累计下载 | `GET /connections` |
| 内核存活 | `GET /version` |

带宽 = 两次 `/connections` 采样中，来源 IP 为局域网设备的连接 `download` 累计字节差值 ÷ 采样间隔。系统网络配置快照只读采集自 `scutil --proxy`、`route -n get default`、`networksetup -getdnsservers`、`sysctl`。

## 项目结构

```
Package.swift                  SwiftPM 清单
build.sh                       编译并打包成 .app
Resources/Info.plist          应用配置（regular 激活策略、版本号）
Resources/AppIcon.icns         应用图标
tools/make_icon.swift          应用图标生成脚本（菜单栏用系统 SF Symbol）
Sources/SwitchBooster/
  main.swift                   入口、NSStatusItem、NSPopover、NSWindow
  ContentView.swift            SwiftUI 界面
  Booster.swift                开启/关闭/监控逻辑
  ClashClient.swift            Unix socket API 封装
  SystemConfig.swift           只读系统网络配置快照与自检
```

## 常见问题

**按 ⌘Q 退不出去**
纯代码 AppKit 应用默认没有主菜单，⌘Q 的快捷键绑定来自应用菜单里的「退出」项，主菜单缺失时系统不会把 ⌘Q 映射到 `terminate:`。v1.0.6 起已手动创建主菜单（含「关于」「退出 Switch Booster」「窗口」菜单），⌘Q 可正常退出并自动恢复 Clash 运行时参数。

**「Apple 无法验证 SwitchBooster.app 是否包含可能危害 Mac 安全或泄漏隐私的恶意软件」是中毒了吗**
不是。这是 Gatekeeper 对未公证应用的固定措辞，含义是「Apple 没有验证过这个开发者」，不是「扫描出了恶意软件」。本项目无 Developer ID 签名、无 Apple 公证，只有 ad-hoc 签名。想跳过提示：右键 → 打开；或 系统设置 → 隐私与安全性 → 仍要打开；或执行 `xattr -cr /Applications/SwitchBooster.app` 移除 quarantine 属性。不放心可以直接看源码，或本地 `./build.sh` 自行编译。

**面板显示「Clash Verge 未就绪，请手动打开后重试」**
应用会自动发现 Clash Verge 内核的 Unix socket：先读 `clash-verge.yaml` 里的 `external-controller-unix`，再试系统临时目录 `NSTemporaryDirectory()/verge-mihomo.sock`，最后才是旧版的 `/tmp/verge/verge-mihomo.sock`，并且只接受能真实响应 `/version` 的 socket（不会误选残留的死 socket）。新版 Clash Verge Rev 已改用临时目录路径，旧版写死 `/tmp/verge` 会导致一直显示未就绪，v1.0.5 起已修复。

**面板显示「Clash Verge 未运行」**
应用会自动 `open -a "Clash Verge"` 启动它；若路径不是 `/Applications/Clash Verge.app`，改 `ClashClient.swift` 里的 `appPath`。

**混合端口不是 7897**
改 `ClashClient.swift` 的 `mixedPort`，并同步 Switch 里的端口。

**Switch 显示连不上网**
确认 Switch 与 Mac 同网段、Mac 防火墙允许 Clash Verge 接受传入连接、Clash Verge 已打开 Allow LAN。

**关闭后为什么 Switch 还能用代理**
应用只恢复 Mac 侧运行状态；如果你启动应用前 Clash Verge 本来就是 `allow-lan=true` / `global`，它会按「恢复启动前状态」的定义保持原样。想彻底断掉，在 Switch 上关闭 Proxy Settings。

## License

MIT
