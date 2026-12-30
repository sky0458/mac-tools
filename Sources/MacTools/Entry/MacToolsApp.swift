#if os(macOS)
import AppKit

@main
@MainActor
enum MacToolsApp {
    static func main() {
        if CommandLine.arguments.dropFirst() == ["--version"] {
            let info = Bundle.main.infoDictionary
            let version = info?["CFBundleShortVersionString"] as? String ?? "development"
            print("MacTools \(version)")
            return
        }
        let application = NSApplication.shared
        let entry = ApplicationEntry()
        application.delegate = entry
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(entry) { application.run() }
    }
}

@MainActor
private final class ApplicationEntry: NSObject, NSApplicationDelegate {
    private let actions = HostActions()
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "桌面工具箱")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "桌面工具箱"
            button.setAccessibilityLabel("桌面工具箱")
        }
        let menu = NSMenu()
        let inventory = menu.addItem(withTitle: "菜单栏项目…", action: #selector(showMenuBarInventory), keyEquivalent: "")
        inventory.target = self
        let restore = menu.addItem(withTitle: "恢复菜单栏显示", action: #selector(restoreMenuBar), keyEquivalent: "")
        restore.target = self
        let settings = menu.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "退出桌面工具箱", action: #selector(quitApplication), keyEquivalent: "q")
        quit.target = self
        item.menu = menu
        statusItem = item
        actions.setEntrance(item)
        actions.start()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        actions.onActivate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        actions.restoreMenuBar()
        actions.openSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        actions.stop()
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    @objc private func showSettings() { actions.openSettings() }
    @objc private func showMenuBarInventory() { actions.openMenuBarInventory() }
    @objc private func restoreMenuBar() { actions.restoreMenuBar() }
    @objc private func quitApplication() { actions.quit() }
}
#else
@main
enum MacToolsApp {
    static func main() { print("MacTools requires macOS 14 or later.") }
}
#endif
