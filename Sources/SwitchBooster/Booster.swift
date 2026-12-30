import Foundation
import AppKit
import Combine

/// 关闭后自检的一行
struct CheckLine: Identifiable {
    let id = UUID()
    let label: String
    let ok: Bool
}

/// 节点延迟
enum DelayState: Equatable {
    case ms(Int)
    case timeout
}

/// 界面状态机 + 加速编排。
///
/// 开启：生成配置 → 拉起自带内核 → 等 API 就绪 → 验证订阅拉到节点 → 开始监控。
/// 关闭：终止内核 → 四项自检（进程/端口/socket/运行时配置）→ 回到待机。
/// 全程不碰 Clash Verge，不碰任何系统网络配置。
final class Booster: ObservableObject {
    enum Phase: Equatable { case needsSubscription, idle, starting, running, stopping }

    @Published var phase: Phase = .idle
    @Published var message = ""
    @Published var macIP = "-"
    @Published var port = Preferences.defaultPort
    @Published var switchIP = "未检测到"
    @Published var connectionCount = 0
    @Published var rateMBs = 0.0
    @Published var rateMbps = 0.0
    @Published var totalMB = 0.0
    @Published var nodeNames: [String] = []
    @Published var currentNode = CoreManager.autoGroupName
    /// Auto 组当前实际选中的节点（用于下拉框里显示「Auto · 香港 01」）
    @Published var autoNode = ""
    /// 每个节点的延迟（ms）；timeout 表示测过但不通
    @Published var delays: [String: DelayState] = [:]
    @Published var testing = false
    @Published var exitIP = "-"
    @Published var restoreLines: [CheckLine] = []
    @Published var restorePassed = false
    /// 开启失败的原因，非空时界面显示橙色错误卡
    @Published var errorText: String?
    @Published var clashVergeProfiles: [(name: String, url: String)] = []
    /// 本次开启后代理地址（IP:端口）和上次一样 → Switch 上不用改
    @Published var addressUnchanged = false
    /// Switch 的连接里出现了任天堂域名 → 说明流量真的是在走代理
    @Published var nintendoTraffic = false
    /// 开启超过 20 秒还没检测到 Switch → 展开排查步骤
    @Published var showTroubleshoot = false
    /// 订阅里的套餐信息伪节点（「剩余流量：xx GB」「套餐到期：…」）
    @Published var subscriptionInfo: [String] = []
    /// 本次会话的速率峰值，进度条按它自适应
    @Published var peakRate: Double = 0
    /// 通过 clash://install-config?url= 链接传入、等待用户确认的订阅
    @Published var pendingSubscriptionURL = ""
    /// 「订阅更新于 X 前」，nil 表示未知
    @Published var subscriptionUpdated: String?
    @Published var updatingSubscription = false

    var isBusy: Bool { phase == .starting || phase == .stopping }
    var isRunning: Bool { phase == .running }

    let core = CoreManager()
    private(set) var prefs = Preferences()
    private var client: ClashClient { ClashClient(socket: core.socketPath) }

    private let queue = DispatchQueue(label: "dev.davieya.SwitchBooster.monitor")
    private var timer: Timer?
    // 以下三个只在 queue 上访问
    private var previousDownloads: [String: Int64] = [:]
    private var totalBytes: Int64 = 0
    private var tick = 0
    private var knownSwitchIP: String?
    private var guideIP: String?
    private var runningSince: Date?

    /// 机场塞进订阅里的信息伪节点，不是真节点
    static let infoNodePattern = "(?i)剩余|到期|重置|过期|流量|官网|订阅|公告|expire|traffic|reset|update"

    static func isInfoNode(_ name: String) -> Bool {
        name.range(of: infoNodePattern, options: .regularExpression) != nil
    }

    /// 高倍率节点（下载扣多倍流量）：自动选择时优先避开，但没有别的可用节点时仍会退而使用
    static let expensiveNodePattern = "高倍率|\\[(?:[2-9]|\\d{2,})x\\]"

    /// 按 Clash Verge Rev（src/services/delay.ts 的 checkListDelay）的方式测速：
    /// 最多 10 个并发、节点之间随机错开 0–200ms、单节点超时 10 秒、超时重试一次、逐节点调内核接口。
    /// 不用内核自带的整组健康检查——它把全部节点一起并发，在热点等慢网络下会全部超时。
    @discardableResult
    static func measureDelays(client: ClashClient, names: [String],
                              progress: ((Int, Int) -> Void)? = nil) -> [String: DelayState] {
        let width = min(10, max(1, names.count))
        var result: [String: DelayState] = [:]
        let lock = NSLock()
        let group = DispatchGroup()
        let semaphore = DispatchSemaphore(value: width)
        for (index, name) in names.enumerated() {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                _ = semaphore.wait(timeout: .now() + 600)
                if index > 0 { usleep(UInt32.random(in: 0...200_000)) }
                var ms = client.providerDelay(provider: CoreManager.providerName, node: name,
                                              url: CoreManager.delayTestURL, timeoutMs: 10_000)
                if ms == nil {
                    ms = client.providerDelay(provider: CoreManager.providerName, node: name,
                                              url: CoreManager.delayTestURL, timeoutMs: 10_000)
                }
                lock.lock()
                result[name] = ms.map { DelayState.ms($0) } ?? .timeout
                lock.unlock()
                DispatchQueue.main.async { progress?(index + 1, names.count) }
                semaphore.signal()
                group.leave()
            }
        }
        group.wait()
        return result
    }

    init() {
        prefs = Preferences.load(from: core.home)
        core.cleanupOrphans()
        port = prefs.port
        clashVergeProfiles = ClashVergeImport.remoteProfiles()
        if let ip = NetworkInfo.primaryIPv4() { macIP = ip }
        if prefs.subscriptionURL.isEmpty {
            phase = .needsSubscription
            message = "首次使用：粘贴你的机场订阅链接（和 Clash Verge 里用的是同一个）"
        } else {
            phase = .idle
            message = "准备就绪"
            // 两次使用之间 Mac 的 IP 常会变（DHCP），启动时直接提醒，别等 Switch 连不上才发现
            if let ip = NetworkInfo.primaryIPv4(), !prefs.lastGuideIP.isEmpty,
               ip != prefs.lastGuideIP || port != prefs.lastGuidePort {
                let portText = port != prefs.lastGuidePort ? "，端口改为 \(port)" : ""
                message = "注意：Mac 的 IP 已从 \(prefs.lastGuideIP) 变为 \(ip)\(portText)。开启后请把 Switch 上的代理地址改为 \(ip):\(port)（建议在路由器里给这台 Mac 绑定固定 IP）"
            }
        }
    }

    private func onMain(_ block: @escaping () -> Void) {
        DispatchQueue.main.async(execute: block)
    }

    /// 处理 clash://install-config?url=… 或 switchbooster://install-config?url=… （机场网站的「一键导入」按钮）
    func handleIncomingURL(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(),
              ["clash", "switchbooster"].contains(scheme),
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let target = comps.queryItems?.first(where: { $0.name == "url" })?.value,
              target.hasPrefix("http") else { return }
        pendingSubscriptionURL = target
        guard !isBusy, !isRunning else { return }
        phase = .needsSubscription
        errorText = nil
        message = "已从链接收到订阅，确认无误后点「保存」"
    }

    /// 剪贴板里如果是一个 http(s) 链接就返回，用于「粘贴剪贴板里的链接」按钮
    func clipboardSubscriptionURL() -> String? {
        guard let s = NSPasteboard.general.string(forType: .string)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              s.hasPrefix("http://") || s.hasPrefix("https://"),
              !s.contains(" "), URL(string: s) != nil else {
            message = "剪贴板里不是链接"
            return nil
        }
        return s
    }

    // MARK: 订阅

    func saveSubscription(_ raw: String) {
        let url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard url.hasPrefix("http://") || url.hasPrefix("https://") else {
            message = "链接需要以 http:// 或 https:// 开头"
            return
        }
        prefs.subscriptionURL = url
        prefs.nodeName = ""
        prefs.save(to: core.home)
        phase = .idle
        errorText = nil
        message = "订阅已保存。点击「开启加速」时会自动验证"
    }

    func editSubscription() {
        guard !isBusy, !isRunning else { return }
        phase = .needsSubscription
        errorText = nil
        message = "粘贴新的订阅链接，或点「返回」取消"
    }

    func cancelEditSubscription() {
        guard phase == .needsSubscription, !prefs.subscriptionURL.isEmpty else { return }
        phase = .idle
        errorText = nil
        message = "准备就绪"
    }

    func clearAllData() {
        stopTimer()
        core.deleteAllData()
        prefs = Preferences()
        knownSwitchIP = nil
        nodeNames = []
        restoreLines = []
        errorText = nil
        delays = [:]
        totalMB = 0
        exitIP = "-"
        phase = .needsSubscription
        message = "已清除本 App 的全部数据"
    }

    /// 立即重新拉取订阅，然后重测一轮延迟
    func updateSubscription() {
        guard isRunning, !updatingSubscription else { return }
        updatingSubscription = true
        message = "正在更新订阅…"
        let client = self.client
        queue.async { [weak self] in
            guard let self else { return }
            client.updateProvider(CoreManager.providerName)
            _ = self.core.waitForProvider(timeout: 20)
            let updated = Self.relativeTime(client.providerUpdatedAt(CoreManager.providerName))
            self.onMain {
                self.updatingSubscription = false
                self.subscriptionUpdated = updated
                self.message = "订阅已更新，正在重新测试节点延迟…"
                self.testAllDelays()
            }
        }
    }

    /// RFC3339 →「3 分钟前 / 2 小时前 / 5 天前」
    static func relativeTime(_ rfc3339: String?) -> String? {
        guard let rfc3339 else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = f.date(from: rfc3339) ?? ISO8601DateFormatter().date(from: rfc3339) else { return nil }
        let sec = max(0, Int(Date().timeIntervalSince(date)))
        if sec < 60 { return "\(sec) 秒前" }
        if sec < 3600 { return "\(sec / 60) 分钟前" }
        if sec < 86400 { return "\(sec / 3600) 小时前" }
        return "\(sec / 86400) 天前"
    }

    // MARK: 开启 / 关闭

    func start() {
        guard phase == .idle, !prefs.subscriptionURL.isEmpty else { return }
        phase = .starting
        errorText = nil
        message = "正在启动加速内核…"
        if let ip = NetworkInfo.primaryIPv4() { macIP = ip }

        let sub = prefs.subscriptionURL
        let wantedNode = prefs.nodeName
        let prefPort = prefs.port
        let iface = NetworkInfo.outboundInterface()

        queue.async { [weak self] in
            guard let self else { return }
            do {
                let port = self.core.findFreePort(starting: prefPort)
                try self.core.start(subscription: sub, port: port, interfaceName: iface, dnsBlock: self.prefs.airportDNS.isEmpty ? nil : self.prefs.airportDNS)
                self.onMain {
                    self.port = port
                    if port != prefPort {
                        self.prefs.port = port
                        self.prefs.save(to: self.core.home)
                        self.message = "端口 \(prefPort) 被其他程序占用，已改用 \(port)（Switch 上请填 \(port)）"
                    }
                }
                guard self.core.waitUntilReady(timeout: 8) else {
                    self.core.stop()
                    self.onMain { self.fail("内核启动超时，请重试") }
                    return
                }
                self.onMain { self.message = "正在拉取订阅节点…" }
                guard self.core.waitForProvider(timeout: 20) else {
                    self.core.stop()
                    let subError = self.core.lastProviderError()
                    self.onMain { self.fail(subError ?? "订阅里没有拉到任何节点：请检查订阅链接是否正确、机场是否可访问") }
                    return
                }
                // 订阅自带 dns 段（机场专用 DoH）：和 Clash Verge 一样应用它，再用它重启一次内核
                if let block = CoreManager.dnsBlock(fromSubYaml: self.core.subYamlPath.path),
                   block != self.prefs.airportDNS {
                    self.prefs.airportDNS = block
                    self.prefs.save(to: self.core.home)
                    self.onMain { self.message = "检测到订阅自带 DNS 配置，正在应用…" }
                    self.core.stop()
                    do {
                        try self.core.start(subscription: sub, port: port, interfaceName: iface, dnsBlock: block)
                        guard self.core.waitUntilReady(timeout: 8), self.core.waitForProvider(timeout: 15) else {
                            self.core.stop()
                            self.onMain { self.fail("应用订阅 DNS 后内核未能启动") }
                            return
                        }
                    } catch {
                        self.core.stop()
                        self.onMain { self.fail(error.localizedDescription) }
                        return
                    }
                }
                if !wantedNode.isEmpty, wantedNode != CoreManager.autoGroupName {
                    self.client.select(group: CoreManager.groupName, name: wantedNode)
                }
                self.previousDownloads = [:]
                self.totalBytes = 0
                self.tick = 0
                self.onMain {
                    self.guideIP = self.macIP
                    // 和上次让用户填到 Switch 上的地址比较：一样就不用再动 Switch
                    let firstTime = self.prefs.lastGuideIP.isEmpty
                    self.addressUnchanged = !firstTime
                        && self.prefs.lastGuideIP == self.macIP && self.prefs.lastGuidePort == port
                    self.prefs.lastGuideIP = self.macIP
                    self.prefs.lastGuidePort = port
                    self.prefs.save(to: self.core.home)
                    self.knownSwitchIP = nil
                    self.totalMB = 0
                    self.peakRate = 0
                    self.switchIP = "未检测到"
                    self.exitIP = "-"
                    self.nintendoTraffic = false
                    self.showTroubleshoot = false
                    self.runningSince = Date()
                    self.restoreLines = []
                    self.phase = .running
                    var text = self.addressUnchanged
                        ? "加速已开启。代理地址和上次一样（\(self.macIP):\(port)），Switch 上不用改"
                        : "加速已开启。请在 Switch 上把代理设为 \(self.macIP):\(port)"
                    if !self.addressUnchanged, port != prefPort {
                        text += "（端口 \(prefPort) 被其他程序占用，已改用 \(port)）"
                    }
                    self.message = text
                    self.startTimer()
                    self.testAllDelays()
                }
                self.refresh()
            } catch {
                self.core.stop()
                self.onMain { self.fail(error.localizedDescription) }
            }
        }
    }

    func stop() {
        guard phase == .running else { return }
        phase = .stopping
        stopTimer()
        message = "正在关闭并恢复…"
        let port = self.port
        queue.async { [weak self] in
            guard let self else { return }
            self.core.stop()
            let checks = self.core.restoreChecks(port: port)
            self.previousDownloads = [:]
            self.totalBytes = 0
            self.tick = 0
            let lines = checks.map { CheckLine(label: $0.label, ok: $0.ok) }
            self.onMain {
                self.restoreLines = lines
                self.restorePassed = lines.allSatisfy { $0.ok }
                self.phase = .idle
                self.message = self.restorePassed
                    ? "已关闭。电脑已恢复到开启前的状态"
                    : "已关闭，但有一项自检未通过，请查看下方"
                self.rateMBs = 0
                self.rateMbps = 0
                self.switchIP = "未检测到"
                self.connectionCount = 0
                self.nodeNames = []
                self.currentNode = CoreManager.autoGroupName
                self.delays = [:]
                self.nintendoTraffic = false
                self.showTroubleshoot = false
                self.subscriptionInfo = []
                self.peakRate = 0
            }
        }
    }

    /// 退出时同步兜底：关窗口 / Cmd+Q / 注销都会走到这里
    func shutdown() {
        stopTimer()
        if phase == .running || phase == .starting || core.isRunning {
            core.stop()
        }
    }

    private func fail(_ text: String) {
        phase = .idle
        errorText = text
        message = text
    }

    // MARK: 节点

    /// 对订阅里全部节点做一轮延迟测试（受控并发，见 measureDelays）
    func testAllDelays() {
        guard !testing else { return }
        testing = true
        message = "正在测试节点延迟…"
        let client = self.client
        queue.async { [weak self] in
            guard let self else { return }
            let names = client.providerProxies(CoreManager.providerName).filter { !Self.isInfoNode($0) }
            let result = Self.measureDelays(client: client, names: names) { done, total in
                self.message = "正在测试节点延迟 \(done)/\(total)…"
            }
            let ok = result.values.filter { if case .ms = $0 { return true } else { return false } }.count
            let best = result.values.compactMap { state -> Int? in
                if case .ms(let d) = state { return d } else { return nil }
            }.min()
            self.onMain {
                self.delays.merge(result) { _, new in new }
                self.testing = false
                self.message = ok == 0
                    ? "测速完成：\(names.count) 个节点全部超时。可能是机场节点暂时不可用，或当前网络（如手机热点）连不上节点入口——换回常用 Wi-Fi 再试"
                    : "测速完成：\(ok)/\(names.count) 个节点可用，最低 \(best ?? 0) ms"
            }
        }
    }

    /// 把内核健康检查的 history 转成界面用的延迟状态
    static func delayStates(from infos: [ProxyInfo]) -> [String: DelayState] {
        var result: [String: DelayState] = [:]
        for info in infos {
            guard let name = info.name, let last = info.history?.last, let d = last.delay else { continue }
            result[name] = d > 0 ? .ms(d) : .timeout
        }
        return result
    }

    func selectNode(_ name: String) {
        currentNode = name
        guard isRunning else { return }
        prefs.nodeName = name
        prefs.save(to: core.home)
        message = name == CoreManager.autoGroupName
            ? "节点：自动选择（港/日/新/台/韩里延迟最低）"
            : "节点：\(name)"
        let client = self.client
        queue.async { client.select(group: CoreManager.groupName, name: name) }
    }

    // MARK: 实时监控

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        queue.async { [weak self] in
            guard let self else { return }
            let client = self.client
            let conns = client.connections()?.connections ?? []
            let primary = NetworkInfo.primaryIPv4()
            let guideIP = self.guideIP ?? primary ?? ""

            // 第一个出现、且不是 Mac 自己的局域网来源视为 Switch
            let lanIPs = Set(conns.compactMap { $0.metadata?.sourceIP }
                .filter { NetworkInfo.isLanIP($0) && $0 != guideIP && $0 != primary })
            if self.knownSwitchIP == nil, let first = lanIPs.sorted().first { self.knownSwitchIP = first }
            let sip = self.knownSwitchIP
            let switchConns = sip.map { s in conns.filter { $0.metadata?.sourceIP == s } } ?? []

            var current: [String: Int64] = [:]
            for c in switchConns { current[c.id] = c.download }
            var delta: Int64 = 0
            if self.tick > 0 {
                for (id, value) in current { delta += max(0, value - (self.previousDownloads[id] ?? 0)) }
            }
            self.previousDownloads = current
            self.tick += 1
            self.totalBytes += max(0, delta)
            let total = self.totalBytes
            let bytesPerSecond = Double(max(0, delta)) / 2

            var exit: String?
            var updatedAt: String?
            if self.tick % 15 == 0 {
                exit = client.exitIP(port: self.port)
                updatedAt = Self.relativeTime(client.providerUpdatedAt(CoreManager.providerName))
            }
            let group = client.group(CoreManager.groupName)
            // 套餐信息伪节点不进节点列表
            let names = (group?.all ?? []).filter { $0 == CoreManager.autoGroupName || !Self.isInfoNode($0) }
            let now = group?.now
            var autoNowRaw = client.group(CoreManager.autoGroupName)?.now ?? ""
            // Auto 是 fallback 组，指向 Auto-1x / Auto-All，再取一层才是实际节点
            if autoNowRaw == CoreManager.auto1xGroupName || autoNowRaw == CoreManager.autoAllGroupName {
                autoNowRaw = client.group(autoNowRaw)?.now ?? autoNowRaw
            }
            let autoNow = autoNowRaw == "COMPATIBLE" ? "" : autoNowRaw
            let providerInfos = client.providerInfo(CoreManager.providerName)
            // 从 history 里拿内核健康检查记录的延迟，作为没手动测过时的兜底
            let history = Self.delayStates(from: providerInfos)
            let infoNodes = providerInfos.compactMap { $0.name }.filter(Self.isInfoNode)
            // Switch 的连接里出现任天堂域名，说明流量真的在走代理
            let nintendo = switchConns.contains {
                ($0.metadata?.host ?? "").lowercased().contains("nintendo")
                    || ($0.metadata?.host ?? "").lowercased().contains("nintendo.co.jp")
            }
            let rate = bytesPerSecond / 1_048_576

            self.onMain {
                if let p = primary {
                    if let g = self.guideIP, g != p, self.isRunning {
                        self.message = "注意：Mac 的 IP 已变为 \(p)，请在 Switch 上更新代理地址"
                    }
                    self.macIP = p
                }
                self.switchIP = sip ?? "未检测到"
                self.connectionCount = switchConns.count
                self.rateMBs = rate
                self.peakRate = max(rate, self.peakRate * 0.97)
                self.rateMbps = bytesPerSecond * 8 / 1_000_000
                self.totalMB = Double(total) / 1_048_576
                if !names.isEmpty, self.nodeNames != names { self.nodeNames = names }
                self.nintendoTraffic = nintendo
                self.subscriptionInfo = infoNodes
                self.showTroubleshoot = self.isRunning && sip == nil
                    && Date().timeIntervalSince(self.runningSince ?? Date()) > 20
                if let now, !now.isEmpty { self.currentNode = now }
                self.autoNode = autoNow
                for (name, state) in history where self.delays[name] == nil {
                    self.delays[name] = state
                }
                if let exit, !exit.isEmpty { self.exitIP = exit }
                if let updatedAt { self.subscriptionUpdated = updatedAt }
            }
        }
    }
}
