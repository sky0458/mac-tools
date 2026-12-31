import Foundation
import MacToolsCore
import Testing

struct LauncherLibraryTests {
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
