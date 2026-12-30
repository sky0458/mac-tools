import Foundation

public struct SavedSettings: Codable, Equatable, Sendable {
    public var menuBarEnabled: Bool
    public var settingsShortcut: Shortcut?

    public init(menuBarEnabled: Bool = false, settingsShortcut: Shortcut? = nil) {
        self.menuBarEnabled = menuBarEnabled
        self.settingsShortcut = settingsShortcut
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
