import SwiftUI
import AppKit

/// 界面按 design/design-spec.md 实现：
/// A 首次设置 / B 待机 / C 启动中 / D1 加速中(指引展开) / D2 加速中(指引折叠) / E 关闭后 / F 失败 / G 清除确认
struct ContentView: View {
    @EnvironmentObject var booster: Booster
    @State private var subscriptionInput = ""
    @State private var confirmClear = false
    @State private var guideExpanded = true
    @State private var guideAutoCollapsed = false
    @State private var showNodePicker = false

    private let brand = LinearGradient(
        colors: [Color(red: 0.30, green: 0.56, blue: 1.00),
                 Color(red: 0.59, green: 0.36, blue: 0.96)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    private let accent = Color(red: 0.36, green: 0.50, blue: 0.98)
    private let success = Color(red: 0.14, green: 0.54, blue: 0.24)
    private let failure = Color(red: 0.79, green: 0.20, blue: 0.00)
    private let cardFill = Color.primary.opacity(0.045)
    private let cardFillFlat = Color.primary.opacity(0.035)

    var body: some View {
        VStack(spacing: 0) {
            hero
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if booster.phase == .needsSubscription {
                        setupCard
                    } else {
                        mainContent
                    }
                }
                .padding(16)
            }
        }
        .frame(minWidth: 420, maxWidth: .infinity, minHeight: 780, maxHeight: .infinity)
        .onReceive(booster.$pendingSubscriptionURL) { url in
            if !url.isEmpty { subscriptionInput = url }
        }
        .onReceive(booster.$switchIP.removeDuplicates()) { ip in
            // Switch 一连上，指引自动折叠一次；用户之后可手动再展开
            if ip != "未检测到", !guideAutoCollapsed {
                guideAutoCollapsed = true
                withAnimation(.easeInOut(duration: 0.2)) { guideExpanded = false }
            }
        }
    }

    // MARK: 顶部品牌区

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            brand
            HStack(spacing: 12) {
                icon
                    .frame(width: 46, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Switch Booster").font(.title3).fontWeight(.bold).foregroundColor(.white)
                    Text("让 Switch 的下载走你自己的机场节点")
                        .font(.caption).foregroundColor(.white.opacity(0.85))
                }
                Spacer()
                statusPill
            }
            .padding(16)
        }
        .frame(height: 88)
    }

    private var icon: some View {
        Group {
            if let path = Bundle.main.path(forResource: "AppIcon", ofType: "icns"),
               let image = NSImage(contentsOfFile: path) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "gamecontroller.fill")
                    .resizable().aspectRatio(contentMode: .fit)
                    .foregroundColor(.white)
            }
        }
    }

    private var statusPill: some View {
        let (text, color): (String, Color) = {
            switch booster.phase {
            case .running: return ("加速中", .green)
            case .starting, .stopping: return (booster.phase == .starting ? "启动中" : "恢复中", Color(red: 1.0, green: 0.74, blue: 0.18))
            case .needsSubscription, .idle: return ("未开启", Color.white.opacity(0.55))
            }
        }()
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.caption2).fontWeight(.medium).foregroundColor(.white)
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(Capsule().fill(Color.white.opacity(0.18)))
    }

    // MARK: A 首次设置

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("第一次使用，需要一个机场订阅").font(.headline)
            Text("加速靠的是你购买的 VPN 套餐里的节点。把订阅链接贴到下面即可——它和你在 Clash Verge 里用的是同一个链接，两边各用各的，互不影响。")
                .font(.callout).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("https://…  机场提供的订阅链接", text: $subscriptionInput)
                .textFieldStyle(.roundedBorder)
                .font(.callout)
                .disableAutocorrection(true)
                .onSubmit { booster.saveSubscription(subscriptionInput) }
            Button {
                subscriptionInput = booster.clipboardSubscriptionURL() ?? subscriptionInput
            } label: {
                Label("粘贴剪贴板里的链接", systemImage: "doc.on.clipboard")
            }
            .buttonStyle(.link)
            .font(.caption)
            Button {
                booster.saveSubscription(subscriptionInput)
            } label: {
                Text("保存").fontWeight(.semibold)
                    .frame(maxWidth: .infinity).padding(.vertical, 9)
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .disabled(subscriptionInput.trimmingCharacters(in: .whitespaces).isEmpty)

            if !booster.clashVergeProfiles.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("或者从 Clash Verge 里导入").font(.caption).foregroundColor(.secondary)
                        + Text("（只读取已保存的订阅链接，不做别的）").font(.caption).foregroundColor(.secondary.opacity(0.8))
                    ForEach(booster.clashVergeProfiles, id: \.url) { profile in
                        Button {
                            subscriptionInput = profile.url
                        } label: {
                            Label(profile.name, systemImage: "link")
                                .font(.callout).lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(accent)
                    }
                }
            }
            Text("订阅链接只保存在本机 ~/Library/Application Support/SwitchBooster（权限仅本人可读），不会上传到任何地方。")
                .font(.caption2).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !booster.prefs.subscriptionURL.isEmpty {
                Button {
                    booster.cancelEditSubscription()
                } label: {
                    Text("返回，不修改").frame(maxWidth: .infinity).padding(.vertical, 7)
                }
                .buttonStyle(.bordered)
            }
            if let err = booster.errorText {
                Text(err).font(.caption).foregroundColor(failure)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(cardFill))
    }

    // MARK: 主界面 B / C / D / E / F

    private var mainContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            badges
            actionButton
            if let err = booster.errorText { errorCard(err) }
            if booster.isRunning {
                if guideExpanded { guideCard } else { guideCollapsed }
                if booster.showTroubleshoot { troubleshootCard }
                speedCard
                detailsCard
            }
            if !booster.restoreLines.isEmpty { restoreCard }
            footer
        }
    }

    private var badges: some View {
        HStack(spacing: 7) {
            badge("内核 " + (booster.isRunning ? "运行中" : "未运行"), ok: booster.isRunning)
            if booster.isRunning {
                badge("0.0.0.0:\(booster.port)", ok: true)
                let connected = booster.switchIP != "未检测到"
                badge(connected ? "Switch 已连接" : "Switch 未连接", ok: connected)
                if booster.nintendoTraffic { badge("任天堂 CDN", ok: true) }
            }
            Spacer()
        }
    }

    private func badge(_ text: String, ok: Bool) -> some View {
        Text(text)
            .font(.caption2).fontWeight(.medium).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(ok ? Color.green.opacity(0.14) : Color.primary.opacity(0.07)))
            .foregroundColor(ok ? success : .secondary)
    }

    private var actionButton: some View {
        VStack(spacing: 6) {
            Button {
                booster.isRunning ? booster.stop() : booster.start()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: booster.isRunning ? "stop.fill" : "bolt.fill")
                    Text(buttonTitle).fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(booster.isRunning ? .orange : accent)
            .disabled(booster.isBusy)
            Text(booster.message)
                .font(.caption).foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var buttonTitle: String {
        switch booster.phase {
        case .running: return "关闭并恢复"
        case .starting: return "正在开启…"
        case .stopping: return "正在恢复…"
        case .idle, .needsSubscription: return "一键开启加速"
        }
    }

    // MARK: F 错误卡

    private func errorCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline).fontWeight(.semibold)
                .foregroundColor(failure)
                .fixedSize(horizontal: false, vertical: true)
            Text("可以点上方按钮重试；如果反复失败，请检查订阅链接是否正确、机场服务器是否可访问。")
                .font(.callout).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("修改订阅") {
                subscriptionInput = booster.prefs.subscriptionURL
                booster.editSubscription()
            }
            .buttonStyle(.bordered).controlSize(.small)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.10)))
    }

    // MARK: D1 指引（展开）

    private var guideCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Label("在 Switch 上设置代理", systemImage: "gamecontroller")
                    .font(.subheadline).fontWeight(.semibold)
                Text("只需做一次").font(.caption).foregroundColor(.secondary)
            }
            if booster.addressUnchanged {
                Label("代理地址和上次一样，Switch 上不用改", systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundColor(success)
            } else {
                Label("首次使用或地址变了：请按下面的地址在 Switch 上填一次", systemImage: "exclamationmark.circle.fill")
                    .font(.caption).foregroundColor(.orange)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("1. 设置 → 互联网 → 互联网设置 → 选择当前 Wi-Fi → 更改设置")
                Text("2. 「代理服务器设置」改为开启")
                Text("3. 填入下面的地址和端口")
                Text("4. 保存 → 连接测试")
            }
            .font(.callout).foregroundColor(.secondary)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("服务器地址（这台 Mac）").font(.caption2).foregroundColor(.secondary)
                    Text(booster.macIP)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundColor(accent)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text("端口").font(.caption2).foregroundColor(.secondary)
                    Text(verbatim: String(booster.port))
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundColor(accent)
                        .textSelection(.enabled)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(accent.opacity(0.08)))
            Text("Switch 必须和这台 Mac 在同一个 Wi-Fi 下。关闭加速后 Switch 的连接测试会失败，属正常现象；下次开启后无需重新填写。")
                .font(.caption2).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Mac 的 IP 变了就要在 Switch 上重新填。想一劳永逸：在路由器里给这台 Mac 绑定固定 IP（DHCP 静态分配）。")
                .font(.caption2).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(cardFill))
    }

    // MARK: Switch 迟迟未连接时的排查步骤

    private var troubleshootCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Switch 还没连上？按顺序检查", systemImage: "questionmark.circle")
                .font(.subheadline).fontWeight(.semibold).foregroundColor(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("1. Switch 和这台 Mac 连的是同一个 Wi-Fi，而且不是访客网络")
                Text(verbatim: "2. Switch 代理设置里的地址 = \(booster.macIP)，端口 = \(booster.port)")
                Text("3. 路由器没开「AP 隔离 / 客户端隔离」（访客网络通常默认开着）")
                Text("4. macOS 防火墙允许了 Switch Booster 的内核接受传入连接")
            }
            .font(.callout).foregroundColor(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.08)))
    }

    // MARK: D2 指引（折叠成一行）

    private var guideCollapsed: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { guideExpanded = true }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").font(.caption).fontWeight(.bold).foregroundColor(.green)
                Text("Switch 已连接").font(.callout).fontWeight(.semibold).foregroundColor(success)
                Text(booster.switchIP).font(.system(.callout, design: .monospaced))
                Spacer()
                Text(verbatim: "代理地址 \(booster.macIP):\(booster.port)")
                    .font(.caption).foregroundColor(.secondary).lineLimit(1)
                Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12).fill(cardFillFlat))
        }
        .buttonStyle(.plain)
    }

    // MARK: 速率

    private var speedCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Switch 实时下载", systemImage: "arrow.down.circle.fill")
                    .font(.caption).foregroundColor(.secondary)
                Spacer()
                Text(verbatim: "\(booster.connectionCount) 条连接")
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
                        .frame(width: geo.size.width * min(1, max(0, booster.rateMBs / max(12, booster.peakRate))))
                }
            }
            .frame(height: 6)
            if booster.peakRate > 12 {
                Text(String(format: "峰值 %.1f MB/s", booster.peakRate)).font(.caption2).foregroundColor(.secondary)
            }
            Text(String(format: "本次累计下载 %.0f MB", booster.totalMB))
                .font(.caption2).foregroundColor(.secondary)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(cardFill))
    }

    // MARK: 明细（节点 / Switch IP / 出口 IP）

    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("节点").font(.caption).foregroundColor(.secondary).frame(width: 72, alignment: .leading)
                nodePicker
            }
            row("Switch IP", booster.switchIP)
            row("出口 IP", booster.exitIP)
            if !booster.subscriptionInfo.isEmpty {
                Text(booster.subscriptionInfo.joined(separator: "  ·  "))
                    .font(.caption2).foregroundColor(.secondary)
                    .lineLimit(2)
            }
            HStack(spacing: 6) {
                Text("订阅更新于" + (booster.subscriptionUpdated.map { " \($0)" } ?? " 未知") + "，每周自动刷新")
                    .font(.caption2).foregroundColor(.secondary)
                Button {
                    booster.updateSubscription()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise").font(.caption2)
                        Text("更新").font(.caption)
                    }
                }
                .buttonStyle(.link)
                .disabled(booster.updatingSubscription)
                .help("立刻重新拉取订阅并重测节点延迟")
                Spacer()
            }
            .padding(.top, 2)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(cardFillFlat))
    }

    /// 当前生效的节点名：Auto 时显示 Auto 组实际选中的节点
    private var effectiveNode: String {
        booster.currentNode == CoreManager.autoGroupName ? booster.autoNode : booster.currentNode
    }

    /// 「[Auto] 香港 01 · 86 ms ▾」，点开是按延迟排序的节点面板
    private var nodePicker: some View {
        let isAuto = booster.currentNode == CoreManager.autoGroupName
        return HStack(spacing: 6) {
            Button {
                showNodePicker = true
            } label: {
                HStack(spacing: 6) {
                    Text(isAuto ? "Auto" : "手动")
                        .font(.caption2).fontWeight(.medium).foregroundColor(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5).fill(accent))
                    Text(effectiveNode.isEmpty ? "自动选择" : effectiveNode)
                        .font(.callout).lineLimit(1)
                    Spacer(minLength: 4)
                    if let state = booster.delays[effectiveNode] { delayText(state).font(.caption) }
                    Image(systemName: "chevron.down").font(.caption2).foregroundColor(.secondary)
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showNodePicker, arrowEdge: .bottom) { nodePopover }

            Button {
                booster.testAllDelays()
            } label: {
                if booster.testing {
                    ProgressView().controlSize(.small).frame(width: 16)
                } else {
                    Image(systemName: "arrow.clockwise").frame(width: 16)
                }
            }
            .buttonStyle(.borderless)
            .disabled(booster.testing)
            .help("测试所有节点的延迟")
        }
    }

    /// 节点面板：Auto 置顶，其余按延迟从低到高，超时/未测的排最后
    private var nodePopover: some View {
        VStack(spacing: 0) {
            HStack {
                Text("选择节点").font(.subheadline).fontWeight(.semibold)
                Spacer()
                Button {
                    booster.testAllDelays()
                } label: {
                    Label("测速", systemImage: "bolt.horizontal")
                }
                .controlSize(.small)
                .disabled(booster.testing)
            }
            .padding(12)
            Divider()
            List {
                ForEach(sortedNodeNames, id: \.self) { name in
                    Button {
                        booster.selectNode(name)
                        showNodePicker = false
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: name == booster.currentNode ? "checkmark" : "")
                                .foregroundColor(accent)
                                .frame(width: 12)
                            Text(name).lineLimit(1)
                            Spacer()
                            if let state = booster.delays[name == CoreManager.autoGroupName ? booster.autoNode : name] {
                                delayText(state)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
            .frame(width: 320, height: 300)
        }
    }

    private var sortedNodeNames: [String] {
        func rank(_ name: String) -> Int {
            let key = name == CoreManager.autoGroupName ? booster.autoNode : name
            switch booster.delays[key] {
            case .ms(let d): return d
            case .timeout: return 1_000_000
            case nil: return 2_000_000
            }
        }
        return booster.nodeNames.sorted { a, b in
            if a == CoreManager.autoGroupName { return true }
            if b == CoreManager.autoGroupName { return false }
            let (ra, rb) = (rank(a), rank(b))
            return ra == rb ? a < b : ra < rb
        }
    }

    /// 延迟文字：<200 绿、<500 橙、其余红；超时灰色
    private func delayText(_ state: DelayState) -> some View {
        switch state {
        case .ms(let d):
            return Text("\(d) ms").monospacedDigit()
                .foregroundColor(d < 250 ? success : (d < 400 ? accent : .orange))
        case .timeout:
            return Text("超时").foregroundColor(.secondary)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title).font(.caption).foregroundColor(.secondary)
                .frame(width: 72, alignment: .leading)
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(value == "未检测到" || value == "-" ? Color.secondary.opacity(0.6) : .primary)
                .lineLimit(2).truncationMode(.middle)
                .textSelection(.enabled)
            Spacer()
        }
    }

    // MARK: E 关闭后自检

    private var restoreCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(booster.restorePassed ? "已恢复：电脑回到开启前的状态" : "自检发现未清理的项目",
                  systemImage: booster.restorePassed ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                .font(.subheadline).fontWeight(.semibold)
                .foregroundColor(booster.restorePassed ? success : failure)
            ForEach(booster.restoreLines) { line in
                HStack(spacing: 6) {
                    Image(systemName: line.ok ? "checkmark" : "xmark")
                        .font(.caption2).fontWeight(.bold)
                        .foregroundColor(line.ok ? .green : .orange)
                    Text(line.label).font(.caption).foregroundColor(.secondary)
                }
            }
            Text("本 App 不修改系统代理、DNS、路由、防火墙，也不碰 Clash Verge。")
                .font(.caption2).foregroundColor(.secondary)
                .padding(.top, 3)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(cardFillFlat))
    }

    // MARK: 底栏

    private var footer: some View {
        HStack(spacing: 14) {
            if !booster.isRunning && !booster.isBusy {
                Button("修改订阅") {
                    subscriptionInput = booster.prefs.subscriptionURL
                    booster.editSubscription()
                }
                .buttonStyle(.borderless).font(.caption).foregroundColor(accent)
            }
            Spacer()
            Button {
                confirmClear = true
            } label: {
                Text("清除数据")
                    .font(.caption)
                    .foregroundColor(booster.isBusy || booster.isRunning ? Color.secondary.opacity(0.5) : accent)
            }
            .buttonStyle(.borderless)
            .disabled(booster.isBusy || booster.isRunning)
            .help("删除保存在本机的订阅链接、节点偏好和缓存")
            Button("退出") { NSApp.terminate(nil) }
                .buttonStyle(.borderless).font(.caption).foregroundColor(accent)
        }
        .padding(.top, 2)
        .alert("确认清除本 App 的全部数据？", isPresented: $confirmClear) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) { booster.clearAllData() }
        } message: {
            Text("会删除保存在本机的订阅链接、节点偏好和缓存。不影响系统设置，也不影响 Clash Verge。")
        }
    }
}
