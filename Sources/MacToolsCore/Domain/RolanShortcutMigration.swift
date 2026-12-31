/// The launcher activation binding can be migrated independently from the project library.
public struct RolanShortcutSettings: MigratableSettings {
    public static let migrationName = "rolan-launcher-shortcut"
    public fileprivate(set) var binding: ShortcutPreference?

    public init(_ settings: SavedSettings) { binding = settings.launcherShortcut }

    public var effectiveShortcut: Shortcut? { ShortcutPreferences.launcherShortcut(from: binding) }

    public func installing(in settings: inout SavedSettings) { settings.launcherShortcut = binding }
}

public typealias RolanShortcutMigrationStore = SettingsMigrationStore<RolanShortcutSettings>

extension SettingsMigrationStore where Scope == RolanShortcutSettings {
    public func propose(_ binding: ShortcutPreference, id: String) throws -> Proposal {
        try propose(id: id) { scope in scope.binding = binding }
    }
}
