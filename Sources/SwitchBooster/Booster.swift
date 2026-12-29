import Foundation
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
            if !prefs.lastGuideIP.isEmpty, let ip = NetworkInfo.primaryIPv4(),
               ip != prefs.lastGuideIP {
                message = "注意：Mac 的 IP 已从 \(prefs.lastGuideIP) 变为 \(ip)。开启后请把 Switch 上的代理地址改为 \(ip)（建议在路由器里给这台 Mac 绑定固定 IP）"
            }
        }
    }

    private func onMain(_ block: @escaping () -> Void) {
        DispatchQueue.main.async(execute: block)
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
        let currentPort = port

        queue.async { [weak self] in
            guard let self else { return }
            do {
                let port = self.core.findFreePort(starting: prefPort)
                try self.core.start(subscription: sub, port: port, interfaceName: iface)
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
                guard self.core.waitForProvider(timeout: 12) else {
                    self.core.stop()
                    self.onMain { self.fail("订阅里没有拉到任何节点：请检查订阅链接是否正确、机场是否可访问") }
                    return
                }
                if !wantedNode.isEmpty, wantedNode != CoreManager.autoGroupName {
                    self.client.select(group: CoreManager.groupName, name: wantedNode)
                }
                self.previousDownloads = [:]
                self.totalBytes = 0
                self.tick = 0
                self.onMain {
                    self.guideIP = self.macIP
                    self.prefs.lastGuideIP = self.macIP
                    self.prefs.save(to: self.core.home)
                    self.knownSwitchIP = nil
                    self.totalMB = 0
                    self.switchIP = "未检测到"
                    self.exitIP = "-"
                    self.restoreLines = []
                    self.phase = .running
                    var text = "加速已开启。按下方指引在 Switch 上填一次代理地址即可"
                    if port != prefPort {
                        text += "（端口 \(prefPort) 被其他程序占用，已改用 \(port)，Switch 上请填 \(port)）"
                    } else if port != currentPort {
                        text += "（端口已改为 \(port)，Switch 上请填 \(port)）"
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

    /// 对订阅里全部节点做一轮延迟测试：触发内核健康检查，等每个节点的 history 时间戳刷新
    func testAllDelays() {
        guard !testing else { return }
        testing = true
        message = "正在测试节点延迟…"
        let client = self.client
        queue.async { [weak self] in
            guard let self else { return }
            let before = Dictionary(uniqueKeysWithValues:
                client.providerInfo(CoreManager.providerName).map { ($0.name ?? "", $0.history?.last?.time ?? "") })
            client.healthCheck(provider: CoreManager.providerName)
            var infos = client.providerInfo(CoreManager.providerName)
            let deadline = Date().addingTimeInterval(15)
            while Date() < deadline {
                let allFresh = infos.allSatisfy { info in
                    (info.history?.last?.time ?? "") != (before[info.name ?? ""] ?? "")
                }
                if !infos.isEmpty, allFresh { break }
                usleep(1_000_000)
                infos = client.providerInfo(CoreManager.providerName)
            }
            let result = Self.delayStates(from: infos)
            let ok = result.values.filter { if case .ms = $0 { return true } else { return false } }.count
            let best = result.values.compactMap { state -> Int? in
                if case .ms(let d) = state { return d } else { return nil }
            }.min()
            self.onMain {
                self.delays.merge(result) { _, new in new }
                self.testing = false
                self.message = ok == 0
                    ? "测速完成：\(infos.count) 个节点全部超时"
                    : "测速完成：\(ok)/\(infos.count) 个节点可用，最低 \(best ?? 0) ms"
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
            if self.tick % 15 == 0 { exit = client.exitIP(port: self.port) }
            let group = client.group(CoreManager.groupName)
            let names = group?.all ?? []
            let now = group?.now
            let autoNow = client.group(CoreManager.autoGroupName)?.now
            // 从 /proxies 的 history 里拿内核健康检查记录的延迟，作为没手动测过时的兜底
            let history = Self.delayStates(from: client.providerInfo(CoreManager.providerName))

            self.onMain {
                if let p = primary {
                    if let g = self.guideIP, g != p, self.isRunning {
                        self.message = "注意：Mac 的 IP 已变为 \(p)，请在 Switch 上更新代理地址"
                    }
                    self.macIP = p
                }
                self.switchIP = sip ?? "未检测到"
                self.connectionCount = switchConns.count
                self.rateMBs = bytesPerSecond / 1_048_576
                self.rateMbps = bytesPerSecond * 8 / 1_000_000
                self.totalMB = Double(total) / 1_048_576
                if !names.isEmpty, self.nodeNames != names { self.nodeNames = names }
                if let now, !now.isEmpty { self.currentNode = now }
                self.autoNode = autoNow ?? ""
                for (name, state) in history where self.delays[name] == nil {
                    self.delays[name] = state
                }
                if let exit, !exit.isEmpty { self.exitIP = exit }
            }
        }
    }
}
