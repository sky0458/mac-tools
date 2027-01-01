import Foundation

public struct SavedSettings: Codable, Equatable, Sendable {
    public var menuBarEnabled: Bool
    public var settingsShortcut: Shortcut?
    public var menuBarCollapseDelay: Int?
    public var verticalScroll: VerticalScrollSettings?
    public var launcherShortcut: ShortcutPreference?
    public var notesShortcut: ShortcutPreference?
    public var menuBarAutoCollapse: Bool?
    public var menuBarShortcuts: [String: Shortcut]?
    public var keyboard: KeyboardPreferences?
    public var keyboardShortcuts: [String: ShortcutPreference]?
    public var legacyKeyboardProfiles: [KeySwitchMigrationPreview.Profile]?
    public var launcherEnabled: Bool?
    public var notesEnabled: Bool?

    public init(
        menuBarEnabled: Bool = false, settingsShortcut: Shortcut? = nil,
        menuBarCollapseDelay: Int? = nil, verticalScroll: VerticalScrollSettings? = nil,
        launcherShortcut: ShortcutPreference? = nil, notesShortcut: ShortcutPreference? = nil,
        menuBarAutoCollapse: Bool? = nil, menuBarShortcuts: [String: Shortcut]? = nil,
        keyboard: KeyboardPreferences? = nil, keyboardShortcuts: [String: ShortcutPreference]? = nil,
        legacyKeyboardProfiles: [KeySwitchMigrationPreview.Profile]? = nil,
        launcherEnabled: Bool? = nil, notesEnabled: Bool? = nil
    ) {
        self.menuBarEnabled = menuBarEnabled
        self.settingsShortcut = settingsShortcut
        self.menuBarCollapseDelay = menuBarCollapseDelay
        self.verticalScroll = verticalScroll
        self.launcherShortcut = launcherShortcut
        self.notesShortcut = notesShortcut
        self.menuBarAutoCollapse = menuBarAutoCollapse
        self.menuBarShortcuts = menuBarShortcuts
        self.keyboard = keyboard
        self.keyboardShortcuts = keyboardShortcuts
        self.legacyKeyboardProfiles = legacyKeyboardProfiles
        self.launcherEnabled = launcherEnabled
        self.notesEnabled = notesEnabled
    }
}

public struct SettingsRepository: Sendable {
    private let file: URL

    public init(file: URL) {
        self.file = file
    }

    public func read() throws -> SavedSettings {
        do {
            return try JSONDecoder().decode(SavedSettings.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return SavedSettings()
        }
    }

    public func save(_ settings: SavedSettings) throws {
        let lease = try lease()
        defer { withExtendedLifetime(lease) {} }
        try writeWhileLeased(settings)
    }

    @discardableResult
    public func update(_ change: (inout SavedSettings) -> Void) throws -> SavedSettings {
        let lease = try lease()
        defer { withExtendedLifetime(lease) {} }
        var settings = try read()
        change(&settings)
        try writeWhileLeased(settings)
        return settings
    }

    func lease() throws -> ExclusiveFileLease {
        try ExclusiveFileLease(directory: file.deletingLastPathComponent(), scope: .settings)
    }

    func writeWhileLeased(_ settings: SavedSettings) throws {
        try JSONEncoder().encode(settings).write(to: file, options: .atomic)
    }
}
