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
private final class ApplicationEntry: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let actions = HostActions()
    private var statusItem: NSStatusItem?
    private weak var launcherMenuItem: NSMenuItem?
    private weak var notesMenuItem: NSMenuItem?
    private weak var notesVisibilityItem: NSMenuItem?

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
        let launcher = menu.addItem(withTitle: "启动器…", action: #selector(showLauncher), keyEquivalent: "")
        launcher.target = self
        launcherMenuItem = launcher
        let notes = menu.addItem(withTitle: "便签…", action: #selector(showNotes), keyEquivalent: "")
        notes.target = self
        notesMenuItem = notes
        let toggleNotes = menu.addItem(withTitle: "显示或隐藏所有便签", action: #selector(toggleNoteWindows), keyEquivalent: "")
        toggleNotes.target = self
        notesVisibilityItem = toggleNotes
        menu.addItem(.separator())
        let inventory = menu.addItem(withTitle: "菜单栏项目…", action: #selector(showMenuBarInventory), keyEquivalent: "")
        inventory.target = self
        let hidden = menu.addItem(withTitle: "展开或收起隐藏项目", action: #selector(toggleHidden), keyEquivalent: "")
        hidden.target = self
        let alwaysHidden = menu.addItem(withTitle: "显示或收起始终隐藏项目", action: #selector(toggleAlwaysHidden), keyEquivalent: "")
        alwaysHidden.target = self
        let restore = menu.addItem(withTitle: "恢复菜单栏显示", action: #selector(restoreMenuBar), keyEquivalent: "")
        restore.target = self
        let pauseInput = menu.addItem(withTitle: "暂停输入修改", action: #selector(suspendInput), keyEquivalent: "")
        pauseInput.target = self
        let restoreKeyboard = menu.addItem(withTitle: "恢复键盘默认", action: #selector(restoreKeyboardDefaults), keyEquivalent: "")
        restoreKeyboard.target = self
        let settings = menu.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "退出桌面工具箱", action: #selector(quitApplication), keyEquivalent: "q")
        quit.target = self
        menu.delegate = self
        item.menu = menu
        statusItem = item
        actions.setEntrance(item)
        actions.start()
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(
            self, selector: #selector(sessionActivated), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil
        )
        workspace.addObserver(
            self, selector: #selector(sessionDeactivated), name: NSWorkspace.sessionDidResignActiveNotification, object: nil
        )
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        actions.onActivate()
    }

    func menuWillOpen(_ menu: NSMenu) {
        launcherMenuItem?.title = actions.launcherEnabled ? "启动器…" : "启用并打开启动器…"
        notesMenuItem?.title = actions.notesEnabled ? "便签…" : "启用并打开便签…"
        notesVisibilityItem?.isHidden = !actions.notesEnabled
        actions.setStatusMenuOpen(true)
    }
    func menuDidClose(_ menu: NSMenu) { actions.setStatusMenuOpen(false) }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        actions.restoreMenuBar()
        actions.openSettings()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let recovering = actions.prepareToQuit { sender.reply(toApplicationShouldTerminate: $0) }
        return recovering ? .terminateLater : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        actions.stop()
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    @objc private func showSettings() { actions.openSettings() }
    @objc private func showLauncher() { actions.showLauncher() }
    @objc private func showNotes() { actions.showNotes() }
    @objc private func toggleNoteWindows() { actions.toggleNotes() }
    @objc private func showMenuBarInventory() { actions.openMenuBarInventory() }
    @objc private func toggleHidden() { actions.toggleSection(alwaysHidden: false) }
    @objc private func toggleAlwaysHidden() { actions.toggleSection(alwaysHidden: true) }
    @objc private func restoreMenuBar() { actions.restoreMenuBar() }
    @objc private func suspendInput() { actions.pauseInput() }
    @objc private func restoreKeyboardDefaults() { actions.restoreKeyboard() }
    @objc private func quitApplication() { actions.quit() }
    @objc private func willSleep(_ notification: Notification) { actions.onSleep(true) }
    @objc private func didWake(_ notification: Notification) { actions.onSleep(false) }
    @objc private func sessionActivated(_ notification: Notification) { actions.onSessionActive(true) }
    @objc private func sessionDeactivated(_ notification: Notification) { actions.onSessionActive(false) }
}
#else
@main
enum MacToolsApp {
    static func main() { print("MacTools requires macOS 14 or later.") }
}
#endif
