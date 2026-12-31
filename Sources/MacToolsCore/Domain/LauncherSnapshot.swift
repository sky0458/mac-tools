import Foundation

/// The information shown for a verified launcher snapshot.
public struct LauncherSnapshot: Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case daily, manual, beforeRestore, beforeImport
    }

    public let id: String
    public let date: Date
    public let kind: Kind
    public let groupCount: Int
    public let itemCount: Int
}

public struct LauncherSnapshotListing: Sendable {
    public let snapshots: [LauncherSnapshot]
    public let unreadableCount: Int
}

/// A restore confirmation tied to both the snapshot and the current file contents.
public struct LauncherRestorePreview: Sendable {
    public let snapshot: LauncherSnapshot
    public let currentGroupCount: Int?
    public let addedItems: Int
    public let removedItems: Int
    public let changedItems: Int
    public let changesGroupLayout: Bool
    public var currentFileIsDamaged: Bool { currentLibrary == nil }
    public var hasChanges: Bool { currentLibrary != restoredLibrary }
    public var changesPanelLayout: Bool { currentLibrary?.layout != restoredLibrary.layout }
    public var restoredLayout: LauncherLibrary.Layout { restoredLibrary.layout }
    public var changesSort: Bool { currentLibrary?.sort != restoredLibrary.sort }
    public var restoredSort: LauncherLibrary.Sort { restoredLibrary.sort }
    public var changesPanelOptions: Bool { currentLibrary?.panelOptions != restoredLibrary.panelOptions }
    public var changesApplicationDirectory: Bool {
        currentLibrary?.includesInstalledApplications != restoredLibrary.includesInstalledApplications
    }

    let expectedFile: Data?
    let currentLibrary: LauncherLibrary?
    let restoredLibrary: LauncherLibrary

    init(snapshot: LauncherSnapshot, expectedFile: Data?, current: LauncherLibrary?, restored: LauncherLibrary) {
        self.snapshot = snapshot
        self.expectedFile = expectedFile
        currentLibrary = current
        restoredLibrary = restored
        currentGroupCount = current?.groups.count
        let existing = Self.items(in: current)
        let incoming = Self.items(in: restored)
        addedItems = incoming.keys.filter { existing[$0] == nil }.count
        removedItems = existing.keys.filter { incoming[$0] == nil }.count
        changedItems = incoming.filter { id, item in existing[id].map { $0 != item } ?? false }.count
        changesGroupLayout = Self.layout(of: current) != Self.layout(of: restored)
    }

    private struct Placement: Equatable {
        let group: String
        let item: LauncherItem
    }

    private struct GroupLayout: Equatable {
        let id: String
        let name: String
        let items: [String]
    }

    private static func items(in library: LauncherLibrary?) -> [String: Placement] {
        let items = (library?.groups ?? []).flatMap { group in
            group.items.map { ($0.id, Placement(group: group.id, item: $0)) }
        }
        return Dictionary(uniqueKeysWithValues: items)
    }

    private static func layout(of library: LauncherLibrary?) -> [GroupLayout] {
        (library?.groups ?? []).map { GroupLayout(id: $0.id, name: $0.name, items: $0.items.map(\.id)) }
    }
}

struct LauncherSnapshotDocument: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let date: Date
    let kind: LauncherSnapshot.Kind
    let library: LauncherLibrary

    init(date: Date, kind: LauncherSnapshot.Kind, library: LauncherLibrary) {
        schemaVersion = 1
        self.date = date
        self.kind = kind
        self.library = library
    }

    func summary(id: String) throws -> LauncherSnapshot {
        guard schemaVersion == 1 else { throw LauncherLibrary.Failure.invalidSnapshot }
        try library.validate()
        return LauncherSnapshot(id: id, date: date, kind: kind, groupCount: library.groups.count,
                                itemCount: library.groups.reduce(0) { $0 + $1.items.count })
    }
}
