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
    private var statusMenu: NSMenu?
    private var displayedMode: HostActions.MenuBarButtonMode?
    private weak var launcherMenuItem: NSMenuItem?
    private weak var notesMenuItem: NSMenuItem?
    private weak var notesVisibilityItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(pressStatusItem(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        let menu = NSMenu()
        launcherMenuItem = addCommand(localized("启动器…"), symbol: "square.grid.2x2", action: #selector(showLauncher), to: menu)
        notesMenuItem = addCommand(localized("便签…"), symbol: "note.text", action: #selector(showNotes), to: menu)
        notesVisibilityItem = addCommand(localized("显示或隐藏所有便签"), symbol: "rectangle.on.rectangle", action: #selector(toggleNoteWindows), to: menu)
        menu.addItem(.separator())
        addCommand(localized("菜单栏项目…"), symbol: "menubar.rectangle", action: #selector(showMenuBarInventory), to: menu)
        addCommand(localized("整理菜单栏…"), symbol: "slider.horizontal.3", action: #selector(arrangeMenuBar), to: menu)
        addCommand(localized("展开或收起隐藏项目"), symbol: "chevron.left.chevron.right", action: #selector(toggleHidden), to: menu)
        addCommand(localized("显示或收起始终隐藏项目"), symbol: "eye", action: #selector(toggleAlwaysHidden), to: menu)
        addCommand(localized("恢复菜单栏显示"), symbol: "arrow.counterclockwise", action: #selector(restoreMenuBar), to: menu)
        menu.addItem(.separator())
        addCommand(localized("暂停输入修改"), symbol: "pause.circle", action: #selector(suspendInput), to: menu)
        addCommand(localized("恢复键盘默认"), symbol: "keyboard", action: #selector(restoreKeyboardDefaults), to: menu)
        menu.addItem(.separator())
        addCommand(localized("设置…"), symbol: "gearshape", action: #selector(showSettings), key: ",", to: menu)
        addCommand(localized("退出桌面工具箱"), symbol: "power", action: #selector(quitApplication), key: "q", to: menu)
        menu.delegate = self
        statusMenu = menu
        statusItem = item
        actions.setEntrance(item)
        actions.onMenuBarButtonChange = { [weak self] in self?.refreshStatusButton() }
        actions.start()
        refreshStatusButton()
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(
            self, selector: #selector(sessionActivated), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil
        )
        workspace.addObserver(
            self, selector: #selector(sessionDeactivated), name: NSWorkspace.sessionDidResignActiveNotification, object: nil
        )
        PerformanceTrace.mark("Menu Bar Ready")
    }

    private func refreshStatusButton() {
        guard let item = statusItem, let button = item.button else { return }
        let mode = actions.menuBarButtonMode
        guard mode != displayedMode else { return }
        displayedMode = mode
        let title: String
        switch mode {
        case .menu: title = localized("桌面工具箱")
        case .arrange: title = localized("整理菜单栏…")
        case .expand: title = localized("展开隐藏项目")
        case .collapse: title = localized("收起菜单栏项目")
        }
        let length = mode == .menu ? NSStatusItem.squareLength : NSStatusBar.system.thickness + 9
        if item.length != length { item.length = length }
        button.image = StatusItemArtwork.make(itemsAreShown: mode == .menu ? nil : mode == .collapse)
        button.toolTip = mode == .menu ? title : title + " · " + localized("⌥ 点击切换全部，右键打开工具箱")
        button.setAccessibilityLabel(title)
    }

    @objc private func pressStatusItem(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let modifiers = event?.modifierFlags.intersection(.deviceIndependentFlagsMask) ?? []
        if event?.type == .rightMouseUp || modifiers.contains(.control) || actions.menuBarButtonMode == .menu {
            guard let statusItem, let statusMenu else { return }
            // AppKit anchors and tracks the context menu at the actual status item.
            statusItem.menu = statusMenu
            defer { statusItem.menu = nil }
            sender.performClick(nil)
        } else if !modifiers.contains(.command) {
            actions.toggleSection(alwaysHidden: modifiers.contains(.option))
        }
    }

    @discardableResult
    private func addCommand(_ title: String, symbol: String, action: Selector, key: String = "", to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        actions.onActivate()
    }

    func menuWillOpen(_ menu: NSMenu) {
        launcherMenuItem?.title = actions.launcherEnabled ? localized("启动器…") : localized("启用并打开启动器…")
        notesMenuItem?.title = actions.notesEnabled ? localized("便签…") : localized("启用并打开便签…")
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
    @objc private func arrangeMenuBar() { actions.arrangeMenuBar() }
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
