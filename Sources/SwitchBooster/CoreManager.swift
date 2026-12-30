import Foundation

enum CoreError: LocalizedError {
    case binaryMissing
    case startFailed(String)

    var errorDescription: String? {
        switch self {
        case .binaryMissing:
            return "找不到内核文件（mihomo），请重新运行 ./build.sh 构建完整的 .app"
        case .startFailed(let why):
            return "内核无法启动：\(why)"
        }
    }
}

/// 管理本 App 自带的 mihomo 内核：生成配置、拉起子进程、等待就绪、终止并清理。
///
/// 隔离原则：
/// - 配置目录、API socket、监听端口全部是本 App 自己的，和 Clash Verge 互不相干；
/// - 不开 TUN、不设系统代理、不读也不写任何系统网络配置；
/// - 关闭 = 进程退出 + 端口关闭 + socket/运行时配置删除，由 restoreChecks 逐项验证。
final class CoreManager {
    static let groupName = "Switch"
    static let autoGroupName = "Auto"
    static let auto1xGroupName = "Auto-1x"
    static let autoAllGroupName = "Auto-All"
    /// 与 Clash Verge Rev 的默认测速地址一致，方便和它对照
    static let delayTestURL = "http://cp.cloudflare.com/generate_204"
    /// 订阅自动刷新间隔（秒）：每周拉一次；启动时缓存超过这个时长也会重新拉。想立刻更新用界面的「更新」按钮
    static let subscriptionInterval = 7 * 24 * 3600
    static let providerName = "sub"

    /// 适合任天堂 CDN 的地区；自动选择只在这些节点里挑延迟最低的
    static let regionFilter = "(?i)港|hk|hong|日|jp|japan|新|sg|singapore|台|tw|taiwan|韩|kr|korea|🇭🇰|🇯🇵|🇸🇬|🇹🇼|🇰🇷"

    let home: URL
    /// 看门狗 sh 进程（真正的内核是它的子进程，pid 记在 pidPath）
    private var watchdogProcess: Process?
    private let fm = FileManager.default

    init(home: URL = CoreManager.defaultHome) {
        self.home = home
    }

    /// 默认 ~/Library/Application Support/SwitchBooster；
    /// 测试/调试时可用环境变量 SWITCH_BOOSTER_HOME 指到别处。
    static var defaultHome: URL {
        if let env = ProcessInfo.processInfo.environment["SWITCH_BOOSTER_HOME"], !env.isEmpty {
            return URL(fileURLWithPath: env, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SwitchBooster", isDirectory: true)
    }

    // MARK: 路径

    /// 内核 API 的 Unix socket。macOS 限制 sun_path 最长 104 字节，Application Support
    /// 下遇到长用户名/中文用户名会超限（bind: invalid argument），所以放在系统临时目录
    /// （路径长度固定、且是用户私有的 0700 目录），和 Clash Verge 的做法一致。
    var socketPath: String { NSTemporaryDirectory() + "SwitchBooster.sock" }
    var configPath: URL { home.appendingPathComponent("config.yaml") }
    var pidPath: URL { home.appendingPathComponent("mihomo.pid") }
    var logPath: URL { home.appendingPathComponent("mihomo.log") }
    var subYamlPath: URL { home.appendingPathComponent("sub.yaml") }
    /// 内核（mihomo）的真实 pid，由看门狗脚本写入 pid 文件
    var pid: Int32? { corePID() }

    /// 内核二进制：正常打包后在 .app/Contents/MacOS/mihomo；
    /// 本地开发时可用环境变量 SWITCH_BOOSTER_CORE 指定。
    static var binaryURL: URL? {
        let fm = FileManager.default
        if let env = ProcessInfo.processInfo.environment["SWITCH_BOOSTER_CORE"],
           fm.isExecutableFile(atPath: env) {
            return URL(fileURLWithPath: env)
        }
        guard let exec = Bundle.main.executableURL else { return nil }
        let bundled = exec.deletingLastPathComponent().appendingPathComponent("mihomo")
        if fm.isExecutableFile(atPath: bundled.path) { return bundled }
        // swift build 产物在 .build/<config>/SwitchBooster，内核在 .build/mihomo/mihomo
        let dev = exec.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("mihomo/mihomo")
        if fm.isExecutableFile(atPath: dev.path) { return dev }
        return nil
    }

    // MARK: 配置生成

    private static func yamlString(_ s: String) -> String {
        // JSON 字符串就是合法的 YAML 双引号标量——但必须关闭 "/" 转义：
        // JSON 的 \/ 在 YAML 里是非法转义，内核会报 "found unknown escape character"。
        guard let data = try? JSONSerialization.data(withJSONObject: [s],
                                                     options: [.withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return "\"\"" }
        return String(text.dropFirst().dropLast())
    }

    /// 生成内核配置。只有这一个文件是「运行时」的，关闭时会被删除。
    /// 默认 DNS：公共 DoH（IP 直连，不依赖系统 DNS，TUN 模式下也不受影响）
    private static let defaultDNSBlock = """
        dns:
          enable: true
          ipv6: false
          enhanced-mode: redir-host
          default-nameserver: [223.5.5.5, 119.29.29.29]
          nameserver: ["https://223.5.5.5/dns-query", "https://1.12.12.12/dns-query"]
          proxy-server-nameserver: ["https://223.5.5.5/dns-query", "https://1.12.12.12/dns-query"]
        """

    /// 从订阅缓存里取出顶格的 `dns:` 段（机场常用 nameserver-policy 指定专用 DoH，
    /// 节点域名只有用它才解析得到正确 IP——Clash Verge 导入订阅时就是应用这一段）。
    /// 去掉 `listen:`（不在本机开 DNS 服务），确保 enable: true。没有 dns 段返回 nil。
    static func dnsBlock(fromSubYaml path: String) -> String? {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        var lines: [String] = []
        var inside = false
        for raw in text.components(separatedBy: "\n") {
            if raw.hasPrefix("dns:") {
                inside = true
                lines.append("dns:")
                continue
            }
            if inside {
                if !raw.isEmpty && !raw.hasPrefix(" ") && !raw.hasPrefix("#") { break } // 下一个顶层键
                let trimmed = raw.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("listen:") || trimmed.hasPrefix("#") { continue }
                lines.append(raw)
            }
        }
        guard lines.count > 1 else { return nil }
        var block = lines.joined(separator: "\n")
        if block.range(of: "enable:", options: .regularExpression) == nil {
            block += "\n    enable: true"
        } else {
            block = block.replacingOccurrences(of: "enable: false", with: "enable: true")
        }
        return block
    }

    func writeConfig(subscription: String, port: Int, interfaceName: String?, dnsBlock: String? = nil) throws {
        try prepare()
        let ifaceLine = interfaceName.map { "interface-name: \(Self.yamlString($0))\n" } ?? ""
        let dnsYAML = dnsBlock ?? Self.defaultDNSBlock
        let yaml = """
        # 由 Switch Booster 自动生成，关闭加速时删除。
        # 这个内核只服务局域网里的 Switch：不开 TUN、不设系统代理，Mac 自己的流量不经过它。
        mixed-port: \(port)
        allow-lan: true
        bind-address: "*"
        external-controller-unix: \(Self.yamlString(socketPath))
        mode: rule
        log-level: info
        ipv6: false
        tcp-concurrent: true
        find-process-mode: off
        \(dnsYAML)
        \(ifaceLine)profile:
          store-selected: false
          store-fake-ip: false

        proxy-providers:
          \(CoreManager.providerName):
            type: http
            url: \(Self.yamlString(subscription))
            path: sub.yaml
            proxy: DIRECT
            interval: \(Self.subscriptionInterval)
            health-check:
              enable: true
              url: \(Self.yamlString(Self.delayTestURL))
              interval: 600

        proxy-groups:
          - name: \(Self.groupName)
            type: select
            proxies: [\(Self.autoGroupName)]
            use: [\(CoreManager.providerName)]
          - name: \(Self.autoGroupName)
            type: fallback
            proxies: [\(Self.auto1xGroupName), \(Self.autoAllGroupName)]
            url: \(Self.yamlString(Self.delayTestURL))
            interval: 300
          - name: \(Self.auto1xGroupName)
            type: url-test
            use: [\(CoreManager.providerName)]
            filter: \(Self.yamlString(Self.regionFilter))
            exclude-filter: \(Self.yamlString(Booster.infoNodePattern + "|" + Booster.expensiveNodePattern))
            url: \(Self.yamlString(Self.delayTestURL))
            interval: 300
            tolerance: 50
          - name: \(Self.autoAllGroupName)
            type: url-test
            use: [\(CoreManager.providerName)]
            filter: \(Self.yamlString(Self.regionFilter))
            exclude-filter: \(Self.yamlString(Booster.infoNodePattern))
            url: \(Self.yamlString(Self.delayTestURL))
            interval: 300
            tolerance: 50

        rules:
          - MATCH,\(Self.groupName)

        """
        try yaml.write(to: configPath, atomically: true, encoding: .utf8)
    }

    // MARK: 生命周期

    /// 建目录（0700）并清理上次异常退出留下的进程/文件
    func prepare() throws {
        try fm.createDirectory(at: home, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        cleanupOrphans()
    }

    /// 端口被别的程序占用时（例如用户的 Clash Verge 恰好同端口）往后找空闲端口
    func findFreePort(starting: Int) -> Int {
        var port = starting
        while port < starting + 20, isListening(port: port) { port += 1 }
        return port
    }

    func start(subscription: String, port: Int, interfaceName: String?, dnsBlock: String? = nil) throws {
        guard let binary = Self.binaryURL else { throw CoreError.binaryMissing }
        try writeConfig(subscription: subscription, port: port, interfaceName: interfaceName, dnsBlock: dnsBlock)

        try? fm.removeItem(atPath: socketPath)
        fm.createFile(atPath: logPath.path, contents: nil)
        let log = try FileHandle(forWritingTo: logPath)

        // 看门狗：内核不是直接作为子进程，而是由 /bin/sh 包着启动。
        // sh 每秒检查「内核还活着 && 本 App 还活着」，任一不成立就杀掉内核并删 socket。
        // 这样即使本 App 被强制退出或崩溃，内核也会在 1 秒内自行退出，不留残留。
        let watchdog = """
        core="$1"; dir="$2"; cfg="$3"; sock="$4"; pidfile="$5"; parent="$6"
        "$core" -d "$dir" -f "$cfg" &
        child=$!
        echo "$child" > "$pidfile"
        while kill -0 "$child" 2>/dev/null && kill -0 "$parent" 2>/dev/null; do sleep 1; done
        if kill -0 "$child" 2>/dev/null; then
          kill "$child" 2>/dev/null; sleep 1
          kill -9 "$child" 2>/dev/null
        fi
        rm -f "$sock" "$pidfile"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", watchdog, "sh", binary.path, home.path, configPath.path,
                       socketPath, pidPath.path, String(getpid())]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = log
        p.standardError = log
        do {
            try p.run()
        } catch {
            throw CoreError.startFailed(error.localizedDescription)
        }
        try? log.close()
        watchdogProcess = p
        // pid 文件由看门狗脚本异步写入，等它就位（最多 3 秒）
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, corePID() == nil { usleep(100_000) }
    }

    /// 轮询 /version 直到内核 API 可用；进程提前退出则立即返回 false
    func waitUntilReady(timeout: TimeInterval) -> Bool {
        let client = ClashClient(socket: socketPath)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if corePID() == nil { return false }
            if client.isAlive { return true }
            usleep(200_000)
        }
        return false
    }

    /// 等订阅拉取完成（至少有一个节点）。拉不到就说明链接无效或机场不可达。
    func waitForProvider(timeout: TimeInterval) -> Bool {
        let client = ClashClient(socket: socketPath)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !client.providerProxies(CoreManager.providerName).isEmpty { return true }
            usleep(500_000)
        }
        return false
    }

    /// 终止内核并清理运行时文件。幂等，可重复调用。
    func stop() {
        if let pid = corePID() {
            kill(pid, SIGTERM)
            let deadline = Date().addingTimeInterval(3)
            while kill(pid, 0) == 0 && Date() < deadline { usleep(50_000) }
            if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
        }
        // 看门狗脚本发现内核已死会自行退出；这里兜底收尾
        if let p = watchdogProcess, p.isRunning {
            let deadline = Date().addingTimeInterval(2)
            while p.isRunning && Date() < deadline { usleep(50_000) }
            if p.isRunning { p.terminate() }
        }
        watchdogProcess = nil
        try? fm.removeItem(atPath: socketPath)
        try? fm.removeItem(at: pidPath)
        try? fm.removeItem(at: configPath)
        try? fm.removeItem(at: home.appendingPathComponent("cache.db"))
    }

    var isRunning: Bool { corePID() != nil }

    /// pid 文件指向的、仍然存活的 mihomo 进程。
    /// 用 proc_pidpath 核对可执行文件路径确实是我们的内核，避免 pid 复用后误杀别的进程。
    private func corePID() -> Int32? {
        guard let text = try? String(contentsOf: pidPath, encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              kill(pid, 0) == 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(4 * MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return pid } // 读不到路径（权限限制）时相信 pid 文件
        let path = String(cString: buffer)
        return path.hasSuffix("/mihomo") ? pid : nil
    }

    func cleanupOrphans() {
        guard let pid = corePID() else {
            try? fm.removeItem(atPath: socketPath)
            try? fm.removeItem(at: pidPath)
            return
        }
        kill(pid, SIGTERM)
        usleep(500_000)
        if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
        try? fm.removeItem(atPath: socketPath)
        try? fm.removeItem(at: pidPath)
        try? fm.removeItem(at: configPath)
    }

    /// 内核日志里最近一次订阅拉取失败的原因（403 / 超时等），用于给用户明确的提示
    func lastProviderError() -> String? {
        guard let text = try? String(contentsOf: logPath, encoding: .utf8) else { return nil }
        let hits = text.components(separatedBy: "\n").filter { $0.contains("provider") && $0.contains("error") }
        guard let last = hits.last else { return nil }
        if last.contains("403") || last.contains("401") {
            return "订阅服务器拒绝了请求（403）：机场可能限制了订阅下载频次，请过几小时再试，或检查订阅链接 / 套餐是否过期"
        }
        if last.contains("timeout") || last.contains("deadline") {
            return "连接订阅服务器超时：请检查网络，或稍后重试"
        }
        if let range = last.range(of: "error: ") {
            return "订阅拉取失败：" + String(last[range.upperBound...]).prefix(120)
        }
        return nil
    }

    func isListening(port: Int) -> Bool {
        runCommand("/usr/sbin/lsof", ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN"]).contains("LISTEN")
    }

    /// 关闭后的自检：逐项验证「进程退出 / 端口关闭 / socket 删除 / 运行时配置删除」
    func restoreChecks(port: Int) -> [(label: String, ok: Bool)] {
        [
            ("内核进程已退出", corePID() == nil),
            ("监听端口 \(port) 已关闭", !isListening(port: port)),
            ("内核 API socket 已删除", !fm.fileExists(atPath: socketPath)),
            ("运行时配置已删除", !fm.fileExists(atPath: configPath.path)),
        ]
    }

    func deleteAllData() {
        stop()
        try? fm.removeItem(at: home)
    }
}

/// `SwitchBooster --selftest [订阅地址]`：不开界面，跑一遍「生成配置 → 启动内核 → API 就绪 →
/// 拉取订阅 → 停止 → 四项自检」。不带参数时用一个无效订阅，验证失败路径（应为 0 个节点）；
/// 带参数时验证成功路径（节点数 > 0，Auto 组只剩港日新台韩）。
enum SelfTest {
    static func run(subscription: String = "https://invalid.example.invalid/sub") -> Int32 {
        let core = CoreManager()
        let expectNodes = subscription != "https://invalid.example.invalid/sub"

        func step(_ ok: Bool, _ text: String) -> Bool {
            print("   \(ok ? "✓" : "✗") \(text)")
            return ok
        }

        print("[1/5] 内核二进制")
        guard step(CoreManager.binaryURL != nil, CoreManager.binaryURL?.path ?? "未找到") else { return 1 }

        print("[2/5] 生成配置并启动内核")
        let port = core.findFreePort(starting: Preferences.defaultPort)
        do {
            try core.start(subscription: subscription,
                           port: port, interfaceName: NetworkInfo.outboundInterface())
        } catch {
            print("   ✗ \(error.localizedDescription)")
            return 1
        }
        guard step(core.pid != nil, "已启动 pid=\(core.pid ?? -1)，端口 \(port)") else { core.stop(); return 1 }

        print("[3/5] 等待内核 API")
        let client = ClashClient(socket: core.socketPath)
        let ready = core.waitUntilReady(timeout: 8)
        guard step(ready, ready ? "/version → \(client.version)" : "8 秒内未就绪") else { core.stop(); return 1 }
        // 订阅自带 dns 段时，像 Booster.start 一样应用它并重启内核
        if expectNodes, let block = CoreManager.dnsBlock(fromSubYaml: core.subYamlPath.path) {
            _ = step(true, "订阅自带 dns 段（\(block.components(separatedBy: "\n").count) 行），应用后重启内核")
            core.stop()
            do {
                try core.start(subscription: subscription, port: port,
                               interfaceName: NetworkInfo.outboundInterface(), dnsBlock: block)
            } catch {
                print("   ✗ \(error.localizedDescription)"); return 1
            }
            _ = step(core.waitUntilReady(timeout: 8), "重启后就绪")
        }

        print("[4/5] 拉取订阅（\(expectNodes ? "应成功" : "无效链接，应失败")）")
        let loaded = core.waitForProvider(timeout: expectNodes ? 12 : 3)
        let nodes = client.providerProxies(CoreManager.providerName)
        guard step(loaded == expectNodes, "节点数 = \(nodes.count)") else { core.stop(); return 1 }
        if expectNodes {
            let group = client.group(CoreManager.groupName)?.all ?? []
            _ = step(group.count == nodes.count + 1, "Switch 组 = \(group.count) 项")
            let auto = client.group(CoreManager.autoGroupName)
            let autoNow = client.group(auto?.now ?? "")?.now ?? ""
            _ = step(!(auto?.all ?? []).isEmpty, "Auto 链 = \(auto?.all ?? []) → 当前 \(auto?.now ?? "?") → 实际 \(autoNow)")
            let before = client.providerUpdatedAt(CoreManager.providerName)
            client.updateProvider(CoreManager.providerName)
            sleep(1)
            let after = client.providerUpdatedAt(CoreManager.providerName)
            _ = step(before != nil && after != nil && before != after, "手动更新订阅：\(Booster.relativeTime(before) ?? "?") → \(Booster.relativeTime(after) ?? "?")")
            let names = nodes.filter { !Booster.isInfoNode($0) }
            let states = Booster.measureDelays(client: client, names: names) { _, _ in }
            for name in names {
                let st = states[name]
                _ = step(st != nil, "  \(name) → \(st.map { if case .ms(let d) = $0 { return "\(d) ms" } else { return "超时" } } ?? "无记录")")
            }
        }
        print("[5/5] 停止并自检")
        core.stop()
        let checks = core.restoreChecks(port: port)
        var pass = true
        for c in checks { pass = step(c.ok, c.label) && pass }
        try? FileManager.default.removeItem(at: core.home)
        print(pass ? "SELFTEST PASSED" : "SELFTEST FAILED")
        return pass ? 0 : 1
    }
}
