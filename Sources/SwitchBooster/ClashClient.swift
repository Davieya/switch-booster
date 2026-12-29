import Foundation

// MARK: - 只读命令执行
// 本文件里所有命令都是只读或只针对 Clash Verge 运行时 API，
// 绝不调用 networksetup -set* / scutil 写操作 / pfctl / route add 等。

func runCommand(_ path: String, _ args: [String], timeout: TimeInterval = 6) -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = Pipe()
    do {
        try process.run()
    } catch {
        return ""
    }
    let handle = pipe.fileHandleForReading
    var data = Data()
    let deadline = Date().addingTimeInterval(timeout)
    while process.isRunning, Date() < deadline {
        let chunk = handle.availableData
        if !chunk.isEmpty { data.append(chunk) }
        usleep(50_000)
    }
    if process.isRunning {
        process.terminate()
    }
    data.append(handle.readDataToEndOfFile())
    return String(data: data, encoding: .utf8) ?? ""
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
    static func launch() {
        if FileManager.default.fileExists(atPath: appPath) {
            _ = runCommand("/usr/bin/open", ["-a", appName])
        }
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
