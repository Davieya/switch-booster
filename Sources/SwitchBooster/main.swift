import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let booster = Booster()
    private var window: NSWindow!

    func applicationDidFinishLaunching(_ notification: Notification) {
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
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 700),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Switch Booster"
        window.contentViewController = NSHostingController(
            rootView: ContentView().environmentObject(booster)
        )
        window.setFrameAutosaveName("SwitchBoosterMainWindow")
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        booster.refresh()
    }

    // 关掉窗口后再双击应用，重新显示同一个窗口而不是新建
    func applicationShouldHandleReopen(_ sender: NSApplication,
                                       hasVisibleWindows flag: Bool) -> Bool {
        if !flag { window.makeKeyAndOrderFront(nil) }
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
