import Foundation

// MARK: - 带硬超时的命令执行
// 本文件只会调用：/usr/bin/curl（访问本 App 自己拉起的 mihomo 内核 API）、
// /usr/sbin/lsof（只读，检查端口）。绝不调用任何修改系统网络配置的命令。

private final class DataBox {
    private var data = Data()
    private let lock = NSLock()
    func set(_ d: Data) { lock.lock(); data = d; lock.unlock() }
    func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
}

func runCommand(_ path: String, _ args: [String], timeout: TimeInterval = 6) -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    do {
        try process.run()
    } catch {
        return ""
    }

    let handle = pipe.fileHandleForReading
    let box = DataBox()
    let sem = DispatchSemaphore(value: 0)
    DispatchQueue.global(qos: .utility).async {
        box.set(handle.readDataToEndOfFile())
        sem.signal()
    }

    let deadline = Date().addingTimeInterval(timeout)
    while process.isRunning, Date() < deadline { usleep(50_000) }
    if process.isRunning { process.terminate() }
    _ = sem.wait(timeout: .now() + 0.8)
    return String(data: box.get(), encoding: .utf8) ?? ""
}

// MARK: - 内核 API 数据模型

struct ClashConfig: Codable {
    var mode: String?
    var allowLAN: Bool?
    var mixedPort: Int?

    enum CodingKeys: String, CodingKey {
        case mode
        case allowLAN = "allow-lan"
        case mixedPort = "mixed-port"
    }
}

struct ClashConnection: Codable {
    var id: String
    var download: Int64
    var metadata: ClashMetadata?
    var chains: [String]?
}

struct ClashMetadata: Codable {
    var sourceIP: String?
    var host: String?
    var destinationIP: String?
}

struct ClashConnections: Codable {
    var downloadTotal: Int64?
    var connections: [ClashConnection]?
}

struct ProxyInfo: Codable {
    var name: String?
    var type: String?
    var now: String?
    var all: [String]?
    var alive: Bool?
    var history: [ProxyHistory]?
}

struct ProxyHistory: Codable {
    var time: String?
    var delay: Int?
}

struct ProxiesResponse: Codable {
    var proxies: [String: ProxyInfo]?
}

struct ProviderResponse: Codable {
    var proxies: [ProxyInfo]?
    var updatedAt: String?
}

struct DelayResponse: Codable {
    var delay: Int?
}

// MARK: - mihomo 内核 API（Unix socket，本地内核无需 secret）

/// 访问本 App 自己启动的 mihomo 内核。socket 路径由 CoreManager 决定，
/// 和 Clash Verge 的 socket 完全无关。
struct ClashClient {
    let socket: String

    /// 返回 (HTTP 状态码, body)。PATCH/PUT 成功是 204 空 body，只有看状态码才能判断成败。
    func send(_ path: String, method: String = "GET", body: [String: Any]? = nil,
              timeoutHint: TimeInterval? = nil) -> (status: Int, body: String)? {
        guard FileManager.default.fileExists(atPath: socket) else { return nil }
        let maxTime = Int((timeoutHint ?? 5).rounded(.up))
        var args = ["-s", "--max-time", String(maxTime), "--unix-socket", socket,
                    "-X", method, "-w", "\n%{http_code}",
                    "http://localhost\(path)"]
        if let body, let data = try? JSONSerialization.data(withJSONObject: body),
           let text = String(data: data, encoding: .utf8) {
            args += ["-H", "Content-Type: application/json", "-d", text]
        }
        let out = runCommand("/usr/bin/curl", args, timeout: Double(maxTime) + 1)
        guard let newline = out.lastIndex(of: "\n") else { return nil }
        let status = Int(out[out.index(after: newline)...].trimmingCharacters(in: .whitespacesAndNewlines)) ?? -1
        let text = String(out[..<newline])
        return (status, text)
    }

    /// 2xx 时返回 body（可能是空字符串），其余返回 nil。
    func request(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                 timeoutHint: TimeInterval? = nil) -> String? {
        guard let r = send(path, method: method, body: body, timeoutHint: timeoutHint),
              (200..<300).contains(r.status) else { return nil }
        return r.body
    }

    var version: String { request("/version") ?? "" }
    var isAlive: Bool { !version.isEmpty }

    func configs() -> ClashConfig? {
        guard let text = request("/configs"), let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ClashConfig.self, from: data)
    }

    func connections() -> ClashConnections? {
        guard let text = request("/connections"), let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ClashConnections.self, from: data)
    }

    /// 逐节点测速：GET /providers/proxies/{provider}/{node}/healthcheck?url=&timeout=
    /// （Clash Verge Rev 的 delayProxyByName / healthcheckNodeInProvider 走的就是这个接口）
    func providerDelay(provider: String, node: String, url: String, timeoutMs: Int) -> Int? {
        let enc = { (s: String) in s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }
        guard let text = request("/providers/proxies/\(provider)/\(enc(node))/healthcheck?url=\(enc(url))&timeout=\(timeoutMs)",
                                 timeoutHint: Double(timeoutMs) / 1000 + 2),
              let data = text.data(using: .utf8),
              let resp = try? JSONDecoder().decode(DelayResponse.self, from: data) else { return nil }
        return resp.delay
    }

    /// GET /group/{name}/delay：对某个分组做一次延迟测试（Auto 这种内置分组可用）
    func delay(group name: String, url: String, timeoutMs: Int) -> Int? {
        let enc = { (s: String) in s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }
        guard let text = request("/group/\(enc(name))/delay?url=\(enc(url))&timeout=\(timeoutMs)"),
              let data = text.data(using: .utf8),
              let resp = try? JSONDecoder().decode(DelayResponse.self, from: data) else { return nil }
        return resp.delay
    }

    /// GET /proxies/{group}：返回选择组的全部候选（all）与当前选中（now）
    func group(_ name: String) -> ProxyInfo? {
        guard let text = request("/proxies/\(name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name)"),
              let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ProxyInfo.self, from: data)
    }

    /// PUT /proxies/{group} {"name": node}
    @discardableResult
    func select(group: String, name: String) -> Bool {
        request("/proxies/\(group)", method: "PUT", body: ["name": name]) != nil
    }

    /// GET /providers/proxies/{provider}：订阅里的全部节点（含 alive 与延迟历史）
    func providerInfo(_ name: String) -> [ProxyInfo] {
        guard let text = request("/providers/proxies/\(name)"),
              let data = text.data(using: .utf8),
              let resp = try? JSONDecoder().decode(ProviderResponse.self, from: data) else { return [] }
        return resp.proxies ?? []
    }

    /// 订阅缓存文件的更新时间（RFC3339）
    func providerUpdatedAt(_ name: String) -> String? {
        guard let text = request("/providers/proxies/\(name)"),
              let data = text.data(using: .utf8),
              let resp = try? JSONDecoder().decode(ProviderResponse.self, from: data) else { return nil }
        return resp.updatedAt
    }

    /// PUT /providers/proxies/{name}：让内核立刻重新拉取订阅
    func updateProvider(_ name: String) {
        _ = request("/providers/proxies/\(name)", method: "PUT", timeoutHint: 30)
    }

    func providerProxies(_ name: String) -> [String] {
        providerInfo(name).compactMap { $0.name }
    }

    /// GET /providers/proxies/{provider}/healthcheck：让内核对订阅里全部节点做一轮延迟测试，
    /// 结果写进各节点的 history（Clash Verge 的「健康检查」按钮就是这个）。
    func healthCheck(provider: String) {
        _ = request("/providers/proxies/\(provider)/healthcheck")
    }

    /// 通过本内核的 mixed-port 访问外部 IP 服务，得到的是当前节点的出口 IP
    func exitIP(port: Int) -> String {
        runCommand("/usr/bin/curl",
                   ["-s", "--max-time", "6", "-x", "127.0.0.1:\(port)",
                    "https://myip.ipip.net"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
