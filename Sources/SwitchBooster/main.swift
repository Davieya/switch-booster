import AppKit
import SwiftUI

/// `SwitchBooster --selftest [订阅地址]`：不开界面，验证内核管理逻辑（见 CoreManager.swift）
if let index = CommandLine.arguments.firstIndex(of: "--selftest") {
    exit(SelfTest.run(subscription: CommandLine.arguments[safe: index + 1]
        ?? "https://invalid.example.invalid/sub"))
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let booster = Booster()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()

        // 「关闭窗口 = 退出 App = 内核停止」。不做菜单栏常驻，是为了守住
        // 「关掉之后电脑回到原样」这个承诺：只要 App 还活着，内核就可能还在跑。
        let mainWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 780),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        mainWindow.title = "Switch Booster"
        // 用固定尺寸的 NSHostingView 填满窗口，而不是 NSHostingController：
        // 后者会按 SwiftUI 内容的「理想尺寸」缩放窗口，而 ScrollView 没有固有高度，
        // 窗口会被压成只剩顶栏。固定 420×780，ScrollView 吃掉剩余高度。
        let hosting = NSHostingView(
            rootView: ContentView().environmentObject(booster)
        )
        hosting.frame = NSRect(x: 0, y: 0, width: 420, height: 780)
        hosting.autoresizingMask = [.width, .height]
        mainWindow.contentView = hosting
        // 名字带 V2：不要沿用 v1 保存的 380×700 窗口尺寸
        mainWindow.setFrameAutosaveName("SwitchBoosterMainWindowV2")
        mainWindow.center()
        mainWindow.makeKeyAndOrderFront(nil)
        window = mainWindow
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 纯代码 AppKit 应用默认没有主菜单，Cmd+Q / Cmd+W 不会被绑定，必须手动建。
    private func buildMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)

        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "关于 Switch Booster",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "退出 Switch Booster",
                        action: #selector(NSApplication.terminate(_:)),
                        keyEquivalent: "q")

        // 纯代码 AppKit 应用默认没有「编辑」菜单，⌘C / ⌘V / ⌘X / ⌘A 不会被绑定，
        // 订阅链接输入框里就无法粘贴。必须手动建一个标准编辑菜单。
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        editItem.submenu = editMenu
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let windowItem = NSMenuItem()
        mainMenu.addItem(windowItem)
        let windowMenu = NSMenu(title: "窗口")
        windowItem.submenu = windowMenu
        windowMenu.addItem(withTitle: "关闭",
                           action: #selector(NSWindow.performClose(_:)),
                           keyEquivalent: "w")
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// 机场网站的「一键导入」按钮：clash://install-config?url=…
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { booster.handleIncomingURL(url) }
    }

    // Cmd+Q / 注销 / 关机：同步停掉内核，不留进程
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        booster.shutdown()
        return .terminateNow
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
