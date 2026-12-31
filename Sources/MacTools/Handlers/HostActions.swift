#if os(macOS)
import AppKit
import MacToolsCore
import SwiftUI

/// Handles application commands. The settings window is only created when requested.
@MainActor
final class HostActions {
    private var settings: NSWindowController?
    private let shortcut = SettingsShortcutHandler()
    private var loginItem: LoginItemHandler?
    private var inventoryWindow: NSWindowController?
    private let shelving = MenuBarShelvingHandler()
    private let sections = MenuBarSectionsHandler()
    private let scroll = VerticalScrollHandler()
    private let keyboard = LocalKeyboardHandler()
    private lazy var menuBar = MenuBarAccessHandler(onDisabled: { [weak self] in self?.restoreMenuBar() })

    func start() {
        shelving.onShelvingChanged = { [weak self] running in self?.menuBar.showShelvingState(running) }
        sections.onStateChanged = { [weak self] running in self?.menuBar.showShelvingState(running) }
        shortcut.start { [weak self] in self?.openSettings() }
        Task { @MainActor [weak self] in self?.scroll.refresh() }
    }

    func stop() {
        pauseInput()
        shortcut.stop()
        restoreMenuBar()
    }

    func setEntrance(_ item: NSStatusItem) {
        shelving.entrance = item
        sections.entrance = item
    }

    func onActivate() {
        scroll.refresh()
        keyboard.refresh()
        shelving.recheckPermission()
        sections.recheckPermission()
    }

    func onSleep(_ sleeping: Bool) {
        scroll.setSleeping(sleeping)
        keyboard.setSleeping(sleeping)
    }

    func restoreMenuBar() {
        shelving.restore()
        sections.restore()
    }

    func setStatusMenuOpen(_ open: Bool) { sections.setStatusMenuOpen(open) }

    func pauseInput() {
        _ = InputPauseSequence.run([InputPauseParticipant(bypass: { self.scroll.pause() }, recover: {})])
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
                                        shortcut: shortcut, loginItem: loginItem, scroll: scroll, keyboard: keyboard)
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
