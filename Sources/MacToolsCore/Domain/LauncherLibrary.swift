import Foundation

public struct LauncherGroup: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public fileprivate(set) var name: String
    public fileprivate(set) var items: [LauncherItem]
    public let emoji: String?

    public init(id: String, name: String, items: [LauncherItem] = [], emoji: String? = nil) {
        self.id = id
        self.name = name
        self.items = items
        self.emoji = emoji
    }
}

/// An ordered library with stable group and item identifiers.
public struct LauncherLibrary: Codable, Equatable, Sendable {
    public enum Layout: String, Codable, CaseIterable, Sendable {
        case grid, list
    }

    public enum Sort: String, Codable, CaseIterable, Sendable {
        case libraryOrder, name, usage
    }

    public enum Edit: Sendable {
        case addGroup(id: String, name: String)
        case renameGroup(id: String, name: String)
        case removeGroup(String)
        case reorderGroup(id: String, by: Int)
        case addItems([LauncherItem], group: String)
        case renameItem(id: String, name: String)
        case removeItem(String)
        case reorderItem(id: String, by: Int)
        case moveItem(id: String, toGroup: String)
        case rebindItem(id: String, target: LauncherItem.Target)
        case reviewScript(id: String, reference: LauncherFileReference, digest: String)
        case reviewSystemAction(id: String, action: LauncherSystemAction)
        case setShortcut(item: String, shortcut: Shortcut?)
        case setLayout(Layout)
        case setPinned(item: String, pinned: Bool)
        case setSort(Sort)
        case setPanelOptions(LauncherPanelOptions)
        case recordOpens([String: Int])
        case setInstalledApplications(Bool)
    }

    public enum Failure: Error, Equatable {
        case invalidLibrary
        case libraryChanged
        case invalidName
        case unknownGroup
        case unknownItem
        case duplicateIdentifier
        case incompatibleTarget
        case scriptChanged
        case systemActionChanged
        case invalidShortcut
        case shortcutTaken
        case invalidSnapshot
        case snapshotUnavailable
        case snapshotPreviewExpired
        case invalidUsageCount
        case importPreviewExpired
    }

    public let schemaVersion: Int
    public private(set) var groups: [LauncherGroup]
    private var savedLayout: Layout?
    private var savedSort: Sort?
    private var savedPanelOptions: LauncherPanelOptions?
    private var installedApplicationsPreference: Bool?

    public var layout: Layout { savedLayout ?? .grid }
    public var sort: Sort { savedSort ?? .libraryOrder }
    public var panelOptions: LauncherPanelOptions { savedPanelOptions ?? LauncherPanelOptions() }
    public var includesInstalledApplications: Bool { installedApplicationsPreference == true }
    public static let applicationDirectoryGroupID = "application-directory"

    public init(groups: [LauncherGroup]) {
        schemaVersion = 1
        self.groups = groups
    }

    public static let initial = Self(groups: [
        LauncherGroup(id: "favorites", name: "常用", items: [
            LauncherItem(id: "com.apple.finder", name: "访达", aliases: ["Finder"],
                         target: .application(bundleIdentifier: "com.apple.finder")),
            LauncherItem(id: "com.apple.systempreferences", name: "系统设置", aliases: ["System Settings"],
                         target: .application(bundleIdentifier: "com.apple.systempreferences")),
            LauncherItem(id: "com.apple.calculator", name: "计算器", aliases: ["Calculator"],
                         target: .application(bundleIdentifier: "com.apple.calculator")),
        ]),
    ])

    public func search(_ query: String, group: String? = nil) -> [LauncherItem] {
        directSearchResults(query, group: group).map(\.item)
    }

    /// Supplies literal matches while the panel's phonetic index is loading.
    public func directSearchResults(_ query: String, group: String? = nil) -> [LauncherSearchResult] {
        let results = groups.flatMap { entry -> [LauncherSearchResult] in
            guard group == nil || entry.id == group else { return [] }
            return LauncherCatalog(items: entry.items).search(query).map {
                LauncherSearchResult(item: $0, groupName: entry.name, groupID: entry.id)
            }
        }
        if sort == .libraryOrder, !results.contains(where: { $0.item.isPinned }) { return results }
        return results.sorted { first, second in
            if first.item.isPinned != second.item.isPinned { return first.item.isPinned }
            switch sort {
            case .libraryOrder: return false
            case .name: return first.item.name.localizedStandardCompare(second.item.name) == .orderedAscending
            case .usage: return first.item.usageCount > second.item.usageCount
            }
        }
    }

    public var shortcutItems: [LauncherItem] {
        groups.flatMap { $0.items.lazy.filter { $0.shortcut != nil } }
    }

    /// Adds a transient group to the search snapshot without changing the saved library.
    public func includingInstalledApplications(_ applications: [LauncherItem]) -> LauncherLibrary {
        guard includesInstalledApplications, !applications.isEmpty,
              !groups.contains(where: { $0.id == Self.applicationDirectoryGroupID }) else { return self }
        let savedItems = groups.flatMap(\.items)
        var knownBundles = Set(savedItems.compactMap { item -> String? in
            guard case .application(let identifier, _) = item.target else { return nil }
            return identifier.lowercased()
        })
        var ids = Set(savedItems.map(\.id))
        let discovered = applications.filter { item in
            guard case .application(let identifier, _) = item.target, Self.validItem(item),
                  !ids.contains(item.id), knownBundles.insert(identifier.lowercased()).inserted else { return false }
            ids.insert(item.id)
            return true
        }
        guard !discovered.isEmpty else { return self }
        var expanded = self
        expanded.groups.append(LauncherGroup(id: Self.applicationDirectoryGroupID, name: "应用目录", items: discovered))
        return expanded
    }

    /// Looks up a launch target by its stable identity, independently of the current search.
    public func item(id: String) -> LauncherItem? {
        itemIndex(id).map { groups[$0.group].items[$0.item] }
    }

    public func validate() throws {
        let items = groups.flatMap(\.items)
        guard schemaVersion == 1, Set(groups.map(\.id)).count == groups.count,
              Set(items.map(\.id)).count == items.count,
              groups.allSatisfy({ Self.validIdentifier($0.id) && Self.validName($0.name) }),
              items.allSatisfy({ Self.validItem($0) }) else { throw Failure.invalidLibrary }
    }

    public mutating func apply(_ edit: Edit) throws {
        switch edit {
        case .addGroup(let id, let name):
            guard Self.validIdentifier(id) else { throw Failure.invalidLibrary }
            guard !groups.contains(where: { $0.id == id }) else { throw Failure.duplicateIdentifier }
            groups.append(LauncherGroup(id: id, name: try normalizedName(name)))
        case .renameGroup(let id, let name):
            let index = try groupIndex(id)
            groups[index].name = try normalizedName(name)
        case .removeGroup(let id):
            groups.remove(at: try groupIndex(id))
        case .reorderGroup(let id, let offset):
            let index = try groupIndex(id)
            if let destination = shifted(index, by: offset, count: groups.count) {
                let group = groups.remove(at: index)
                groups.insert(group, at: destination)
            }
        case .addItems(let items, let group):
            let index = try groupIndex(group)
            var identifiers = Set(groups.flatMap(\.items).map(\.id))
            let normalized = try items.map { candidate in
                var item = candidate
                item.name = try normalizedName(item.name)
                guard Self.validItem(item) else { throw Failure.invalidLibrary }
                guard identifiers.insert(item.id).inserted else { throw Failure.duplicateIdentifier }
                return item
            }
            groups[index].items.append(contentsOf: normalized)
        case .renameItem(let id, let name):
            guard let (group, item) = itemIndex(id) else { throw Failure.unknownItem }
            groups[group].items[item].name = try normalizedName(name)
        case .removeItem(let id):
            guard let (group, item) = itemIndex(id) else { throw Failure.unknownItem }
            groups[group].items.remove(at: item)
        case .reorderItem(let id, let offset):
            guard let (group, item) = itemIndex(id) else { throw Failure.unknownItem }
            if let destination = shifted(item, by: offset, count: groups[group].items.count) {
                let entry = groups[group].items.remove(at: item)
                groups[group].items.insert(entry, at: destination)
            }
        case .moveItem(let id, let target):
            guard let (source, item) = itemIndex(id) else { throw Failure.unknownItem }
            let destination = try groupIndex(target)
            if source != destination {
                let entry = groups[source].items.remove(at: item)
                groups[destination].items.append(entry)
            }
        case .rebindItem(let id, let target):
            guard let (group, index) = itemIndex(id) else { throw Failure.unknownItem }
            var item = groups[group].items[index]
            guard item.target.kind == target.kind, let location = target.localLocation else {
                throw Failure.incompatibleTarget
            }
            if let oldPath = item.target.localLocation?.path {
                item.aliases = item.aliases.map { $0 == oldPath ? location.path : $0 }
            }
            if case .script(let script) = target {
                item.target = .script(LauncherScript(reference: script.reference))
            } else {
                item.target = target
            }
            guard Self.validItem(item) else { throw Failure.invalidLibrary }
            groups[group].items[index] = item
        case .reviewScript(let id, let reference, let digest):
            guard let (group, index) = itemIndex(id) else { throw Failure.unknownItem }
            let current = groups[group].items[index]
            guard case .script(let script) = current.target, script.reference == reference else {
                throw Failure.scriptChanged
            }
            guard LauncherScript.validDigest(digest) else { throw Failure.invalidLibrary }
            groups[group].items[index].target = .script(LauncherScript(reference: reference, reviewedDigest: digest))
        case .reviewSystemAction(let id, let action):
            guard let (group, index) = itemIndex(id) else { throw Failure.unknownItem }
            guard case .system(let current, _) = groups[group].items[index].target, current == action else {
                throw Failure.systemActionChanged
            }
            groups[group].items[index].target = .system(action: action, reviewed: true)
        case .setShortcut(let id, let shortcut):
            guard let (group, index) = itemIndex(id) else { throw Failure.unknownItem }
            if let shortcut {
                guard shortcut.isValid else { throw Failure.invalidShortcut }
                guard !shortcutItems.contains(where: { $0.id != id && $0.shortcut?.usesSameKeys(as: shortcut) == true })
                else { throw Failure.shortcutTaken }
            }
            groups[group].items[index].shortcut = shortcut
        case .setLayout(let layout):
            if layout != self.layout { savedLayout = layout }
        case .setPinned(let id, let pinned):
            guard let (group, item) = itemIndex(id) else { throw Failure.unknownItem }
            groups[group].items[item].setPinned(pinned)
        case .setSort(let sort):
            if sort != self.sort { savedSort = sort }
        case .setPanelOptions(let options):
            if options != panelOptions { savedPanelOptions = options }
        case .setInstalledApplications(let include):
            installedApplicationsPreference = include ? true : nil
        case .recordOpens(let counts):
            guard counts.values.allSatisfy({ $0 > 0 }) else { throw Failure.invalidUsageCount }
            for group in groups.indices {
                for item in groups[group].items.indices {
                    if let increment = counts[groups[group].items[item].id] {
                        groups[group].items[item].recordOpens(increment)
                    }
                }
            }
        }
    }

    private func groupIndex(_ id: String) throws -> Int {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { throw Failure.unknownGroup }
        return index
    }

    private func itemIndex(_ id: String) -> (group: Int, item: Int)? {
        for (group, value) in groups.enumerated() {
            if let item = value.items.firstIndex(where: { $0.id == id }) { return (group, item) }
        }
        return nil
    }

    private func shifted(_ index: Int, by offset: Int, count: Int) -> Int? {
        let (destination, overflow) = index.addingReportingOverflow(offset)
        guard !overflow, (0..<count).contains(destination), destination != index else { return nil }
        return destination
    }

    private func normalizedName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.validName(trimmed) else { throw Failure.invalidName }
        return trimmed
    }

    private static func validName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains(where: \.isNewline)
            && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func validIdentifier(_ id: String) -> Bool {
        !id.isEmpty && !id.contains(where: \.isWhitespace)
    }

    private static func validItem(_ item: LauncherItem) -> Bool {
        guard validIdentifier(item.id), validName(item.name), item.usageCount >= 0,
              item.customIconID.map(LauncherCustomIcon.validID) != false else { return false }
        switch item.target {
        case .application(let identifier, let location):
            return validIdentifier(identifier) && location?.isFileURL != false
        case .file(let reference), .folder(let reference):
            return reference.location.isFileURL
        case .website(let url):
            return LauncherItem.Target.isWebsite(url)
        case .script(let script):
            return script.reference.location.isFileURL && script.reviewedDigest.map(LauncherScript.validDigest) != false
        case .system:
            return true
        case .needsLocation(let kind, let original):
            return [.application, .file, .folder, .script].contains(kind)
                && original.map { !$0.isEmpty && $0.utf8.count <= 4096 } != false
        }
    }

    fileprivate mutating func mergeRolanGroups(_ incoming: [LauncherGroup]) {
        var existingItems = Set(groups.flatMap(\.items).map(\.id))
        var indexByGroup = Dictionary(uniqueKeysWithValues: groups.enumerated().map { ($0.element.id, $0.offset) })
        for source in incoming {
            let additions = source.items.filter { existingItems.insert($0.id).inserted }
            if let index = indexByGroup[source.id] {
                groups[index].items.append(contentsOf: additions)
            } else {
                indexByGroup[source.id] = groups.count
                groups.append(LauncherGroup(id: source.id, name: source.name, items: additions, emoji: source.emoji))
            }
        }
    }

    fileprivate mutating func attachRolanIcons(_ candidates: [String: LauncherCustomIcon]) -> [LauncherCustomIcon] {
        guard !candidates.isEmpty else { return [] }
        var attached: [LauncherCustomIcon] = []
        for group in groups.indices {
            for row in groups[group].items.indices {
                let item = groups[group].items[row]
                guard item.customIconID == nil, let image = candidates[item.id] else { continue }
                groups[group].items[row].customIconID = image.id
                attached.append(image)
            }
        }
        return attached
    }
}

/// Reads and edits one library serially, publishing a snapshot only after a successful write.
public actor LauncherLibraryStore {
    private let repository: LauncherLibraryRepository?
    private let snapshotCalendar: Calendar
    private var current: LauncherLibrary?

    public init(repository: LauncherLibraryRepository?, snapshotCalendar: Calendar = .autoupdatingCurrent) {
        self.repository = repository
        self.snapshotCalendar = snapshotCalendar
    }

    public func load() throws -> LauncherLibrary {
        let loaded = try repository?.read() ?? .initial
        try loaded.validate()
        current = loaded
        return loaded
    }

    /// Loads saved shortcut targets without retaining the full catalog during app launch.
    public func shortcutsForStartup() throws -> [LauncherItem] {
        guard let saved = try repository?.read() else { return [] }
        let items = saved.shortcutItems
        guard !items.isEmpty else { return [] }
        try saved.validate()
        return items
    }

    public func releaseCachedLibrary() { current = nil }

    public func edit(_ edit: LauncherLibrary.Edit, at date: Date = .now) throws -> LauncherLibrary {
        guard let repository else { throw LauncherLibraryRepository.Failure.unavailable }
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        let latest = try editableLibrary(from: repository)
        var revised = latest
        try revised.apply(edit)
        if revised != latest {
            try retainDailyBaseline(latest, at: date, in: repository)
            try repository.save(revised)
        }
        current = revised
        return revised
    }

    /// Lists verified snapshots, preserving malformed files for recovery.
    public func snapshots() throws -> LauncherSnapshotListing {
        guard let repository else { throw LauncherLibraryRepository.Failure.unavailable }
        return try listSnapshots(in: repository)
    }

    /// Creates a snapshot of the current library under the same lease used for edits.
    public func createSnapshot(at date: Date = .now) throws -> LauncherSnapshotListing {
        guard let repository else { throw LauncherLibraryRepository.Failure.unavailable }
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        return try saveSnapshot(try editableLibrary(from: repository), as: .manual, at: date,
                                id: "manual-\(UUID().uuidString)", in: repository)
    }

    public func previewRolanImport(
        groups: [LauncherGroup], batchID: String, preferences: RolanMigrationPreview.Preferences? = nil,
        icons: [String: LauncherCustomIcon] = [:]
    ) throws -> LauncherRolanImportProposal {
        guard let repository else { throw LauncherLibraryRepository.Failure.unavailable }
        guard LauncherScript.validDigest(batchID) else { throw LauncherLibrary.Failure.invalidLibrary }
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        let before = try editableLibrary(from: repository)
        let original = Set(before.groups.flatMap(\.items).map(\.id))
        var after = before
        after.mergeRolanGroups(groups)
        let attached = after.attachRolanIcons(icons)
        if let preferences {
            var options = before.panelOptions
            options.hidesOnFocusLoss = preferences.hideOnClickOutside ?? options.hidesOnFocusLoss
            options.closesAfterOpen = preferences.hideAfterLaunch ?? options.closesAfterOpen
            if options != before.panelOptions { try after.apply(.setPanelOptions(options)) }
            if let enabled = preferences.searchApplicationsFolder, enabled != before.includesInstalledApplications {
                try after.apply(.setInstalledApplications(enabled))
            }
        }
        try after.validate()
        let added = after.groups.flatMap(\.items).filter { !original.contains($0.id) }
        return LauncherRolanImportProposal(batchID: batchID, before: before, after: after, icons: attached,
                                           addedGroups: after.groups.count - before.groups.count, addedItems: added.count,
                                           needsLocation: added.filter { $0.target.requiresLocation }.count, addedIcons: attached.count)
    }

    /// Commits the confirmed merge after verifying the prior library snapshot.
    public func mergeRolanImport(_ proposal: LauncherRolanImportProposal, at date: Date = .now) throws -> LauncherLibrary {
        guard let repository else { throw LauncherLibraryRepository.Failure.unavailable }
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        let latest = try repository.read() ?? .initial
        if latest == proposal.after {
            current = latest
            return latest
        }
        guard latest == proposal.before else { throw LauncherLibrary.Failure.importPreviewExpired }
        guard proposal.hasChanges else { return latest }
        try proposal.after.validate()
        let id = "import-\(proposal.batchID)"
        if let backup = try repository.readSnapshot(id: id) {
            guard backup.kind == .beforeImport else { throw LauncherLibrary.Failure.invalidSnapshot }
            if backup.library != latest {
                _ = try saveSnapshot(latest, as: .beforeImport, at: date, id: "import-\(UUID().uuidString)", in: repository)
            }
        } else {
            _ = try saveSnapshot(latest, as: .beforeImport, at: date, id: id, in: repository)
        }
        try repository.saveIcons(proposal.icons)
        try repository.save(proposal.after)
        guard try repository.read() == proposal.after else { throw LauncherLibrary.Failure.invalidLibrary }
        current = proposal.after
        return proposal.after
    }

    public func previewRestore(id: String) throws -> LauncherRestorePreview {
        guard let repository else { throw LauncherLibraryRepository.Failure.unavailable }
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        let (snapshot, summary) = try verifiedSnapshot(id: id, in: repository)
        let bytes = try repository.readLibraryBytes()
        var original: LauncherLibrary?
        if let bytes {
            if let decoded = try? repository.decodeLibrary(bytes), (try? decoded.validate()) != nil {
                original = decoded
            }
        } else {
            original = .initial
        }
        return LauncherRestorePreview(snapshot: summary, expectedFile: bytes, current: original, restored: snapshot.library)
    }

    /// Rechecks the preview and verifies a recovery copy before writing the replacement.
    public func restore(_ preview: LauncherRestorePreview, at date: Date = .now) throws -> LauncherLibrary {
        guard let repository else { throw LauncherLibraryRepository.Failure.unavailable }
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        let bytes = try repository.readLibraryBytes()
        let (snapshot, summary) = try verifiedSnapshot(id: preview.snapshot.id, in: repository)
        guard bytes == preview.expectedFile, snapshot.library == preview.restoredLibrary, summary == preview.snapshot else {
            throw LauncherLibrary.Failure.snapshotPreviewExpired
        }
        if preview.hasChanges {
            if let original = preview.currentLibrary {
                _ = try saveSnapshot(original, as: .beforeRestore, at: date,
                                     id: "restore-\(UUID().uuidString)", preserving: summary.id, in: repository)
            } else if let bytes {
                do {
                    try repository.archiveDamagedLibrary(bytes)
                } catch {
                    throw LauncherLibrary.Failure.snapshotUnavailable
                }
            }
            try repository.save(snapshot.library)
        }
        current = snapshot.library
        return snapshot.library
    }

    private func editableLibrary(from repository: LauncherLibraryRepository) throws -> LauncherLibrary {
        let latest = try repository.read() ?? .initial
        guard current == nil || current == latest else { throw LauncherLibrary.Failure.libraryChanged }
        try latest.validate()
        return latest
    }

    private func retainDailyBaseline(_ library: LauncherLibrary, at date: Date, in repository: LauncherLibraryRepository) throws {
        let day = snapshotCalendar.dateComponents([.year, .month, .day], from: date)
        let id = "daily-\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)"
        do {
            if let previous = try repository.readSnapshot(id: id) {
                guard try previous.summary(id: id).kind == .daily else { throw LauncherLibrary.Failure.invalidSnapshot }
                return
            }
            _ = try saveSnapshot(library, as: .daily, at: date, id: id, in: repository)
        } catch {
            throw LauncherLibrary.Failure.snapshotUnavailable
        }
    }

    private func verifiedSnapshot(
        id: String, in repository: LauncherLibraryRepository
    ) throws -> (LauncherSnapshotDocument, LauncherSnapshot) {
        do {
            guard let record = try repository.readSnapshot(id: id) else { throw LauncherLibrary.Failure.invalidSnapshot }
            return (record, try record.summary(id: id))
        } catch {
            throw LauncherLibrary.Failure.invalidSnapshot
        }
    }

    private func listSnapshots(in repository: LauncherLibraryRepository) throws -> LauncherSnapshotListing {
        let ids = try repository.snapshotIDs()
        let valid = ids.compactMap { id in try? verifiedSnapshot(id: id, in: repository).1 }
        let ordered = valid.sorted { $0.date == $1.date ? $0.id > $1.id : $0.date > $1.date }
        return LauncherSnapshotListing(snapshots: ordered, unreadableCount: ids.count - valid.count)
    }

    private func saveSnapshot(
        _ library: LauncherLibrary, as kind: LauncherSnapshot.Kind, at date: Date, id: String,
        preserving sourceID: String? = nil, in repository: LauncherLibraryRepository
    ) throws -> LauncherSnapshotListing {
        let document = LauncherSnapshotDocument(date: date, kind: kind, library: library)
        do {
            try repository.saveSnapshot(document, id: id)
            let listing = try listSnapshots(in: repository)
            guard listing.snapshots.contains(where: { $0.id == id }) else { throw LauncherLibrary.Failure.invalidSnapshot }
            // Keep the new rollback point and the source of any restore in progress.
            let protected = Set([id, sourceID].compactMap { $0 })
            let candidates = listing.snapshots.filter { !protected.contains($0.id) }
            let available = 7 - protected.count
            for snapshot in candidates.dropFirst(available) { try repository.removeSnapshot(id: snapshot.id) }
            let kept = protected.union(candidates.prefix(available).map(\.id))
            return LauncherSnapshotListing(snapshots: listing.snapshots.filter { kept.contains($0.id) },
                                           unreadableCount: listing.unreadableCount)
        } catch {
            throw LauncherLibrary.Failure.snapshotUnavailable
        }
    }
}
