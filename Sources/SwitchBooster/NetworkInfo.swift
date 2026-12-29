import Foundation

/// 只读获取本机网络信息。不修改任何系统配置。
/// 用途：告诉用户在 Switch 上填哪个代理地址（Mac 的局域网 IP），
/// 以及让内核绑定物理网卡，绕开其他代理软件（如 Clash Verge）可能开启的 TUN。
enum NetworkInfo {

    /// 默认路由所走的网卡（例如 "en0"）。离线时为 nil。
    static func defaultInterface() -> String? {
        let out = runCommand("/sbin/route", ["-n", "get", "default"])
        for line in out.split(separator: "\n") {
            let parts = line.split(separator: ":")
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == "interface" else { continue }
            let name = parts[1].trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }
        return nil
    }

    /// 所有网卡上的 IPv4 地址（排除回环与链路本地地址）
    static func ipv4Addresses() -> [(interface: String, ip: String)] {
        var result: [(String, String)] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            if ip.hasPrefix("127.") || ip.hasPrefix("169.254.") { continue }
            result.append((String(cString: ifa.ifa_name), ip))
        }
        return result
    }

    /// Mac 当前用来上网的局域网 IPv4：优先默认路由所在网卡，否则第一块有线/无线网卡。
    static func primaryIPv4() -> String? {
        let all = ipv4Addresses()
        if let def = defaultInterface(), let hit = all.first(where: { $0.interface == def }) {
            return hit.ip
        }
        return all.first(where: { $0.interface.hasPrefix("en") })?.ip ?? all.first?.ip
    }

    /// 内核出站应绑定的网卡：默认路由网卡若不是虚拟网卡（utun）就用它，
    /// 否则挑第一块有 IPv4 的物理网卡（en0/en1…）。
    static func outboundInterface() -> String? {
        let all = ipv4Addresses()
        if let def = defaultInterface(), !def.hasPrefix("utun"),
           all.contains(where: { $0.interface == def }) {
            return def
        }
        return all.first(where: { $0.interface.hasPrefix("en") })?.interface
    }

    /// 是否为局域网私有地址（10/8、172.16/12、192.168/16）
    static func isLanIP(_ ip: String) -> Bool {
        if ip.hasPrefix("192.168.") || ip.hasPrefix("10.") { return true }
        if ip.hasPrefix("172.") {
            guard let second = Int(ip.split(separator: ".")[safe: 1] ?? "") else { return false }
            return (16...31).contains(second)
        }
        return false
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
