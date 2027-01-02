import Foundation

public struct SavedSettings: Codable, Equatable, Sendable {
    public let schemaVersion: Int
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
    public var statusItemClickAction: StatusItemClickAction?
    public var nativeMenuBarSections: [String: MenuBarSectionLayout.Section]?

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, menuBarEnabled, settingsShortcut, menuBarCollapseDelay, verticalScroll
        case launcherShortcut, notesShortcut, menuBarAutoCollapse, menuBarShortcuts, keyboard, keyboardShortcuts
        case legacyKeyboardProfiles, launcherEnabled, notesEnabled, statusItemClickAction, nativeMenuBarSections
    }

    public init(
        menuBarEnabled: Bool = false, settingsShortcut: Shortcut? = nil,
        menuBarCollapseDelay: Int? = nil, verticalScroll: VerticalScrollSettings? = nil,
        launcherShortcut: ShortcutPreference? = nil, notesShortcut: ShortcutPreference? = nil,
        menuBarAutoCollapse: Bool? = nil, menuBarShortcuts: [String: Shortcut]? = nil,
        keyboard: KeyboardPreferences? = nil, keyboardShortcuts: [String: ShortcutPreference]? = nil,
        legacyKeyboardProfiles: [KeySwitchMigrationPreview.Profile]? = nil,
        launcherEnabled: Bool? = nil, notesEnabled: Bool? = nil,
        statusItemClickAction: StatusItemClickAction? = nil,
        nativeMenuBarSections: [String: MenuBarSectionLayout.Section]? = nil
    ) {
        schemaVersion = 1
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
        self.statusItemClickAction = statusItemClickAction
        self.nativeMenuBarSections = nativeMenuBarSections
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        guard version == 1 else { throw SettingsRepository.Failure.unsupportedSchema(version) }
        schemaVersion = version
        menuBarEnabled = try container.decode(Bool.self, forKey: .menuBarEnabled)
        settingsShortcut = try container.decodeIfPresent(Shortcut.self, forKey: .settingsShortcut)
        menuBarCollapseDelay = try container.decodeIfPresent(Int.self, forKey: .menuBarCollapseDelay)
        verticalScroll = try container.decodeIfPresent(VerticalScrollSettings.self, forKey: .verticalScroll)
        launcherShortcut = try container.decodeIfPresent(ShortcutPreference.self, forKey: .launcherShortcut)
        notesShortcut = try container.decodeIfPresent(ShortcutPreference.self, forKey: .notesShortcut)
        menuBarAutoCollapse = try container.decodeIfPresent(Bool.self, forKey: .menuBarAutoCollapse)
        menuBarShortcuts = try container.decodeIfPresent([String: Shortcut].self, forKey: .menuBarShortcuts)
        keyboard = try container.decodeIfPresent(KeyboardPreferences.self, forKey: .keyboard)
        keyboardShortcuts = try container.decodeIfPresent([String: ShortcutPreference].self, forKey: .keyboardShortcuts)
        legacyKeyboardProfiles = try container.decodeIfPresent([KeySwitchMigrationPreview.Profile].self, forKey: .legacyKeyboardProfiles)
        launcherEnabled = try container.decodeIfPresent(Bool.self, forKey: .launcherEnabled)
        notesEnabled = try container.decodeIfPresent(Bool.self, forKey: .notesEnabled)
        let clickAction = try container.decodeIfPresent(String.self, forKey: .statusItemClickAction)
        statusItemClickAction = clickAction.flatMap(StatusItemClickAction.init(rawValue:))
        let sections = try container.decodeIfPresent([String: Int].self, forKey: .nativeMenuBarSections)
        nativeMenuBarSections = sections?.compactMapValues(MenuBarSectionLayout.Section.init(rawValue:))
    }
}

public struct SettingsRepository: Sendable {
    public enum Failure: Error, Equatable { case unsupportedSchema(Int), previousVersionMissing }

    private let file: URL

    public init(file: URL) {
        self.file = file
    }

    public func read() throws -> SavedSettings {
        try originalBytes().map(decode) ?? SavedSettings()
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
        let data = try JSONEncoder().encode(settings)
        let verified = try decode(data)
        if let previous = try originalBytes(), try decode(previous) != verified {
            try previous.write(to: previousFile, options: .atomic)
        }
        try data.write(to: file, options: .atomic)
    }

    func originalBytes() throws -> Data? { try readFile(file) }

    func decode(_ bytes: Data) throws -> SavedSettings {
        try JSONDecoder().decode(SavedSettings.self, from: bytes)
    }

    func verifiedPreviousBytes() throws -> Data {
        guard let previous = try readFile(previousFile) else { throw Failure.previousVersionMissing }
        _ = try decode(previous)
        return previous
    }

    func archiveAndRestore(_ original: Data, using previous: Data) throws {
        let recovery = file.deletingLastPathComponent().appendingPathComponent("Recovery", isDirectory: true)
        try FileManager.default.createDirectory(at: recovery, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let archive = recovery.appendingPathComponent("settings-\(UUID().uuidString).json")
        try original.write(to: archive, options: .atomic)
        try previous.write(to: file, options: .atomic)
    }

    private var previousFile: URL { file.deletingPathExtension().appendingPathExtension("previous.json") }

    private func readFile(_ url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }
}
