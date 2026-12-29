import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var booster: Booster
    @State private var showGuide = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            actionButton
            Divider()
            speedCard
            statusGrid
            DisclosureGroup("配置指引（首次使用看一次即可）", isExpanded: $showGuide) {
                guide
            }
            .font(.callout)
            if !booster.checkResults.isEmpty { selfCheck }
            footer
        }
        .padding(16)
        .frame(width: 380)
    }

    // MARK: 组件

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "gamecontroller.fill")
                .font(.title2)
                .foregroundColor(.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Switch Booster").font(.headline)
                Text("零改动模式 · 不碰 macOS 网络配置")
                    .font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            Circle()
                .fill(booster.isOn ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 9, height: 9)
        }
    }

    private var actionButton: some View {
        Button(action: { booster.toggle() }) {
            HStack {
                Image(systemName: booster.isOn ? "stop.fill" : "play.fill")
                Text(booster.isOn ? "关闭并恢复" : "一键开启加速")
                    .fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
        }
        .buttonStyle(.borderedProminent)
        .tint(booster.isOn ? .orange : .accentColor)
        .overlay(alignment: .bottom) {
            Text(booster.message).font(.caption).foregroundColor(.secondary)
                .offset(y: 20)
        }
        .padding(.bottom, 14)
    }

    private var speedCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Switch 实时下载").font(.caption).foregroundColor(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(String(format: "%.2f", booster.rateMBs))
                    .font(.system(size: 32, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("MB/s").font(.title3).foregroundColor(.secondary)
                Spacer()
                Text(String(format: "%.1f Mbps", booster.rateMbps))
                    .font(.callout).foregroundColor(.secondary)
            }
            HStack(spacing: 12) {
                Label("\(booster.connectionCount) 条连接", systemImage: "link")
                Label(String(format: "累计 %.0f MB", booster.totalMB), systemImage: "arrow.down.circle")
            }
            .font(.caption).foregroundColor(.secondary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
    }

    private var statusGrid: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("Clash Verge", booster.clashRunning ? "运行中" : "未运行", ok: booster.clashRunning)
            row("Allow LAN", booster.allowLAN ? "true" : "false", ok: booster.allowLAN)
            row("模式", booster.mode, ok: booster.mode == "global")
            row("端口", String(ClashClient.mixedPort), ok: true)
            row("Switch IP", booster.switchIP, ok: booster.switchIP != "未检测到")
            row("节点", booster.node, ok: booster.node != "-")
            Text("VPN 出口：" + booster.exitIP)
                .font(.caption).foregroundColor(.secondary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }

    private func row(_ title: String, _ value: String, ok: Bool) -> some View {
        HStack {
            Text(title).foregroundColor(.secondary).frame(width: 92, alignment: .leading)
            Text(value).lineLimit(1).truncationMode(.middle)
            Spacer()
            if ok { Image(systemName: "checkmark.circle.fill").foregroundColor(.green).font(.caption) }
        }
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Clash Verge 侧").font(.subheadline).fontWeight(.semibold)
            VStack(alignment: .leading, spacing: 3) {
                Text("1. 设置里打开「允许局域网连接 / Allow LAN」")
                Text("2. 混合端口 Mixed Port = \(ClashClient.mixedPort)")
                Text("3. 模式选「全局 / Global」，节点选香港或日本")
                Text("4. 不需要开 TUN 模式、不需要动系统代理")
            }
            .font(.caption).foregroundColor(.secondary)
            Text("Switch 2 侧").font(.subheadline).fontWeight(.semibold)
            VStack(alignment: .leading, spacing: 3) {
                Text("1. 设置 → 网络 → 网络设置 → 选当前 WiFi → 更改设置")
                Text("2. Proxy Settings 启用：服务器 192.168.0.10，端口 \(ClashClient.mixedPort)")
                Text("3. DNS 设置：自动（或 119.29.29.29 / 180.76.76.76）")
                Text("4. 保存 → 连接测试；需与 Mac 同一 WiFi，IP 为 192.168.0.x")
            }
            .font(.caption).foregroundColor(.secondary)
            Text("停用加速：在 Switch 里把 Proxy Settings 关掉即可。")
                .font(.caption).foregroundColor(.secondary)
        }
        .padding(.top, 6)
    }

    private var selfCheck: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(booster.checkPassed ? "系统网络配置自检通过" : "自检发现变化",
                  systemImage: booster.checkPassed ? "checkmark.shield" : "exclamationmark.shield")
                .font(.caption).fontWeight(.semibold)
                .foregroundColor(booster.checkPassed ? .green : .orange)
            ForEach(booster.checkResults, id: \.self) { line in
                Text(line).font(.caption2).foregroundColor(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack {
            Text("v1.0.0").font(.caption2).foregroundColor(.secondary)
            Spacer()
            Button("退出") { NSApp.terminate(nil) }
                .buttonStyle(.borderless).font(.caption)
        }
    }
}
