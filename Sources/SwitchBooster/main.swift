import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let booster = Booster()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()

        // 菜单栏：使用 macOS 标准 SF Symbols 手柄，模板着色随深浅模式自动变化
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let icon = NSImage(systemSymbolName: "gamecontroller.fill",
                               accessibilityDescription: "Switch Booster") ?? NSImage()
            icon.isTemplate = true
            icon.size = NSSize(width: 20, height: 20)
            button.image = icon
            button.action = #selector(togglePopover)
            button.target = self
        }

        popover.contentViewController = NSHostingController(
            rootView: ContentView().environmentObject(booster)
        )
        popover.contentSize = NSSize(width: 380, height: 640)
        popover.behavior = .transient

        // 桌面窗口：双击应用即可打开，与菜单栏面板共用同一份状态
        let mainWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 700),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        mainWindow.title = "Switch Booster"
        mainWindow.contentViewController = NSHostingController(
            rootView: ContentView().environmentObject(booster)
        )
        mainWindow.setFrameAutosaveName("SwitchBoosterMainWindow")
        mainWindow.center()
        mainWindow.makeKeyAndOrderFront(nil)
        window = mainWindow
        NSApp.activate(ignoringOtherApps: true)

        booster.refresh()
    }

    /// 纯代码 AppKit 应用默认没有主菜单，Cmd+Q / 退出菜单项不会被绑定，
    /// 必须手动建一个应用菜单，把 ⌘Q 指向 NSApplication.terminate(_:)。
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

    // 关掉窗口后再双击应用，重新显示同一个窗口而不是新建
    func applicationShouldHandleReopen(_ sender: NSApplication,
                                       hasVisibleWindows flag: Bool) -> Bool {
        if !flag { window?.makeKeyAndOrderFront(nil) }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // 退出时自动恢复，不留下任何改动
        booster.restoreSync()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
