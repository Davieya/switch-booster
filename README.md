# Switch Booster

一个 macOS 桌面应用，让 Nintendo Switch 2 的 eShop / 游戏下载走你自己机场（VPN 套餐）的节点。

**它是一个完全独立的 App**：自带开源代理内核 mihomo（Clash Verge 用的同一款），启动时作为子进程拉起，关闭时退出。不需要安装 Clash Verge，也不和 Clash Verge 发生任何关系——两者可以同时开着，各用各的，只是订阅链接可以是同一个。

## 它做什么 / 不做什么

| | |
|---|---|
| ✅ 自己监听一个端口，Switch 把代理指向这台 Mac 即可走机场节点 | 
| ✅ 导入机场订阅（Clash 订阅 / base64 节点列表都行），自动选港日新台韩里延迟最低的节点；每个节点显示延迟，一键测速，按延迟排序手动切换 |
| ✅ 实时显示 Switch 的下载速率、连接数、累计下载 |
| ❌ 不修改系统代理、DNS、路由、防火墙、IP 转发、登录项、launchd |
| ❌ 不开 TUN、不设系统代理，Mac 自己的流量不经过它 |
| ❌ 不读写 Clash Verge 的任何配置和运行时状态 |
| ❌ 不加速联机对战——Switch 联机的 UDP / P2P 不走 HTTP 代理，这个 App 只对下载 / 商店 / 系统更新有效 |

## 下载

去 [Releases](https://github.com/Davieya/switch-booster/releases) 下载 **`SwitchBooster.dmg`**，把 `SwitchBooster` 拖进「应用程序」。

首次打开会被 Gatekeeper 拦（「Apple 无法验证…」）：本项目没有 Apple 开发者账号，只有 ad-hoc 签名，这是对所有未公证应用的固定提示，不是检测到恶意软件。处理方式：

- **macOS 15 Sequoia 及以后**：系统设置 → 隐私与安全性 → 拉到底 → 「仍要打开」
- **macOS 14 及以前**：右键 App → 打开；或同上走系统设置

Release 在 GitHub Actions 的 arm64 runner 上构建，适用 Apple Silicon。Intel Mac 请按下面「从源码构建」自己编译（`build.sh` 会自动选 amd64 内核）。

## 使用

### 第一次（只做一次）

1. 打开 App，粘贴你的**机场订阅链接**——和你在 Clash Verge 里用的是同一个。如果本机装了 Clash Verge Rev，可以直接点「从 Clash Verge 导入」，App 只读取它已保存的订阅链接，不做别的。
2. 点「保存」。

### 日常

1. 点「一键开启加速」。App 会拉起内核、拉取订阅节点、验证通过后进入「加速中」。
   - 如果代理地址和上次一样，界面会直接告诉你「Switch 上不用改」。
   - 开启后会自动测一轮节点延迟；每个节点都显示延迟，也可以随时点「测速」。
2. 界面会显示一个大号的**服务器地址**（这台 Mac 的局域网 IP）和**端口**。在 Switch 上：  
   设置 → 互联网 → 互联网设置 → 选择当前 Wi-Fi → 更改设置 → 代理服务器设置 → 开启 → 填入地址和端口 → 保存 → 连接测试。
   - 超过 20 秒还没检测到 Switch，界面会自动展开「连不上？按顺序检查」。
3. Switch 连上后，界面会显示「Switch 已连接」和实时下载速率；看到「任天堂 CDN」标记说明流量确实在走代理。
4. 用完点「关闭并恢复」，或者直接关窗口 / Cmd+Q。App 会停掉内核，并逐项自检显示结果。

Switch 上的代理设置只需填一次。下次开启加速后 IP 和端口不变的话就不用再动。

### 从机场网站一键导入

App 注册了 `clash://install-config?url=…` 和 `switchbooster://install-config?url=…` 两个链接 scheme。机场网站上的「一键导入 Clash」按钮点下去，系统会让你选择用哪个 App 打开，选 Switch Booster 即可，订阅链接会自动填好，确认后保存。

## 关闭之后，电脑是什么状态

这是本项目最重要的承诺，所以说清楚**能保证什么、会留下什么**：

**能保证，并且每次关闭都会验证：**

- 内核进程已退出
- 监听端口已关闭
- 内核 API 的 socket 文件已删除
- 运行时配置文件已删除

这四项显示在关闭后的「已恢复」卡片里。任何一项没通过会用橙色标出。

**全程不碰的东西：** 系统代理、DNS、路由表、防火墙规则、IP 转发、网络共享、登录项、launchd，以及 Clash Verge 的任何文件和进程。代码里没有任何调用这些的命令（可以直接审查 [ClashClient.swift](Sources/SwitchBooster/ClashClient.swift)、[CoreManager.swift](Sources/SwitchBooster/CoreManager.swift)）。

**会留在电脑上的（只是 App 自己的数据，对电脑运行零影响）：**

- `~/Library/Application Support/SwitchBooster/preferences.json`——你的订阅链接和节点偏好，权限 0600。这是为了让下次打开还能一键。点界面底部的「清除数据」会删掉整个目录。
- 同目录下的 `sub.yaml`（订阅缓存）和 `mihomo.log`（内核日志，排错用）。
- 如果 macOS 防火墙是开着的，第一次监听时系统会弹「是否允许传入连接」，点允许后是 **macOS 自己**记一条防火墙例外，不是本 App 写的。防火墙默认关闭，大多数用户不会遇到。

**被强制退出或崩溃也不会留进程：** 内核由一个看门狗脚本包着启动，脚本每秒检查「本 App 是否还活着」，App 一消失（包括 Force Quit、崩溃）就在 1 秒内结束内核并删掉 socket。下次启动时还有一道兜底清理。

### 卸载

把 App 拖进废纸篓不会自动删除上面那个数据目录（macOS 的惯例，Clash Verge 也一样）。想彻底清理，二选一：

1. 卸载前在 App 里点一次「清除数据」，再删 App；
2. 或者直接删除 `~/Library/Application Support/SwitchBooster` 文件夹。

无论哪种，系统网络设置都不会有任何残留，因为本 App 从未修改过它们。

## 和 Clash Verge 同时使用

很多人平时用 Clash Verge 给 Mac 自己上网。两者完全独立：不同端口（默认 17897 vs 7897）、不同 socket、不同配置目录。Clash Verge 开不开、什么模式、开不开 TUN，都不影响本 App。

两边可以同时开着：Mac 自己的流量只经过 Clash Verge，Switch 的流量只经过本 App，不会出现代理套代理。

如果 Clash Verge 开了 **TUN 模式**：本 App 生成的内核配置会绑定物理网卡出站（`interface-name`），绕开 TUN 的路由，避免代理套代理。

**注意流量额度**：Switch 走的是你机场套餐里的节点，下载一个 10 GB 的游戏就消耗 10 GB 额度。两个 App 用同一个订阅、从同一个 IP 连出去，机场一般算作一台设备。

## 从源码构建

需要 macOS 13+ 与 Xcode / Swift 6 命令行工具，无第三方 Swift 依赖。

```bash
git clone https://github.com/Davieya/switch-booster.git
cd switch-booster
./build.sh
```

`build.sh` 做三件事：`swift build`；下载固定版本（v1.19.36，sha256 校验）的 mihomo 内核到 `.build/mihomo/`；打包并 ad-hoc 签名成 `SwitchBooster.app`。

> 国内网络从 GitHub 下载内核可能很慢。可以自己下载 `mihomo-darwin-arm64-v1.19.36.gz`（或 amd64-compatible 版），解压后重命名为 `.build/mihomo/mihomo` 并 `chmod +x`，`build.sh` 检测到文件存在就会跳过下载。

构建完可以跑一遍无界面自测，验证内核管理逻辑（生成配置 → 启动 → API 就绪 → 拉订阅 → 停止 → 四项恢复检查）：

```bash
SwitchBooster.app/Contents/MacOS/SwitchBooster --selftest                      # 无效订阅，验证失败路径
SwitchBooster.app/Contents/MacOS/SwitchBooster --selftest https://你的订阅地址   # 真实订阅，验证成功路径
```

## 原理

```
Switch ──HTTP 代理──> Mac:17897 ──┐
                                  ├─ mihomo 内核（本 App 的子进程）
Mac 自己的流量 ──✗ 不经过──>       ┘──> 机场节点 ──> 任天堂 CDN
```

内核配置由 App 在运行时生成（见 `CoreManager.writeConfig`），核心是：`allow-lan: true` 对局域网开放；`proxy-providers` 直接吃机场订阅；一个 `url-test` 组在港日新台韩节点里自动选延迟最低的，外面套一个 `select` 组让用户手动覆盖；`MATCH,Switch` 把进来的流量全部交给这个组。不使用 GEOIP 规则，所以不需要 geo 数据文件。

App 与内核之间通过 Unix socket 上的 HTTP API 通信（`/connections` 读速率、`/proxies` 切节点、`/providers/proxies` 验证订阅）。这个 socket 不需要 secret——mihomo 对 Unix socket 不做鉴权，文件本身放在用户私有的临时目录里。

## 常见问题

**开启后提示「订阅里没有拉到任何节点」**
订阅链接不对、机场服务器暂时不可达，或者机场限制了访问来源。检查链接后点「修改订阅」重新粘贴。

**Switch 上连接测试失败**
Switch 是直接连 Mac 的局域网 IP 的，所以按顺序检查：
1. Switch 和 Mac 连的是**同一个 Wi-Fi**（不能是访客网络——访客网络通常是另一个网段，而且默认开着 AP 隔离）；
2. 路由器没开 **AP 隔离**（也叫「客户端隔离 / 无线隔离」）——它禁止无线设备互访，Switch 能上网但「看不见」Mac；
3. Switch 上填的 IP 和端口与界面显示的一致；
4. macOS 防火墙允许了内核的传入连接。

**Mac 的 IP 变了怎么办**
Switch 上的代理地址是手填的，App 无法替你改 Switch 的设置，只能在界面提醒（开启中每 2 秒检测；下次启动时也会和上次填的 IP 比对）。根治办法是在路由器里给这台 Mac 做 **DHCP 静态绑定**（路由器后台一般叫「静态 IP / IP 保留 / 地址保留」），之后 IP 不再变化，Switch 上填一次即可。

**端口不是 17897**
默认 17897。如果被别的程序占用，App 会自动往后找空闲端口并在界面上显示——以界面显示的为准填到 Switch 里。

**关了加速之后 Switch 还能上网吗**
不能（除非你关掉 Switch 上的代理设置）。这是预期行为：关掉加速 = Mac 上不再有任何代理服务。

**Intel Mac 能用吗**
需要自己从源码构建。`build.sh` 会按 `uname -m` 选对应的内核。

## 项目结构

```
Package.swift                  SwiftPM 清单
build.sh                       编译 + 下载内核 + 打包 .app
Resources/Info.plist           应用配置
Resources/AppIcon.icns         应用图标
tools/make_icon.swift          图标生成脚本
Sources/SwitchBooster/
  main.swift                   入口、主菜单、关窗口即退出；--selftest 自测
  ContentView.swift            SwiftUI 界面
  Booster.swift                状态机：开启 / 关闭 / 监控 / Switch 检测
  CoreManager.swift            内核子进程管理（含看门狗）、配置生成、恢复自检
  ClashClient.swift            内核 Unix socket API 封装
  NetworkInfo.swift            只读获取本机 IP / 网卡
  Preferences.swift            订阅与偏好的本机存储；从 Clash Verge 只读导入
design/
  mockup.html                 界面设计稿（全部状态）
  design-spec.md              设计规范：色板、字号、组件、文案、交互规则
  png/                        设计稿导出图
```

## 许可证

本 App 代码以 MIT 许可发布。打包进去的 [mihomo](https://github.com/MetaCubeX/mihomo) 内核以 GPL-3.0 许可发布，其源码见上游仓库；分发本 App 时请保留此声明。

## Windows 版

同一个仓库的 [windows/](windows/) 目录是 Windows 版（Go 编写，单文件 `SwitchBooster-windows-amd64.exe`，内嵌同款 mihomo 内核）。和 macOS 版功能一致：自带内核、导入订阅、自动测速、关闭后恢复、不碰系统网络设置。v2.2.0 起节点测速方式与 macOS 版对齐（与 Clash Verge 相同的并发与超时规则、每节点实测延迟、配色一致），订阅每 7 天自动刷新，也可在面板里点「更新」立即刷新；若订阅自带 DNS 配置，会像 macOS 版一样自动应用。

- 界面在本机浏览器里打开（托盘图标 → 「打开面板」），关闭浏览器标签页不会停止加速，托盘右键「退出」或页面里的「退出」才会
- 首次运行会在 `%LOCALAPPDATA%\SwitchBooster\` 释放内核和保存订阅；「清除数据」会删掉整个目录
- Windows Defender 防火墙会在内核监听时弹「允许访问」：点「允许」并勾选「专用网络」
- 未签名的 exe 首次运行会被 SmartScreen 拦：点「更多信息 → 仍要运行」
- 不支持 Clash Verge 的 TUN 模式绕行（Windows 版不绑定网卡），Clash Verge 只开系统代理时无影响

在 macOS / Linux 上交叉编译：`cd windows && ./build.sh`（需要 Go 1.23+）。
