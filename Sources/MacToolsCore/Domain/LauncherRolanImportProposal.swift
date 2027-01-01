/// The result of matching a selected import to the current project library.
public struct LauncherRolanImportProposal: Sendable {
    let batchID: String
    let before: LauncherLibrary
    let after: LauncherLibrary
    let icons: [LauncherCustomIcon]
    public let addedGroups: Int
    public let addedItems: Int
    public let needsLocation: Int
    public let addedIcons: Int

    public var hasChanges: Bool { before != after }
}
