import Foundation

public struct MenuBarPreferences {
    public enum Edit {
        case enabled(Bool), automaticCollapse(Bool), collapseDelay(Int)
    }

    private let repository: SettingsRepository?

    public init(repository: SettingsRepository?) { self.repository = repository }

    public func load() throws -> SavedSettings {
        guard let repository else { throw CocoaError(.fileReadNoSuchFile) }
        return try repository.read()
    }

    public func change(_ edit: Edit) throws -> SavedSettings {
        guard let repository else { throw CocoaError(.fileNoSuchFile) }
        return try repository.update { preferences in
            switch edit {
            case .enabled(let enabled): preferences.menuBarEnabled = enabled
            case .automaticCollapse(let enabled): preferences.menuBarAutoCollapse = enabled
            case .collapseDelay(let delay): preferences.menuBarCollapseDelay = min(max(delay, 2), 30)
            }
        }
    }

    public static func collapseDelay(for settings: SavedSettings) -> Int? {
        guard settings.menuBarAutoCollapse != false else { return nil }
        return min(max(settings.menuBarCollapseDelay ?? 5, 2), 30)
    }
}
