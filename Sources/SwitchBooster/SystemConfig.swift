import Foundation

/// macOS 系统网络配置的只读快照。
/// 用途只有一个：证明本应用全程没有改动过系统网络配置。
/// 这里所有调用都是只读命令，绝不出现任何 -set* / add / delete / -f - 之类的写操作。
struct SystemSnapshot: Equatable {
    var proxy: String = ""
    var route: String = ""
    var dns: String = ""
    var forwarding: String = ""

    static let labels = ["系统代理", "默认路由", "Wi-Fi DNS", "IP 转发"]

    static func capture() -> SystemSnapshot {
        let proxyLines = runCommand("/usr/sbin/scutil", ["--proxy"])
            .split(separator: "\n")
            .filter { $0.contains("Enable") || $0.contains("Port") || $0.contains("Proxy") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")

        let routeLines = runCommand("/sbin/route", ["-n", "get", "default"])
            .split(separator: "\n")
            .filter { $0.contains("gateway") || $0.contains("interface") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")

        let dns = runCommand("/usr/sbin/networksetup", ["-getdnsservers", "Wi-Fi"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fwd = runCommand("/usr/sbin/sysctl", ["-n", "net.inet.ip.forwarding"])
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return SystemSnapshot(proxy: proxyLines, route: routeLines, dns: dns, forwarding: fwd)
    }

    var values: [String] { [proxy, route, dns, forwarding] }

    /// 返回发生变化的字段名；空数组 = 全程零改动。
    func changedFields(against other: SystemSnapshot) -> [String] {
        var result: [String] = []
        for (index, label) in SystemSnapshot.labels.enumerated() {
            if values[index] != other.values[index] { result.append(label) }
        }
        return result
    }
}
