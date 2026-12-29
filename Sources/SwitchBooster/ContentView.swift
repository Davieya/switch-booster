import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var booster: Booster
    @State private var showGuide = false

    private let brand = LinearGradient(
        colors: [Color(red: 0.30, green: 0.56, blue: 1.00),
                 Color(red: 0.59, green: 0.36, blue: 0.96)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    private let accent = Color(red: 0.36, green: 0.50, blue: 0.98)

    var body: some View {
        VStack(spacing: 0) {
            hero
            VStack(alignment: .leading, spacing: 14) {
                badges
                actionButton
                speedCard
                detailsCard
                DisclosureGroup("配置指引（首次使用看一次）", isExpanded: $showGuide) { guide }
                    .font(.callout)
                if !booster.checkResults.isEmpty { selfCheck }
                footer
            }
            .padding(16)
        }
        .frame(width: 380)
    }

    // MARK: 顶部品牌区

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            brand
            HStack(spacing: 12) {
                Group {
                    if let path = Bundle.main.path(forResource: "AppIcon", ofType: "icns"),
                       let icon = NSImage(contentsOfFile: path) {
                        Image(nsImage: icon)
                            .resizable().aspectRatio(contentMode: .fit)
                    } else {
                        Image(systemName: "gamecontroller.fill")
                            .resizable().aspectRatio(contentMode: .fit)
                            .foregroundColor(.white)
                    }
                }
                .frame(width: 46, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .shadow(color: .black.opacity(0.18), radius: 6, y: 3)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Switch Booster").font(.title3).fontWeight(.bold).foregroundColor(.white)
                    Text("让 Switch 2 下载走 Mac 的代理线路")
                        .font(.caption).foregroundColor(.white.opacity(0.85))
                }
                Spacer()
                HStack(spacing: 5) {
                    Circle().fill(booster.isOn ? Color.green : Color.white.opacity(0.55))
                        .frame(width: 7, height: 7)
                    Text(booster.isOn ? "运行中" : "未开启")
                        .font(.caption2).fontWeight(.medium).foregroundColor(.white)
                }
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Capsule().fill(Color.white.opacity(0.18)))
            }
            .padding(16)
        }
        .frame(height: 88)
    }

    // MARK: 状态胶囊

    private var badges: some View {
        HStack(spacing: 7) {
            badge("Clash " + (booster.clashRunning ? "运行中" : "未运行"), ok: booster.clashRunning)
            badge("LAN " + (booster.allowLAN ? "开" : "关"), ok: booster.allowLAN)
            badge(booster.mode, ok: booster.mode == "global")
            Spacer()
        }
    }

    private func badge(_ text: String, ok: Bool) -> some View {
        Text(text)
            .font(.caption2).fontWeight(.medium).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(ok ? Color.green.opacity(0.14) : Color.secondary.opacity(0.12)))
            .foregroundColor(ok ? Color.green : Color.secondary)
    }

    // MARK: 主按钮

    private var actionButton: some View {
        VStack(spacing: 6) {
            Button(action: { booster.toggle() }) {
                HStack(spacing: 8) {
                    Image(systemName: booster.isOn ? "stop.fill" : "bolt.fill")
                    Text(booster.isOn ? "关闭并恢复" : "一键开启加速").fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(booster.isOn ? .orange : accent)
            Text(booster.message).font(.caption).foregroundColor(.secondary)
        }
    }

    // MARK: 速率卡片

    private var speedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Switch 实时下载", systemImage: "arrow.down.circle.fill")
                    .font(.caption).foregroundColor(.secondary)
                Spacer()
                Text("\(booster.connectionCount) 条连接")
                    .font(.caption2).foregroundColor(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(format: "%.2f", booster.rateMBs))
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("MB/s").font(.callout).foregroundColor(.secondary)
                Spacer()
                Text(String(format: "%.1f Mbps", booster.rateMbps))
                    .font(.callout).fontWeight(.medium).foregroundColor(accent)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(brand)
                        .frame(width: geo.size.width * min(1, max(0, booster.rateMBs / 12)))
                }
            }
            .frame(height: 6)
            Text(String(format: "累计下载 %.0f MB", booster.totalMB))
                .font(.caption2).foregroundColor(.secondary)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.06)))
    }

    // MARK: 明细

    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            row("Switch IP", booster.switchIP)
            row("代理端口", String(ClashClient.mixedPort))
            row("节点", booster.node)
            Text("VPN 出口：" + booster.exitIP)
                .font(.caption2).foregroundColor(.secondary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title).font(.caption).foregroundColor(.secondary)
                .frame(width: 72, alignment: .leading)
            Text(value).font(.caption).lineLimit(2).truncationMode(.middle)
            Spacer()
        }
    }

    // MARK: 指引

    private var guide: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Clash Verge 侧").font(.subheadline).fontWeight(.semibold)
            guideLines([
                "设置里打开「允许局域网连接 / Allow LAN」",
                "混合端口 Mixed Port = \(ClashClient.mixedPort)",
                "模式选「全局 / Global」，节点选香港或日本",
                "不需要开 TUN 模式、不需要动系统代理",
            ])
            Text("Switch 2 侧").font(.subheadline).fontWeight(.semibold)
            guideLines([
                "设置 → 网络 → 网络设置 → 选当前 WiFi → 更改设置",
                "Proxy Settings 启用：服务器 192.168.0.10，端口 \(ClashClient.mixedPort)",
                "DNS 设置：自动（或 119.29.29.29 / 180.76.76.76）",
                "保存 → 连接测试；需与 Mac 同一 WiFi，IP 为 192.168.0.x",
            ])
            Text("停用加速：在 Switch 里把 Proxy Settings 关掉即可。")
                .font(.caption).foregroundColor(.secondary)
        }
        .padding(.top, 6)
    }

    private func guideLines(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(lines, id: \.self) { Text($0) }
        }
        .font(.caption).foregroundColor(.secondary)
    }

    private var selfCheck: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(booster.checkPassed ? "系统网络配置自检通过" : "自检发现变化",
                  systemImage: booster.checkPassed ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                .font(.caption).fontWeight(.semibold)
                .foregroundColor(booster.checkPassed ? .green : .orange)
            ForEach(booster.checkResults, id: \.self) { line in
                Text(line).font(.caption2).foregroundColor(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack {
            Text("v1.0.2 · 零改动模式").font(.caption2).foregroundColor(.secondary)
            Spacer()
            Button("退出") { NSApp.terminate(nil) }
                .buttonStyle(.borderless).font(.caption)
        }
    }
}
