public struct Shortcut: Codable, Equatable, Sendable {
    public struct Modifiers: OptionSet, Codable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }

        public static let control = Self(rawValue: 1 << 0)
        public static let option = Self(rawValue: 1 << 1)
        public static let shift = Self(rawValue: 1 << 2)
        public static let command = Self(rawValue: 1 << 3)
    }

    public let keyCode: UInt32
    public let keyLabel: String
    public let modifiers: Modifiers

    public init(keyCode: UInt32, keyLabel: String, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.keyLabel = keyLabel
        self.modifiers = modifiers
    }

    public var isValid: Bool {
        let supported: Modifiers = [.control, .option, .shift, .command]
        return keyCode <= 127 && !keyLabel.isEmpty && keyLabel.count <= 8
            && !modifiers.isEmpty && supported.isSuperset(of: modifiers)
    }

    public var description: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + keyLabel
    }

    public func usesSameKeys(as other: Self) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }
}

/// Independent actions registered with the application's global shortcut service.
public enum ShortcutAction: String, Hashable, Sendable {
    case settings
    case launcher
    case notes
    case menuBarHidden
    case menuBarAlwaysHidden
    case menuBarSearch
}

/// Distinguishes an explicit opt-out from an untouched default.
public enum ShortcutPreference: Codable, Equatable, Sendable {
    case assigned(Shortcut)
    case disabled
}

public struct ShortcutPreferences {
    public enum Failure: Error {
        case invalidShortcut
        case unavailable
    }

    private let repository: SettingsRepository?

    public init(repository: SettingsRepository?) { self.repository = repository }

    public func chosen(for action: ShortcutAction) throws -> Shortcut? {
        let settings = try repository?.read() ?? SavedSettings()
        switch action {
        case .settings:
            return settings.settingsShortcut
        case .launcher:
            return switch settings.launcherShortcut {
            case .assigned(let shortcut): shortcut
            case .disabled: nil
            case nil: Shortcut(keyCode: 49, keyLabel: "空格", modifiers: .option)
            }
        case .notes:
            return switch settings.notesShortcut {
            case .assigned(let shortcut): shortcut
            case .disabled: nil
            case nil: Shortcut(keyCode: 122, keyLabel: "F1", modifiers: .shift)
            }
        case .menuBarHidden, .menuBarAlwaysHidden, .menuBarSearch:
            return settings.menuBarShortcuts?[action.rawValue]
        }
    }

    public func set(_ shortcut: Shortcut?, for action: ShortcutAction) throws {
        guard shortcut?.isValid != false else { throw Failure.invalidShortcut }
        guard let repository else { throw Failure.unavailable }
        try repository.update { settings in
            switch action {
            case .settings: settings.settingsShortcut = shortcut
            case .launcher: settings.launcherShortcut = shortcut.map(ShortcutPreference.assigned) ?? .disabled
            case .notes: settings.notesShortcut = shortcut.map(ShortcutPreference.assigned) ?? .disabled
            case .menuBarHidden, .menuBarAlwaysHidden, .menuBarSearch:
                var bindings = settings.menuBarShortcuts ?? [:]
                bindings[action.rawValue] = shortcut
                settings.menuBarShortcuts = bindings.isEmpty ? nil : bindings
            }
        }
    }
}
