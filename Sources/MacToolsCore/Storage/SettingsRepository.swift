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

    public init(
        menuBarEnabled: Bool = false, settingsShortcut: Shortcut? = nil,
        menuBarCollapseDelay: Int? = nil, verticalScroll: VerticalScrollSettings? = nil,
        launcherShortcut: ShortcutPreference? = nil, notesShortcut: ShortcutPreference? = nil,
        menuBarAutoCollapse: Bool? = nil, menuBarShortcuts: [String: Shortcut]? = nil
    ) {
        self.menuBarEnabled = menuBarEnabled
        self.settingsShortcut = settingsShortcut
        self.menuBarCollapseDelay = menuBarCollapseDelay
        self.verticalScroll = verticalScroll
        self.launcherShortcut = launcherShortcut
        self.notesShortcut = notesShortcut
        self.menuBarAutoCollapse = menuBarAutoCollapse
        self.menuBarShortcuts = menuBarShortcuts
    }
}

public struct SettingsRepository {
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
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(settings).write(to: file, options: .atomic)
    }

    @discardableResult
    public func update(_ change: (inout SavedSettings) -> Void) throws -> SavedSettings {
        var settings = try read()
        change(&settings)
        try save(settings)
        return settings
    }
}
