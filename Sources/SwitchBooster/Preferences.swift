import Foundation

/// 用户的偏好，只保存在本 App 自己的目录里：
/// ~/Library/Application Support/SwitchBooster/preferences.json（权限 0600）。
/// 这是为了下次打开还能「一键」。点「清除全部数据」会连目录一起删掉。
struct Preferences: Codable {
    static let defaultPort = 17897

    var subscriptionURL = ""
    /// "" 或 "Auto" 表示自动选择（url-test）
    var nodeName = ""
    var port = defaultPort
    /// 上次开启加速时让用户填到 Switch 上的 Mac IP，用于下次启动时提醒 IP 变化
    var lastGuideIP = ""
    /// 上次开启时使用的端口
    var lastGuidePort = defaultPort
    /// 订阅自带的 dns 段（机场专用 DoH 等），下次启动直接写进内核配置
    var airportDNS = ""

    static func load(from dir: URL) -> Preferences {
        let url = dir.appendingPathComponent("preferences.json")
        guard let data = try? Data(contentsOf: url),
              let prefs = try? JSONDecoder().decode(Preferences.self, from: data) else {
            return Preferences()
        }
        return prefs
    }

    func save(to dir: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                attributes: [.posixPermissions: 0o700])
        guard let data = try? JSONEncoder().encode(self) else { return }
        let url = dir.appendingPathComponent("preferences.json")
        try? data.write(to: url, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

/// 可选捷径：只读 Clash Verge Rev 的 profiles.yaml，列出里面已经保存的远程订阅，
/// 让用户不用再去翻订阅链接。本 App 与 Clash Verge 没有任何其他关联。
enum ClashVergeImport {
    static var profilesPath: String {
        NSHomeDirectory() + "/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/profiles.yaml"
    }

    static func remoteProfiles() -> [(name: String, url: String)] {
        guard let text = try? String(contentsOfFile: profilesPath, encoding: .utf8) else { return [] }
        var result: [(name: String, url: String)] = []
        var type = "", name = "", url = ""

        func flush() {
            if type == "remote", url.hasPrefix("http"), !result.contains(where: { $0.url == url }) {
                result.append((name.isEmpty ? url : name, url))
            }
            type = ""; name = ""; url = ""
        }
        func value<T: StringProtocol>(_ line: T, _ key: String) -> String {
            String(line.dropFirst(key.count + 1))
                .trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("- uid:") { flush(); continue }
            if line.hasPrefix("type:") { type = value(line, "type") }
            else if line.hasPrefix("name:") { name = value(line, "name") }
            else if line.hasPrefix("url:") { url = value(line, "url") }
        }
        flush()
        return result
    }
}
