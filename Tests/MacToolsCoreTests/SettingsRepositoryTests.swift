import Foundation
import MacToolsCore
import Testing

struct SettingsRepositoryTests {
    @Test func notesAreOptInAndKeepAnExistingWorkspaceAvailableUntilExplicitlyDisabled() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = SettingsRepository(file: root.appendingPathComponent("settings.json"))
        let modules = ModulePreferences(repository: repository)
        let workspaces = NotesWorkspaces(base: root.appendingPathComponent("Notes"))
        #expect(try !modules.notesEnabled(previouslyUsed: workspaces.hasPreviousWorkspace))

        let opened = try await workspaces.choose(.builtIn)
        #expect(try modules.notesEnabled(previouslyUsed: workspaces.hasPreviousWorkspace))
        try modules.setNotesEnabled(false)
        #expect(try !modules.notesEnabled(previouslyUsed: workspaces.hasPreviousWorkspace))
        let reopened = try await workspaces.choose(.builtIn)
        #expect(reopened.workspace.id == opened.workspace.id)
        #expect(try modules.launcherEnabled())

        try modules.setNotesEnabled(true)
        #expect(try modules.notesEnabled(previouslyUsed: false))
    }

    @Test func launcherDefaultsToEnabledAndKeepsItsChosenShortcutWhileDisabled() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = SettingsRepository(file: root.appendingPathComponent("settings.json"))
        let modules = ModulePreferences(repository: repository)
        let key = Shortcut(keyCode: 44, keyLabel: "/", modifiers: [.control, .option])
        try repository.save(SavedSettings(menuBarEnabled: true, launcherShortcut: .assigned(key)))
        #expect(try modules.launcherEnabled())

        try modules.setLauncherEnabled(false)
        #expect(try !ModulePreferences(repository: repository).launcherEnabled())
        #expect(try ShortcutPreferences(repository: repository).chosen(for: .launcher) == key)
        #expect(try repository.read().menuBarEnabled)

        try modules.setLauncherEnabled(true)
        #expect(try modules.launcherEnabled())
        #expect(try ShortcutPreferences(repository: repository).chosen(for: .launcher) == key)
    }

    @Test func keyboardShortcutsHaveIndependentDefaultsAndRejectRemappedModifiers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = SettingsRepository(file: root.appendingPathComponent("settings.json"))
        let shortcuts = ShortcutPreferences(repository: repository)
        let restore = Shortcut(keyCode: 103, keyLabel: "F11", modifiers: .shift)
        let toggle = Shortcut(keyCode: 111, keyLabel: "F12", modifiers: .shift)
        #expect(try shortcuts.chosen(for: .keyboardRestore) == restore)
        #expect(try shortcuts.chosen(for: .keyboardToggle) == toggle)

        let remapped = Shortcut(keyCode: 111, keyLabel: "F12", modifiers: [.option, .shift])
        #expect(throws: ShortcutPreferences.Failure.invalidShortcut) { try shortcuts.set(remapped, for: .keyboardToggle) }
        let compatible = Shortcut(keyCode: 111, keyLabel: "F12", modifiers: [.control, .shift])
        try shortcuts.set(compatible, for: .keyboardToggle)
        try shortcuts.set(nil, for: .keyboardRestore)
        #expect(try shortcuts.chosen(for: .keyboardToggle) == compatible)
        #expect(try shortcuts.chosen(for: .keyboardRestore) == nil)
        #expect(try shortcuts.chosen(for: .notes)?.keyCode == 122)
    }

    @Test func savesKeyboardChoicesWithoutPersistingAnActiveModeOrSelectedDevice() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = SettingsRepository(file: root.appendingPathComponent("settings.json"))
        let preferred = KeyboardPreferences(shortcutTarget: .remote, swapLeft: false, swapRight: true)
        try repository.save(SavedSettings(menuBarEnabled: true, keyboard: preferred))

        let settings = try repository.read()
        #expect(settings.keyboard == preferred)
        #expect(settings.menuBarEnabled)
        #expect(settings.keyboardShortcuts == nil)
    }
    @Test func menuBarAutomaticCollapseCanBeDisabledAndKeepsItsSavedDelay() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = SettingsRepository(file: root.appendingPathComponent("settings.json"))
        let notes = Shortcut(keyCode: 122, keyLabel: "F1", modifiers: .shift)
        try repository.save(SavedSettings(menuBarEnabled: true, notesShortcut: .assigned(notes)))
        let menu = MenuBarPreferences(repository: repository)
        #expect(MenuBarPreferences.collapseDelay(for: try menu.load()) == 5)

        let lengthened = try menu.change(.collapseDelay(42))
        #expect(MenuBarPreferences.collapseDelay(for: lengthened) == 30)
        let stopped = try menu.change(.automaticCollapse(false))
        #expect(MenuBarPreferences.collapseDelay(for: stopped) == nil)
        #expect(stopped.menuBarCollapseDelay == 30)
        let restarted = try menu.change(.automaticCollapse(true))
        #expect(MenuBarPreferences.collapseDelay(for: restarted) == 30)
        #expect(restarted.menuBarEnabled)
        #expect(restarted.notesShortcut == .assigned(notes))
    }

    @Test func menuBarShortcutsUseIndependentActionsAndPreserveOtherBindings() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = SettingsRepository(file: root.appendingPathComponent("settings.json"))
        let shortcuts = ShortcutPreferences(repository: repository)
        let regular = Shortcut(keyCode: 103, keyLabel: "F11", modifiers: .control)
        let always = Shortcut(keyCode: 111, keyLabel: "F12", modifiers: .control)
        let search = Shortcut(keyCode: 49, keyLabel: "空格", modifiers: [.control, .shift])
        #expect(try shortcuts.chosen(for: .menuBarHidden) == nil)

        try shortcuts.set(regular, for: .menuBarHidden)
        try shortcuts.set(always, for: .menuBarAlwaysHidden)
        try shortcuts.set(search, for: .menuBarSearch)
        try shortcuts.set(nil, for: .menuBarAlwaysHidden)
        try MenuBarPreferences(repository: repository).change(.enabled(false))
        #expect(try ShortcutPreferences(repository: repository).chosen(for: .menuBarHidden) == regular)
        #expect(try shortcuts.chosen(for: .menuBarAlwaysHidden) == nil)
        #expect(try shortcuts.chosen(for: .menuBarSearch) == search)
        #expect(try shortcuts.chosen(for: .launcher) == Shortcut(keyCode: 49, keyLabel: "空格", modifiers: .option))
    }

    @Test func leftClickDefaultsToTheMainPanelAndKeepsItsConfiguredDestination() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("settings.json")
        let repository = SettingsRepository(file: file)
        let preferences = MenuBarPreferences(repository: repository)
        try repository.save(SavedSettings(menuBarEnabled: true, menuBarCollapseDelay: 7))

        #expect(MenuBarPreferences.statusItemClickAction(for: try repository.read()) == .mainPanel)
        try preferences.change(.statusItemClick(.launcher))
        let saved = try SettingsRepository(file: file).read()
        #expect(MenuBarPreferences.statusItemClickAction(for: saved) == .launcher)
        #expect(saved.menuBarEnabled && saved.menuBarCollapseDelay == 7)

        let future = Data(#"{"schemaVersion":1,"menuBarEnabled":true,"statusItemClickAction":"futureWindow"}"#.utf8)
        let decoded = try JSONDecoder().decode(SavedSettings.self, from: future)
        #expect(decoded.menuBarEnabled)
        #expect(MenuBarPreferences.statusItemClickAction(for: decoded) == .mainPanel)
    }

    @Test func persistsChosenIntentAcrossInstances() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("settings.json")
        #expect(try SettingsRepository(file: file).read() == SavedSettings())
        try SettingsRepository(file: file).save(SavedSettings(menuBarEnabled: true))
        #expect(try SettingsRepository(file: file).read().menuBarEnabled)
    }

    @Test func persistsNativeAssignmentsAlongsideTheExistingTrayAction() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("settings.json")
        let repository = SettingsRepository(file: file)
        try repository.save(SavedSettings(menuBarEnabled: true, statusItemClickAction: .launcher))
        #expect(try repository.read().nativeMenuBarSections == nil)

        let sections: [String: MenuBarSectionLayout.Section] = ["example.one": .hidden, "example.two": .alwaysHidden]
        try MenuBarPreferences(repository: repository).change(.nativeSections(sections))
        let reloaded = try SettingsRepository(file: file).read()
        #expect(reloaded.nativeMenuBarSections == sections)
        #expect(MenuBarPreferences.statusItemClickAction(for: reloaded) == .launcher)
    }

    @Test func preservesMalformedSettingsForRecovery() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let invalid = Data("{".utf8)
        try invalid.write(to: file)
        #expect(throws: DecodingError.self) { try SettingsRepository(file: file).read() }
        #expect(try Data(contentsOf: file) == invalid)
    }

    @Test func restoresTheLastVerifiedPreferencesAndArchivesTheUnreadableBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("settings.json")
        let repository = SettingsRepository(file: file)
        let recovery = SettingsRecovery(repository: repository)
        try repository.save(SavedSettings(menuBarEnabled: true, launcherEnabled: false))
        try repository.update { $0.menuBarEnabled = false }
        #expect(recovery.status() == .readable)

        let damaged = Data("{\"schemaVersion\":1,".utf8)
        try damaged.write(to: file)
        #expect(recovery.status() == .backupAvailable)
        try recovery.restore()
        #expect(try repository.read() == SavedSettings(menuBarEnabled: true, launcherEnabled: false))
        #expect(recovery.status() == .readable)
        let archived = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Recovery"), includingPropertiesForKeys: nil)
        #expect(archived.count == 1)
        #expect(try Data(contentsOf: #require(archived.first)) == damaged)
    }

    @Test func keepsSettingsFromANewerFormatAvailableForANewerBuild() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("settings.json")
        let repository = SettingsRepository(file: file)
        try repository.save(SavedSettings(menuBarEnabled: true))
        try repository.update { $0.menuBarEnabled = false }
        let future = Data("{\"schemaVersion\":2,\"menuBarEnabled\":\"a future representation\"}".utf8)
        try future.write(to: file)

        let recovery = SettingsRecovery(repository: repository)
        #expect(recovery.status() == .newerSchema)
        #expect(throws: SettingsRepository.Failure.unsupportedSchema(2)) { try recovery.restore() }
        #expect(throws: SettingsRepository.Failure.unsupportedSchema(2)) { try repository.save(SavedSettings()) }
        #expect(try Data(contentsOf: file) == future)
    }

    @Test func updatesShortcutWithoutChangingMenuBarIntent() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("settings.json")
        // A file stored by the host before shortcut support had no shortcut field.
        try Data("{\"menuBarEnabled\":true}".utf8).write(to: file)
        let repository = SettingsRepository(file: file)
        let shortcut = Shortcut(keyCode: 43, keyLabel: ",", modifiers: [.control, .option])
        #expect(try repository.read().settingsShortcut == nil)
        try repository.update { $0.settingsShortcut = shortcut }
        #expect(try repository.read() == SavedSettings(menuBarEnabled: true, settingsShortcut: shortcut))
        try repository.update { $0.menuBarEnabled = false }
        #expect(try repository.read().settingsShortcut == shortcut)
    }

    @Test func validatesShortcutAndComparesPhysicalKeys() {
        let shortcut = Shortcut(keyCode: 43, keyLabel: ",", modifiers: [.control, .option])
        #expect(shortcut.isValid)
        #expect(shortcut.description == "⌃⌥,")
        #expect(shortcut.usesSameKeys(as: Shortcut(keyCode: 43, keyLabel: ";", modifiers: [.control, .option])))
        #expect(!Shortcut(keyCode: 43, keyLabel: ",", modifiers: []).isValid)
    }
}
