import Foundation
import Combine

/// 核心逻辑：开启 / 关闭 / 实时监控。
/// 开启时只做两件事：必要时启动 Clash Verge，必要时 PATCH 它的运行时 allow-lan / mode。
/// 关闭时把这两个运行时参数恢复，并打印系统网络配置前后一致性自检。
final class Booster: ObservableObject {

    // MARK: 界面状态（只在主线程更新）
    @Published var isOn = false
    @Published var clashRunning = false
    @Published var allowLAN = false
    @Published var mode = "-"
    @Published var exitIP = "-"
    @Published var switchIP = "-"
    @Published var node = "-"
    @Published var connectionCount = 0
    @Published var rateMBs = 0.0
    @Published var rateMbps = 0.0
    @Published var totalMB = 0.0
    @Published var message = "未开启"
    @Published var checkResults: [String] = []
    @Published var checkPassed = true

    private let interval: TimeInterval = 2
    private let queue = DispatchQueue(label: "dev.davieya.SwitchBooster.refresh")
    private let workQueue = DispatchQueue(label: "dev.davieya.SwitchBooster.work")
    private var previousDownloads: [String: Int64] = [:]  // 只在 queue 内访问
    private var tick = 0                                   // 只在 queue 内访问
    private var timer: Timer?
    private var baselineSnapshot: SystemSnapshot?
    private var baselineConfig: ClashConfig?

    private struct Reading {
        var alive: Bool
        var allowLAN: Bool
        var mode: String
        var exitIP: String?
        var switchIP: String
        var node: String
        var count: Int
        var rateMBs: Double
        var rateMbps: Double
        var totalMB: Double
    }

    func toggle() { isOn ? stop() : start() }

    // MARK: 开启

    func start() {
        guard !isOn else { return }
        message = "正在准备…"
        checkResults = []
        workQueue.async { [weak self] in
            guard let self else { return }
            let snapshot = SystemSnapshot.capture()
            let baseCfg = ClashClient.configs()
            DispatchQueue.main.async {
                self.baselineSnapshot = snapshot
                self.baselineConfig = baseCfg
            }

            if !ClashClient.isAlive {
                self.setMessage("正在启动 Clash Verge…")
                ClashClient.launch()
                for _ in 0..<10 {
                    usleep(800_000)
                    if ClashClient.isAlive { break }
                }
            }
            guard ClashClient.isAlive else {
                self.setMessage("Clash Verge 未就绪，请手动打开后重试")
                self.refresh()
                return
            }

            let cfg = ClashClient.configs()
            var patch: [String: Any] = [:]
            if cfg?.allowLAN != true { patch["allow-lan"] = true }
            if cfg?.mode != "global" { patch["mode"] = "global" }
            if !patch.isEmpty { ClashClient.patch(patch) }

            DispatchQueue.main.async {
                self.isOn = true
                self.message = "加速已开启"
                self.startTimer()
            }
            self.refresh()
        }
    }

    // MARK: 关闭并恢复

    func stop() {
        stopTimer()
        let base = baselineConfig
        let before = baselineSnapshot
        message = "正在恢复…"
        workQueue.async { [weak self] in
            guard let self else { return }
            if let base {
                let now = ClashClient.configs()
                var restore: [String: Any] = [:]
                if let v = base.allowLAN, now?.allowLAN != v { restore["allow-lan"] = v }
                if let v = base.mode, now?.mode != v { restore["mode"] = v }
                if !restore.isEmpty { ClashClient.patch(restore) }
            }
            var passed = true
            var results: [String] = []
            if let before {
                let changed = before.changedFields(against: SystemSnapshot.capture())
                passed = changed.isEmpty
                results = changed.isEmpty
                    ? SystemSnapshot.labels.map { "\($0)：未改动" }
                        + ["结论：全程零改动，Mac 原有网络环境完全保留"]
                    : changed.map { "\($0)：有变化（非本应用所为，请核查其他软件）" }
            }
            DispatchQueue.main.async {
                self.checkPassed = passed
                self.checkResults = results
                self.isOn = false
                self.message = "已关闭并恢复"
                self.rateMBs = 0
                self.rateMbps = 0
            }
            self.refresh()
        }
    }

    /// 退出时同步恢复：异步 stop() 会在进程终止时被打断，这里做兜底。
    func restoreSync() {
        guard isOn else { return }
        stopTimer()
        if let base = baselineConfig {
            let now = ClashClient.configs()
            var restore: [String: Any] = [:]
            if let v = base.allowLAN, now?.allowLAN != v { restore["allow-lan"] = v }
            if let v = base.mode, now?.mode != v { restore["mode"] = v }
            if !restore.isEmpty { ClashClient.patch(restore) }
        }
        isOn = false
    }

    private func setMessage(_ text: String) {
        DispatchQueue.main.async { [weak self] in self?.message = text }
    }

    // MARK: 实时监控

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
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
            let reading = self.makeReading()
            DispatchQueue.main.async { self.apply(reading) }
        }
    }

    /// 只在串行 queue 上执行，避免多个 curl 调用互相踩状态。
    private func makeReading() -> Reading {
        let alive = ClashClient.isAlive
        let cfg = ClashClient.configs()
        let conns = ClashClient.connections()
        let all = conns?.connections ?? []

        let lanIPs = Set(all.compactMap { $0.metadata?.sourceIP }
            .filter { $0.hasPrefix("192.168.") && $0 != "192.168.0.10" })
        let sip = lanIPs.sorted().first ?? "未检测到"
        let switchConns = all.filter { $0.metadata?.sourceIP == sip }

        var current: [String: Int64] = [:]
        for c in switchConns { current[c.id] = c.download }
        let delta = current.reduce(Int64(0)) { $0 + ($1.value - (previousDownloads[$1.key] ?? 0)) }
        previousDownloads = current
        tick += 1

        let bytesPerSecond = Double(max(0, delta)) / interval
        let exit = (tick % 15 == 1) ? ClashClient.exitIP() : nil

        return Reading(
            alive: alive,
            allowLAN: cfg?.allowLAN ?? false,
            mode: cfg?.mode ?? "-",
            exitIP: exit,
            switchIP: sip,
            node: switchConns.first?.chains?.first ?? "-",
            count: switchConns.count,
            rateMBs: bytesPerSecond / 1_048_576,
            rateMbps: bytesPerSecond * 8 / 1_000_000,
            totalMB: Double(current.values.reduce(Int64(0), +)) / 1_048_576
        )
    }

    private func apply(_ r: Reading) {
        clashRunning = r.alive
        allowLAN = r.allowLAN
        mode = r.mode
        if let ip = r.exitIP, !ip.isEmpty { exitIP = ip }
        switchIP = r.switchIP
        node = r.node
        connectionCount = r.count
        rateMBs = r.rateMBs
        rateMbps = r.rateMbps
        totalMB = r.totalMB
    }
}
