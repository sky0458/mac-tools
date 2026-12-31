import Foundation
import MacToolsCore
import Testing

struct LauncherRolanImportTests {
    private let batchID = String(repeating: "f", count: 64)

    @Test func addsInOrderAndReusesTheBackupAcrossRetriesAndRestores() async throws {
        let context = setup()
        defer { try? FileManager.default.removeItem(at: context.root) }
        let store = LauncherLibraryStore(repository: context.repository)
        let prior = try await store.load()
        let incoming = try groups()
        let proposal = try await store.previewRolanImport(groups: incoming, batchID: batchID)
        #expect(proposal.addedGroups == 2)
        #expect(proposal.addedItems == 3)
        #expect(proposal.needsLocation == 1)

        let merged = try await store.mergeRolanImport(proposal)
        #expect(merged.groups.map(\.id) == ["favorites", "rolan-one", "rolan-two"])
        #expect(merged.groups[1].emoji == "⭐️")
        #expect(merged.groups[1].items.map(\.id) == ["rolan-website", "rolan-file"])
        #expect(merged.item(id: "rolan-website")?.usageCount == 4)
        #expect(try await store.mergeRolanImport(proposal) == merged)
        #expect(try await store.snapshots().snapshots.filter { $0.kind == .beforeImport }.count == 1)

        let restarted = LauncherLibraryStore(repository: context.repository)
        let duplicate = try await restarted.previewRolanImport(groups: incoming, batchID: batchID)
        #expect(!duplicate.hasChanges)
        let snapshots = try await restarted.snapshots()
        let backup = try #require(snapshots.snapshots.first { $0.kind == .beforeImport })
        let rollback = try await restarted.previewRestore(id: backup.id)
        #expect(rollback.removedItems == 3)
        #expect(try await restarted.restore(rollback) == prior)
    }

    @Test func preservesNewerEditsWhenThePreviewExpiresAndKeepsOriginalDataOnBackupFailure() async throws {
        let context = setup()
        defer { try? FileManager.default.removeItem(at: context.root) }
        let store = LauncherLibraryStore(repository: context.repository)
        let incoming = try groups()
        let stale = try await store.previewRolanImport(groups: incoming, batchID: batchID)
        _ = try await store.edit(.renameGroup(id: "favorites", name: "Edited"))
        await #expect(throws: LauncherLibrary.Failure.importPreviewExpired) { try await store.mergeRolanImport(stale) }

        let fresh = try await store.previewRolanImport(groups: incoming, batchID: batchID)
        let history = context.root.appendingPathComponent("Snapshots", isDirectory: true)
        try FileManager.default.moveItem(at: history, to: context.root.appendingPathComponent("Previous snapshots"))
        try Data().write(to: history)
        await #expect(throws: (any Error).self) { try await store.mergeRolanImport(fresh) }
        let current = try await store.load()
        #expect(current.groups.map(\.name) == ["Edited"])
    }

    @Test func rebindsAnImportedMissingFileWithoutChangingItsIdentityAndKeepsActionsUnreviewed() async throws {
        let context = setup()
        defer { try? FileManager.default.removeItem(at: context.root) }
        let store = LauncherLibraryStore(repository: context.repository)
        let proposal = try await store.previewRolanImport(groups: try groups(), batchID: batchID)
        let merged = try await store.mergeRolanImport(proposal)
        #expect(merged.item(id: "rolan-file")?.target.requiresLocation == true)
        #expect(merged.item(id: "rolan-restart")?.target == .system(action: .restart, reviewed: false))

        let reference = LauncherFileReference(location: URL(fileURLWithPath: "/tmp/fixture.txt"), bookmark: nil)
        let rebound = try await store.edit(.rebindItem(id: "rolan-file", target: .file(reference)))
        #expect(rebound.item(id: "rolan-file")?.target == .file(reference))
        #expect(rebound.item(id: "rolan-file")?.name == "Notes")
        let repeated = try await store.previewRolanImport(groups: try groups(), batchID: batchID)
        #expect(!repeated.hasChanges)
    }

    private func setup() -> (root: URL, repository: LauncherLibraryRepository) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (root, LauncherLibraryRepository(file: root.appendingPathComponent("library.json")))
    }

    private func groups() throws -> [LauncherGroup] {
        let website = try #require(URL(string: "https://example.test"))
        return [
            LauncherGroup(id: "rolan-one", name: "First", items: [
                LauncherItem(id: "rolan-website", name: "Website", target: .website(website), usageCount: 4),
                LauncherItem(id: "rolan-file", name: "Notes",
                             target: .needsLocation(kind: .file, original: "C:\\Users\\notes.txt")),
            ], emoji: "⭐️"),
            LauncherGroup(id: "rolan-two", name: "Second", items: [
                LauncherItem(id: "rolan-restart", name: "Restart", target: .system(action: .restart, reviewed: false)),
            ]),
        ]
    }
}
