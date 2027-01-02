#if os(macOS)
import AppKit
import MacToolsCore
import SwiftUI

/// Handles application commands. The settings window is only created when requested.
@MainActor
final class HostActions: NSObject, NSWindowDelegate {
    private var settings: NSWindowController?
    private var settingsNavigation: SettingsNavigation?
    private var lastSettingsPage: SettingsPage = .general
    private lazy var settingsRecovery = SettingsRecoveryHandler(recovery: SettingsRecovery(repository: SettingsFile.repository()))
    private lazy var migration = MigrationHandler(
        store: IceMigrationStore(settings: SettingsFile.repository(), journalDirectory: SettingsFile.migrationDirectory()),
        shortcuts: menuBarShortcuts,
        didCommit: { [weak self] in self?.menuBar.reloadAfterMigration() }
    )
    private lazy var scrollMigration = ScrollMigrationHandler(
        store: ScrollMigrationStore(settings: SettingsFile.repository(), journalDirectory: SettingsFile.migrationDirectory()),
        didCommit: { [weak self] in self?.scroll.reloadAfterMigration() }
    )
    private lazy var keySwitchMigration = KeySwitchMigrationHandler(
        store: KeySwitchMigrationStore(settings: SettingsFile.repository(), journalDirectory: SettingsFile.migrationDirectory()),
        shortcuts: [keyboardToggleShortcut, keyboardRestoreShortcut], commands: keyboardCommands
    )
    private lazy var rolanMigration = RolanMigrationHandler(launcher: launcher, preferences: rolanPreferencesMigration)
    private lazy var rolanPreferencesMigration = RolanPreferencesMigrationHandler(
        launcher: launcher, shortcut: launcherShortcut,
        shortcutStore: RolanShortcutMigrationStore(settings: SettingsFile.repository(), journalDirectory: SettingsFile.migrationDirectory())
    )
    private lazy var notesMigration = NotesWorkspaceImportHandler(
        store: NotesWorkspaceImportStore(base: SettingsFile.notesDirectory(), validateImage: { NoteImageAdapter.validatesWorkspaceImage($0) }),
        open: { [weak self] directory in self?.openImportedNotes(directory) }
    )
    private let globalShortcuts = GlobalShortcutAdapter()
    private lazy var shortcutPreferences = ShortcutPreferences(repository: SettingsFile.repository())
    private lazy var shortcut = SettingsShortcutHandler(
        action: .settings, preferences: shortcutPreferences, adapter: globalShortcuts
    )
    private lazy var launcherShortcut = SettingsShortcutHandler(
        action: .launcher, preferences: shortcutPreferences, adapter: globalShortcuts
    )
    private lazy var notesShortcut = SettingsShortcutHandler(
        action: .notes, preferences: shortcutPreferences, adapter: globalShortcuts
    )
    private lazy var menuBarShortcuts: [SettingsShortcutHandler] = [
        ShortcutAction.menuBarHidden, .menuBarAlwaysHidden, .menuBarSearch,
    ].map { SettingsShortcutHandler(action: $0, preferences: shortcutPreferences, adapter: globalShortcuts) }
    private lazy var keyboardToggleShortcut = SettingsShortcutHandler(
        action: .keyboardToggle, preferences: shortcutPreferences, adapter: globalShortcuts
    )
    private lazy var keyboardRestoreShortcut = SettingsShortcutHandler(
        action: .keyboardRestore, preferences: shortcutPreferences, adapter: globalShortcuts
    )
    private var loginItem: LoginItemHandler?
    private var inventoryWindow: NSWindowController?
    private var launcherPanel: NSPanel?
    private var launcherShortcutWork: Task<Void, Never>?
    private var notesPanel: NSPanel?
    private lazy var modulePreferences = ModulePreferences(repository: SettingsFile.repository())
    private lazy var notes = NotesHandler(
        workspaces: NotesWorkspaces(base: SettingsFile.notesDirectory()), preferences: modulePreferences
    )
    private lazy var launcher = LauncherHandler(
        store: LauncherLibraryStore(repository: SettingsFile.launcherRepository()),
        preferences: modulePreferences, shortcuts: globalShortcuts
    )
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
    private lazy var keyboardCommands = KeyboardCommandHandler(
        repository: SettingsFile.repository(), local: keyboard, remote: remoteKeyboard
    )
    private var sleeping = false
    private var sessionActive = true
    private lazy var menuBar = MenuBarAccessHandler(
        onEnablementChanged: { [weak self] enabled in self?.changeMenuBarAvailability(enabled) },
        onCollapseChanged: { [weak self] in self?.sections.refreshCollapsePreference() }
    )

    private var menuBarInventoryController: MenuBarListController? {
        inventoryWindow?.window?.contentViewController as? MenuBarListController
    }

    func start() {
        shelving.onShelvingChanged = { [weak self] running in self?.menuBar.showShelvingState(running) }
        sections.onStateChanged = { [weak self] running in self?.menuBar.showShelvingState(running) }
        sections.onLayoutChanged = { [weak self] in self?.menuBarInventoryController?.menuBarLayoutDidChange() }
        sections.setVisibilityAction { [weak self] alwaysHidden in
            self?.toggleSection(alwaysHidden: alwaysHidden)
        }
        shortcut.start { [weak self] in self?.openSettings() }
        launcher.loadAvailability()
        if launcher.enabled { startLauncher() }
        notes.loadAvailability()
        if notes.enabled { startNotesShortcut() }
        menuBar.refresh()
        keyboardCommands.reload()
        keyboardToggleShortcut.start { [weak self] in self?.keyboardCommands.toggle() }
        keyboardRestoreShortcut.start { [weak self] in self?.restoreKeyboard() }
        Task { @MainActor [weak self] in self?.scroll.refresh() }
        keyboard.restore()
    }

    func stop() {
        keyboardCommands.cancelTransition()
        remoteKeyboard.stop()
        scroll.pause()
        shortcut.stop()
        stopLauncher()
        notesShortcut.stop()
        for binding in menuBarShortcuts { binding.stop() }
        keyboardToggleShortcut.stop()
        keyboardRestoreShortcut.stop()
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
        if suspended {
            keyboardCommands.cancelTransition()
            restoreMenuBar()
        }
        remoteKeyboard.setSessionAvailable(!suspended)
        scroll.setSleeping(suspended)
        keyboard.setSleeping(suspended)
    }

    func restoreMenuBar() {
        shelving.restore()
        sections.restore()
    }

    private func changeMenuBarAvailability(_ enabled: Bool) {
        if enabled {
            for binding in menuBarShortcuts {
                let action = binding.action
                binding.start { [weak self] in self?.performMenuBarShortcut(action) }
            }
            sections.resumeSavedLayout()
        } else {
            for binding in menuBarShortcuts { binding.stop() }
            restoreMenuBar()
        }
    }

    func setStatusMenuOpen(_ open: Bool) { sections.setStatusMenuOpen(open) }

    /// Opens the configured destination. The entry presents the AppKit menu when the action requests it.
    func openStatusItemDestination() -> Bool {
        switch menuBar.statusItemClickAction {
        case .mainPanel: openSettings(selecting: .general)
        case .launcher: showLauncher()
        case .notes: showNotes()
        case .menuBarItems: openMenuBarInventory()
        case .toolboxMenu: return false
        }
        return true
    }

    func restoreKeyboard() { keyboardCommands.restoreDefault() }

    func pauseInput() {
        keyboardCommands.cancelTransition()
        _ = InputPauseSequence.run([
            InputPauseParticipant(bypass: { self.scroll.pause() }, recover: { self.keyboard.restore() }),
            InputPauseParticipant(
                bypass: { self.remoteKeyboard.bypass() },
                recover: { self.remoteKeyboard.finishStop() }
            ),
        ])
    }

    func prepareToQuit(_ reply: @escaping @MainActor (Bool) -> Void) -> Bool {
        keyboardCommands.cancelTransition()
        remoteKeyboard.stop()
        let usage = launcher.finishWrites()
        let noteSaves = (notesPanel?.contentViewController as? NotesWorkspaceController)?.finishEditorsForQuit()
        let recovery = keyboard.hasMappingWork ? keyboard.beginRecovery() : nil
        guard usage != nil || noteSaves != nil || recovery != nil else { return false }
        Task { @MainActor [weak self] in
            await usage?.value
            guard await noteSaves?.value ?? true else {
                reply(false)
                return
            }
            if await recovery?.value ?? true {
                reply(true)
                return
            }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = localized("外接键盘恢复尚未确认")
            alert.informativeText = self?.keyboard.mappingMessage ?? localized("重新打开应用后可继续恢复。")
            alert.addButton(withTitle: localized("返回处理"))
            alert.addButton(withTitle: localized("保留记录并退出"))
            NSApp.activate()
            reply(alert.runModal() == .alertSecondButtonReturn)
        }
        return true
    }

    func toggleSection(alwaysHidden: Bool) {
        guard sections.hasDividers else {
            arrangeMenuBar()
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let result = if alwaysHidden {
                await sections.toggleAlwaysHidden()
            } else {
                await sections.toggleHidden()
            }
            if !result.succeeded {
                openMenuBarInventory()
                menuBarInventoryController?.showFeedback(result.text)
            }
        }
    }

    func arrangeMenuBar() {
        guard menuBar.settings.menuBarEnabled else { return openSettings(selecting: .menuBar) }
        shelving.restore()
        openMenuBarInventory()
        Task { [weak self] in
            guard let self else { return }
            let result = await sections.showForDragging()
            menuBarInventoryController?.showFeedback(result.text)
        }
    }

    private func performMenuBarShortcut(_ action: ShortcutAction) {
        switch action {
        case .menuBarHidden: toggleSection(alwaysHidden: false)
        case .menuBarAlwaysHidden: toggleSection(alwaysHidden: true)
        case .menuBarSearch: openMenuBarInventory()
        case .settings, .launcher, .notes, .keyboardToggle, .keyboardRestore: break
        }
    }

    func openSettings(selecting page: SettingsPage? = nil) {
        if settings == nil {
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            let loginItem = LoginItemHandler()
            self.loginItem = loginItem
            let navigation = SettingsNavigation(page ?? lastSettingsPage)
            settingsNavigation = navigation
            let root = HostSettingsView(version: version, build: build, navigation: navigation, menuBar: menuBar,
                                        showMenuBarInventory: { [weak self] in self?.openMenuBarInventory() },
                                        shortcut: shortcut, launcherShortcut: launcherShortcut, notesShortcut: notesShortcut,
                                        menuBarShortcuts: menuBarShortcuts,
                                        keyboardShortcuts: [keyboardToggleShortcut, keyboardRestoreShortcut],
                                        loginItem: loginItem, scroll: scroll, launcher: launcher,
                                        changeLauncherAvailability: { [weak self] in self?.changeLauncherAvailability($0) },
                                        itemShortcutRecorder: ShortcutRecorder(shortcuts: globalShortcuts),
                                        notes: notes, changeNotesAvailability: { [weak self] in self?.changeNotesAvailability($0) },
                                        showNotes: { [weak self] in self?.showNotes() },
                                        keyboard: keyboard, remoteKeyboard: remoteKeyboard, keyboardCommands: keyboardCommands,
                                        migration: migration, scrollMigration: scrollMigration,
                                        keySwitchMigration: keySwitchMigration, rolanMigration: rolanMigration,
                                        rolanPreferencesMigration: rolanPreferencesMigration, notesMigration: notesMigration,
                                        settingsRecovery: settingsRecovery)
            let window = NSWindow(contentViewController: NSHostingController(rootView: root))
            window.title = localized("桌面工具箱设置")
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.level = .floating
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentMinSize = NSSize(width: 548, height: 380)
            window.setContentSize(NSSize(width: 760, height: 515))
            window.center()
            window.setFrameAutosaveName("MacTools Settings")
            settings = NSWindowController(window: window)
        } else if let page {
            settingsNavigation?.selection = page
        }
        loginItem?.refresh()
        settings?.showWindow(nil)
        NSApp.activate()
        settings?.window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === settings?.window {
            lastSettingsPage = settingsNavigation?.selection ?? .general
            settings = nil
            settingsNavigation = nil
            loginItem = nil
        } else if window === inventoryWindow?.window {
            inventoryWindow = nil
        }
    }

    func quit() {
        NSApp.terminate(nil)
    }

    var notesEnabled: Bool { notes.enabled }

    func showNotes() {
        if notes.enabled { openNotes() }
        else { changeNotesAvailability(true) { [weak self] in self?.openNotes() } }
    }

    func toggleNotes() { openNotes(toggle: true) }

    private func startNotesShortcut() {
        notesShortcut.start { [weak self] in self?.toggleNotes() }
    }

    private func changeNotesAvailability(_ enabled: Bool, showAfterEnabling: (() -> Void)? = nil) {
        Task { [weak self] in
            guard let self, !notes.changingAvailability else { return }
            let controller = notesPanel?.contentViewController as? NotesWorkspaceController
            let changed = await notes.changeAvailability(to: enabled) {
                await controller?.prepareToDisable() ?? true
            }
            guard changed else {
                controller?.finishDisabling(close: false)
                if showAfterEnabling != nil { openSettings(selecting: .notes) }
                return
            }
            if enabled {
                startNotesShortcut()
                showAfterEnabling?()
            } else {
                notesShortcut.stop()
                controller?.finishDisabling(close: true)
                notesPanel?.close()
                notesPanel = nil
                notes.releaseWorkspace()
            }
        }
    }

    private func openNotes(toggle: Bool = false) {
        guard notes.enabled, !notes.changingAvailability else { return }
        if notesPanel == nil { notesPanel = NotesWorkspaceController(notes: notes).makePanel() }
        if let notesPanel, let controller = notesPanel.contentViewController as? NotesWorkspaceController {
            if toggle {
                controller.toggle(in: notesPanel)
            } else {
                controller.show(in: notesPanel)
            }
        }
    }

    private func openImportedNotes(_ directory: URL) {
        guard !notes.changingAvailability else { return }
        guard notes.enabled else {
            changeNotesAvailability(true) { [weak self] in self?.openImportedNotes(directory) }
            return
        }
        if notesPanel == nil { notesPanel = NotesWorkspaceController(notes: notes).makePanel() }
        if let notesPanel, let controller = notesPanel.contentViewController as? NotesWorkspaceController {
            controller.showImported(directory, in: notesPanel)
        }
    }

    var launcherEnabled: Bool { launcher.enabled }

    func showLauncher() {
        if launcher.enabled { openLauncher() }
        else { changeLauncherAvailability(true, openPanel: true) }
    }

    private func changeLauncherAvailability(_ enabled: Bool, openPanel: Bool = false) {
        Task { [weak self] in
            guard let self else { return }
            guard await launcher.changeAvailability(to: enabled) else {
                if openPanel { openSettings(selecting: .launcher) }
                return
            }
            if enabled {
                startLauncher()
                if openPanel { openLauncher() }
            } else {
                stopLauncher()
            }
        }
    }

    private func startLauncher() {
        launcherShortcut.start { [weak self] in self?.openLauncher(toggle: true) }
        launcher.startShortcuts { [weak self] item in self?.openLauncherShortcut(item) }
    }

    private func stopLauncher() {
        launcherShortcut.stop()
        launcherShortcutWork?.cancel()
        launcherShortcutWork = nil
        launcherPanel?.orderOut(nil)
        launcherPanel?.close()
        launcherPanel = nil
        launcher.stopShortcuts()
        launcher.releasePresentation()
    }

    private func openLauncher(toggle: Bool = false) {
        guard launcher.enabled, !launcher.changingAvailability else { return }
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

    private func openLauncherShortcut(_ item: LauncherItem) {
        guard launcher.enabled, !launcher.changingAvailability, launcherShortcutWork == nil else { return }
        if let launcherPanel, launcherPanel.isVisible,
           let controller = launcherPanel.contentViewController as? LauncherPanelController {
            controller.open(item)
            return
        }
        if case .system(let action, let reviewed) = item.target, reviewed && action.requiresConfirmation {
            openLauncher()
            (launcherPanel?.contentViewController as? LauncherPanelController)?.open(item)
            return
        }
        launcherShortcutWork = Task { [weak self, launcher] in
            let result = await launcher.open(item)
            guard let self, !Task.isCancelled else { return }
            self.launcherShortcutWork = nil
            if case .opened = result { return }
            self.openLauncher()
            (self.launcherPanel?.contentViewController as? LauncherPanelController)?.show(result, for: item)
        }
    }

    func openMenuBarInventory() {
        if inventoryWindow == nil {
            let window = NSWindow(contentViewController: MenuBarListController(shelving: shelving, sections: sections))
            window.title = localized("菜单栏项目")
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.level = .floating
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.delegate = self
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
