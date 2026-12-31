import Foundation

/// The menu-bar fields owned by an Ice preferences import.
public struct IceMigrationSettings: MigratableSettings {
    public fileprivate(set) var autoCollapse: Bool?
    public fileprivate(set) var delay: Int?
    public fileprivate(set) var shortcutBindings: [String: Shortcut]?

    public static let migrationName = "ice"

    public init(_ settings: SavedSettings) {
        autoCollapse = settings.menuBarAutoCollapse
        delay = settings.menuBarCollapseDelay
        shortcutBindings = settings.menuBarShortcuts
    }

    public func shortcut(for action: IceMigrationPreview.Action) -> Shortcut? {
        shortcutBindings?[action.destination.rawValue]
    }

    public func installing(in settings: inout SavedSettings) {
        settings.menuBarAutoCollapse = autoCollapse
        settings.menuBarCollapseDelay = delay
        settings.menuBarShortcuts = shortcutBindings
    }
}

public typealias IceMigrationStore = SettingsMigrationStore<IceMigrationSettings>

extension SettingsMigrationStore where Scope == IceMigrationSettings {
    public func propose(_ preview: IceMigrationPreview, id: String) throws -> Proposal {
        try propose(id: id) { candidate in
            if let enabled = preview.autoCollapse { candidate.autoCollapse = enabled }
            if let delay = preview.delay { candidate.delay = delay }
            var shortcuts = candidate.shortcutBindings ?? [:]
            for (action, preference) in preview.shortcuts {
                let key = action.destination.rawValue
                switch preference {
                case .assigned(let shortcut): shortcuts[key] = shortcut
                case .disabled: shortcuts[key] = nil
                }
            }
            candidate.shortcutBindings = shortcuts.isEmpty ? nil : shortcuts
        }
    }
}
