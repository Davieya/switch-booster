import Foundation

// MARK: - 只读命令执行
// 本文件里所有命令都是只读或只针对 Clash Verge 运行时 API，
// 绝不调用 networksetup -set* / scutil 写操作 / pfctl / route add 等。

private final class DataBox {
    private var data = Data()
    private let lock = NSLock()
    func set(_ d: Data) { lock.lock(); data = d; lock.unlock() }
    func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
}

/// 带硬超时的只读命令执行。读取放到后台线程，主线程/调用线程永远不会
/// 被 availableData / readDataToEndOfFile 无限阻塞。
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
    // 被拉起的子进程可能仍持有管道写端，只短暂等读线程，绝不无限等待
    _ = sem.wait(timeout: .now() + 0.3)
    return String(data: box.get(), encoding: .utf8) ?? ""
}

// MARK: - API 数据模型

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

    enum CodingKeys: String, CodingKey {
        case sourceIP = "sourceIP"
        case host
        case destinationIP = "destinationIP"
    }
}

struct ClashConnections: Codable {
    var downloadTotal: Int64?
    var connections: [ClashConnection]?
}

// MARK: - Clash Verge 内核客户端（Unix socket）

enum ClashClient {
    static let socketPath = "/tmp/verge/verge-mihomo.sock"
    static let mixedPort = 7897
    static let appName = "Clash Verge"
    static let appPath = "/Applications/Clash Verge.app"

    static var isAlive: Bool {
        FileManager.default.fileExists(atPath: socketPath) && !version.isEmpty
    }

    static var version: String {
        request("/version") ?? ""
    }

    static func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) -> String? {
        guard FileManager.default.fileExists(atPath: socketPath) else { return nil }
        var args = ["-s", "--max-time", "5",
                    "--unix-socket", socketPath, "-X", method,
                    "http://localhost\(path)"]
        if let body, let data = try? JSONSerialization.data(withJSONObject: body),
           let text = String(data: data, encoding: .utf8) {
            args += ["-H", "Content-Type: application/json", "-d", text]
        }
        let out = runCommand("/usr/bin/curl", args)
        return out.isEmpty ? nil : out
    }

    static func configs() -> ClashConfig? {
        guard let text = request("/configs"),
              let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ClashConfig.self, from: data)
    }

    static func connections() -> ClashConnections? {
        guard let text = request("/connections"),
              let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ClashConnections.self, from: data)
    }

    /// 只修改 Clash 运行时参数，不写任何配置文件。
    static func patch(_ body: [String: Any]) {
        _ = request("/configs", method: "PATCH", body: body)
    }

    /// 启动 Clash Verge（仅打开应用，不改系统设置）。
    /// 不接管 stdout 管道：被启动的 GUI 应用会继承文件描述符，
    /// 一旦用 Pipe 读取就永远不会 EOF，曾导致「一键开启」卡死。
    static func launch() {
        guard FileManager.default.fileExists(atPath: appPath) else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-a", appName]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    static func exitIP() -> String {
        let out = runCommand("/usr/bin/curl",
                             ["-s", "--max-time", "6", "-x", "127.0.0.1:\(mixedPort)",
                              "https://myip.ipip.net"])
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func listening() -> Bool {
        runCommand("/usr/sbin/lsof", ["-nP", "-iTCP:\(mixedPort)", "-sTCP:LISTEN"])
            .contains("LISTEN")
    }
}
