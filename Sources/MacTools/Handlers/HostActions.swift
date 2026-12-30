#if os(macOS)
import AppKit
import SwiftUI

/// Handles application commands. The settings window is only created when requested.
@MainActor
final class HostActions {
    private var settings: NSWindowController?
    private let shortcut = SettingsShortcutHandler()
    private var loginItem: LoginItemHandler?
    private var inventoryWindow: NSWindowController?

    func start() {
        shortcut.start { [weak self] in self?.openSettings() }
    }

    func stop() {
        shortcut.stop()
    }

    func openSettings() {
        if settings == nil {
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            let loginItem = LoginItemHandler()
            self.loginItem = loginItem
            let root = HostSettingsView(version: version, menuBar: MenuBarAccessHandler(),
                                        shortcut: shortcut, loginItem: loginItem)
            let window = NSWindow(contentViewController: NSHostingController(rootView: root))
            window.title = "桌面工具箱设置"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 496, height: 330))
            window.center()
            settings = NSWindowController(window: window)
        }
        loginItem?.refresh()
        settings?.showWindow(nil)
        NSApp.activate()
        settings?.window?.makeKeyAndOrderFront(nil)
    }

    func quit() {
        NSApp.terminate(nil)
    }

    func openMenuBarInventory() {
        if inventoryWindow == nil {
            let window = NSWindow(contentViewController: MenuBarListController())
            window.title = "菜单栏项目"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 410, height: 320)
            window.setContentSize(NSSize(width: 460, height: 390))
            window.center()
            inventoryWindow = NSWindowController(window: window)
        }
        inventoryWindow?.showWindow(nil)
        NSApp.activate()
        if let window = inventoryWindow?.window {
            window.makeKeyAndOrderFront(nil)
            (window.contentViewController as? MenuBarListController)?.showInventory()
        }
    }
}
#endif
