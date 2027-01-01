import Foundation
import MacToolsCore
import Testing

struct LauncherLibraryTests {
    @Test func opensExistingLibrariesInGridAndPersistsTheChosenLayout() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = LauncherLibraryRepository(file: directory.appendingPathComponent("library.json"))
        let old = Data(#"{"schemaVersion":1,"groups":[{"id":"saved","name":"预存","items":[]}]}"#.utf8)
        let legacy = try JSONDecoder().decode(LauncherLibrary.self, from: old)
        #expect(legacy.layout == .grid)
        try repository.save(legacy)
        let store = LauncherLibraryStore(repository: repository)

        let changed = try await store.edit(.setLayout(.list))
        let reopened = try await LauncherLibraryStore(repository: repository).load()
        #expect(reopened == changed)
        #expect(reopened.layout == .list)
        #expect(reopened.groups == legacy.groups)
    }

    @Test func persistsThePinAndSortWithoutChangingItemOrder() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = LauncherLibraryRepository(file: directory.appendingPathComponent("library.json"))
        let store = LauncherLibraryStore(repository: repository)
        let id = "com.apple.calculator"
        _ = try await store.edit(.setPinned(item: id, pinned: true))
        _ = try await store.edit(.setSort(.name))
        let saved = try await LauncherLibraryStore(repository: repository).load()
        #expect(saved.item(id: id)?.isPinned == true)
        #expect(saved.sort == .name)
        #expect(saved.groups.first?.items.map(\.id) == LauncherLibrary.initial.groups.first?.items.map(\.id))
    }

    @Test func persistsPanelBehaviorAndIncludesItInSnapshotPreviews() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = LauncherLibraryRepository(file: directory.appendingPathComponent("library.json"))
        let store = LauncherLibraryStore(repository: repository)
        let listing = try await store.createSnapshot()
        let snapshot = try #require(listing.snapshots.first)
        let options = LauncherPanelOptions(position: .upper, hidesOnFocusLoss: false, closesAfterOpen: false)

        _ = try await store.edit(.setPanelOptions(options))
        #expect(try await LauncherLibraryStore(repository: repository).load().panelOptions == options)
        let preview = try await store.previewRestore(id: snapshot.id)
        #expect(preview.changesPanelOptions)
        #expect(try await store.restore(preview).panelOptions == LauncherPanelOptions())
    }

    @Test func batchesUsagePersistsItAndOrdersPinnedItemsBeforeFrequentItems() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = LauncherLibraryRepository(file: directory.appendingPathComponent("library.json"))
        let store = LauncherLibraryStore(repository: repository)
        let finder = "com.apple.finder"
        let calculator = "com.apple.calculator"
        let pinned = "com.apple.systempreferences"
        _ = try await store.edit(.setPinned(item: pinned, pinned: true))
        let tied = try await store.edit(.setSort(.usage))
        #expect(tied.directSearchResults("").map(\.id) == [pinned, finder, calculator])
        _ = try await store.edit(.recordOpens([finder: 2, calculator: 6, "removed": 100]))
        _ = try await store.edit(.recordOpens([finder: 1, calculator: 2]))

        let saved = try await LauncherLibraryStore(repository: repository).load()
        #expect(saved.item(id: finder)?.usageCount == 3)
        #expect(saved.item(id: calculator)?.usageCount == 8)
        #expect(saved.item(id: pinned)?.usageCount == 0)
        #expect(saved.item(id: "removed") == nil)
        #expect(saved.directSearchResults("").map(\.id) == [pinned, calculator, finder])
        #expect(try LauncherSearchIndex(library: saved).search("").map(\.id) == [pinned, calculator, finder])
    }

    @Test func rejectsInvalidUsageBatchesBeforeMutationAndSaturatesLargeCounts() throws {
        var library = LauncherLibrary.initial
        let finder = "com.apple.finder"
        let calculator = "com.apple.calculator"
        #expect(throws: LauncherLibrary.Failure.invalidUsageCount) {
            try library.apply(.recordOpens([finder: 4, calculator: -1]))
        }
        #expect(library == .initial)
        try library.apply(.recordOpens([finder: .max]))
        try library.apply(.recordOpens([finder: 1]))
        #expect(library.item(id: finder)?.usageCount == .max)
    }

    @Test func conflictingShortcutLeavesBothItemsUnchanged() throws {
        var library = LauncherLibrary.initial
        let first = "com.apple.finder"
        let second = "com.apple.calculator"
        let firstBinding = Shortcut(keyCode: 0, keyLabel: "A", modifiers: [.control, .option])
        let secondBinding = Shortcut(keyCode: 1, keyLabel: "S", modifiers: [.control, .option])
        try library.apply(.setShortcut(item: first, shortcut: firstBinding))
        try library.apply(.setShortcut(item: second, shortcut: secondBinding))

        let collision = Shortcut(keyCode: 0, keyLabel: "Q", modifiers: firstBinding.modifiers)
        #expect(throws: LauncherLibrary.Failure.shortcutTaken) {
            try library.apply(.setShortcut(item: second, shortcut: collision))
        }
        #expect(library.item(id: first)?.shortcut == firstBinding)
        #expect(library.item(id: second)?.shortcut == secondBinding)
    }

    @Test func startupReadsOnlyLibrariesWithSavedShortcuts() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = LauncherLibraryRepository(file: directory.appendingPathComponent("library.json"))
        let store = LauncherLibraryStore(repository: repository)
        let id = "com.apple.finder"
        let key = Shortcut(keyCode: 0, keyLabel: "A", modifiers: .control)
        #expect(try await store.shortcutsForStartup().isEmpty)

        _ = try await store.edit(.setShortcut(item: id, shortcut: key))
        let reopened = LauncherLibraryStore(repository: repository)
        let startupItems = try await reopened.shortcutsForStartup()
        #expect(startupItems.map(\.id) == [id])
        #expect(startupItems.first?.shortcut == key)

        _ = try await reopened.edit(.setShortcut(item: id, shortcut: nil))
        #expect(try await store.shortcutsForStartup().isEmpty)
    }

    @Test func movesRenamesAndSortsItemsWhilePreservingTheirTargets() throws {
        var library = LauncherLibrary.initial
        let original = try #require(library.search("Finder").first)
        try library.apply(.addGroup(id: "work", name: "  工作  "))
        try library.apply(.moveItem(id: original.id, toGroup: "work"))
        try library.apply(.renameItem(id: original.id, name: "文件浏览"))
        try library.apply(.reorderGroup(id: "work", by: -1))
        try library.apply(.reorderItem(id: original.id, by: .max))

        #expect(library.groups.map { $0.name } == ["工作", "常用"])
        #expect(library.search("Finder", group: "favorites").isEmpty)
        let updated = try #require(library.search("文件浏览", group: "work").first)
        #expect(updated.id == original.id)
        #expect(updated.target == original.target)
        try library.validate()
    }

    @Test func concurrentEditorMustReloadBeforeOverwritingNewerChanges() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = LauncherLibraryRepository(file: directory.appendingPathComponent("library.json"))
        let first = LauncherLibraryStore(repository: repository)
        let second = LauncherLibraryStore(repository: repository)
        _ = try await first.load()
        _ = try await second.load()

        let committed = try await first.edit(.addGroup(id: "first", name: "第一个分组"))
        await #expect(throws: LauncherLibrary.Failure.libraryChanged) {
            try await second.edit(.addGroup(id: "second", name: "第二个分组"))
        }
        #expect(try repository.read() == committed)

        _ = try await second.load()
        let revised = try await second.edit(.addGroup(id: "second", name: "第二个分组"))
        #expect(revised.groups.map { $0.id } == ["favorites", "first", "second"])
        #expect(try await LauncherLibraryStore(repository: repository).load() == revised)
    }

    @Test func keepsUnknownOrInvalidDataAvailableForRecovery() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("library.json")
        let original = Data(#"{"schemaVersion":2,"groups":[]}"#.utf8)
        try original.write(to: file)
        let store = LauncherLibraryStore(repository: LauncherLibraryRepository(file: file))

        await #expect(throws: LauncherLibrary.Failure.invalidLibrary) { try await store.load() }
        #expect(try Data(contentsOf: file) == original)
    }
}
