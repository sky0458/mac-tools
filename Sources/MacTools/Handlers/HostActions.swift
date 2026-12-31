#if os(macOS)
import AppKit
import MacToolsCore
import SwiftUI

/// Handles application commands. The settings window is only created when requested.
@MainActor
final class HostActions {
    private var settings: NSWindowController?
    private let globalShortcuts = GlobalShortcutAdapter()
    private lazy var shortcutPreferences = ShortcutPreferences(repository: SettingsFile.repository())
    private lazy var shortcut = SettingsShortcutHandler(
        action: .settings, preferences: shortcutPreferences, adapter: globalShortcuts
    )
    private lazy var launcherShortcut = SettingsShortcutHandler(
        action: .launcher, preferences: shortcutPreferences, adapter: globalShortcuts
    )
    private var loginItem: LoginItemHandler?
    private var inventoryWindow: NSWindowController?
    private var launcherPanel: NSPanel?
    private lazy var launcher = LauncherHandler(store: LauncherLibraryStore(repository: SettingsFile.launcherRepository()))
    private let shelving = MenuBarShelvingHandler()
    private let sections = MenuBarSectionsHandler()
    private let input = SessionInputCoordinator()
    private lazy var scroll = VerticalScrollHandler(input: input)
    private let keyboard = LocalKeyboardHandler()
    private lazy var remoteKeyboard = RemoteKeyboardHandler(
        input: input,
        claim: { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.keyboard.reserveForRemoteKeyboard()
        },
        releaseClaim: { [weak self] in self?.keyboard.releaseRemoteKeyboard() }
    )
    private var sleeping = false
    private var sessionActive = true
    private lazy var menuBar = MenuBarAccessHandler(onDisabled: { [weak self] in self?.restoreMenuBar() })

    func start() {
        shelving.onShelvingChanged = { [weak self] running in self?.menuBar.showShelvingState(running) }
        sections.onStateChanged = { [weak self] running in self?.menuBar.showShelvingState(running) }
        shortcut.start { [weak self] in self?.openSettings() }
        launcherShortcut.start { [weak self] in self?.openLauncher(toggle: true) }
        Task { @MainActor [weak self] in self?.scroll.refresh() }
        keyboard.restore()
    }

    func stop() {
        remoteKeyboard.stop()
        scroll.pause()
        shortcut.stop()
        launcherShortcut.stop()
        launcherPanel?.orderOut(nil)
        restoreMenuBar()
    }

    func setEntrance(_ item: NSStatusItem) {
        shelving.entrance = item
        sections.entrance = item
    }

    func onActivate() {
        scroll.refresh()
        keyboard.onActivate()
        remoteKeyboard.refresh()
        shelving.recheckPermission()
        sections.recheckPermission()
    }

    func onSleep(_ sleeping: Bool) {
        self.sleeping = sleeping
        updateInputAvailability()
    }

    func onSessionActive(_ active: Bool) {
        sessionActive = active
        updateInputAvailability()
    }

    private func updateInputAvailability() {
        let suspended = sleeping || !sessionActive
        remoteKeyboard.setSessionAvailable(!suspended)
        scroll.setSleeping(suspended)
        keyboard.setSleeping(suspended)
    }

    func restoreMenuBar() {
        shelving.restore()
        sections.restore()
    }

    func setStatusMenuOpen(_ open: Bool) { sections.setStatusMenuOpen(open) }

    func pauseInput() {
        _ = InputPauseSequence.run([
            InputPauseParticipant(bypass: { self.scroll.pause() }, recover: { self.keyboard.restore() }),
            InputPauseParticipant(
                bypass: { self.remoteKeyboard.bypass() },
                recover: { self.remoteKeyboard.finishStop() }
            ),
        ])
    }

    func prepareToQuit(_ reply: @escaping @MainActor (Bool) -> Void) -> Bool {
        remoteKeyboard.stop()
        guard keyboard.hasMappingWork else { return false }
        let recovery = keyboard.beginRecovery()
        Task { @MainActor [weak self] in
            if await recovery.value {
                reply(true)
                return
            }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "外接键盘恢复尚未确认"
            alert.informativeText = self?.keyboard.mappingMessage ?? "重新打开应用后可继续恢复。"
            alert.addButton(withTitle: "返回处理")
            alert.addButton(withTitle: "保留记录并退出")
            NSApp.activate()
            reply(alert.runModal() == .alertSecondButtonReturn)
        }
        return true
    }

    func toggleSection(alwaysHidden: Bool) {
        Task { [weak self] in
            guard let self else { return }
            let result = if alwaysHidden {
                await sections.toggleAlwaysHidden()
            } else {
                await sections.toggleHidden()
            }
            if !result.succeeded {
                openMenuBarInventory()
                (inventoryWindow?.window?.contentViewController as? MenuBarListController)?.showFeedback(result.text)
            }
        }
    }

    func openSettings() {
        if settings == nil {
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            let loginItem = LoginItemHandler()
            self.loginItem = loginItem
            let root = HostSettingsView(version: version, menuBar: menuBar,
                                        shortcut: shortcut, launcherShortcut: launcherShortcut,
                                        loginItem: loginItem, scroll: scroll, launcher: launcher,
                                        keyboard: keyboard, remoteKeyboard: remoteKeyboard)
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

    func openLauncher(toggle: Bool = false) {
        if toggle, let launcherPanel, launcherPanel.isKeyWindow && launcherPanel.isVisible {
            launcherPanel.orderOut(nil)
            return
        }
        if launcherPanel == nil {
            let controller = LauncherPanelController(handler: launcher)
            launcherPanel = controller.makePanel()
        }
        if let launcherPanel, let controller = launcherPanel.contentViewController as? LauncherPanelController {
            controller.focus(in: launcherPanel)
        }
    }

    func openMenuBarInventory() {
        if inventoryWindow == nil {
            let window = NSWindow(contentViewController: MenuBarListController(shelving: shelving, sections: sections))
            window.title = "菜单栏项目"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 460, height: 420)
            window.setContentSize(NSSize(width: 500, height: 470))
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
