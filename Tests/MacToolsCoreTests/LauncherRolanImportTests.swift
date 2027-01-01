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

    @Test func standalonePanelSettingsHaveTheirOwnBackupAndDoNotAddProjects() async throws {
        let context = setup()
        defer { try? FileManager.default.removeItem(at: context.root) }
        let store = LauncherLibraryStore(repository: context.repository)
        let initial = try await store.load()
        let bytes = Data(#"{"layoutAxis":"horizontal","hideAfterLaunch":false,"searchApplicationsFolder":true}"#.utf8)
        let source = try RolanMigrationPreview.settings(bytes)
        #expect(source.shortcut == .disabled)
        let proposal = try await store.previewRolanImport(groups: [], batchID: batchID, preferences: source)
        #expect(proposal.hasChanges)
        #expect(proposal.addedItems == 0)
        let imported = try await store.mergeRolanImport(proposal)
        #expect(imported.groups == initial.groups)
        #expect(imported.panelOptions.hidesOnFocusLoss)
        #expect(!imported.panelOptions.closesAfterOpen)
        #expect(imported.includesInstalledApplications)
        let backup = try #require(try await store.snapshots().snapshots.first { $0.kind == .beforeImport })
        let restore = try await store.previewRestore(id: backup.id)
        #expect(try await store.restore(restore) == initial)
    }

    @Test func launcherShortcutImportAndUndoRemainScopedAcrossOtherChanges() async throws {
        let context = setup()
        defer { try? FileManager.default.removeItem(at: context.root) }
        let repository = SettingsRepository(file: context.root.appendingPathComponent("settings.json"))
        let store = RolanShortcutMigrationStore(settings: repository, journalDirectory: context.root.appendingPathComponent("Migrations"))
        let proposal = try await store.propose(.disabled, id: batchID)
        #expect(proposal.before.effectiveShortcut == Shortcut(keyCode: 49, keyLabel: "空格", modifiers: .option))
        #expect(proposal.after.effectiveShortcut == nil)
        #expect(try await store.apply(proposal).outcome == .applied)
        #expect(try await store.apply(proposal).outcome == .alreadyApplied)

        try repository.update { $0.menuBarEnabled = true }
        let undo = try await store.proposeUndo(batchID)
        #expect(try await store.undo(undo).outcome == .undone)
        #expect(try repository.read() == SavedSettings(menuBarEnabled: true))
    }

    @Test func storesOneIconForMultipleItemsAndCanRestoreItsReferences() async throws {
        let context = setup()
        defer { try? FileManager.default.removeItem(at: context.root) }
        let store = LauncherLibraryStore(repository: context.repository)
        let importPlan = try await store.previewRolanImport(groups: try groups(), batchID: batchID)
        let original = try await store.mergeRolanImport(importPlan)
        let bytes = try fixtureIcon()
        let icon = try LauncherCustomIcon(id: String(repeating: "1", count: 64), bytes: bytes)
        let icons = ["rolan-website": icon, "rolan-file": icon]
        let iconPlan = try await store.previewRolanImport(groups: [], batchID: batchID, icons: icons)
        #expect(iconPlan.addedItems == 0)
        #expect(iconPlan.addedIcons == 2)

        let imported = try await store.mergeRolanImport(iconPlan, at: Date(timeIntervalSince1970: 2_000_000_000))
        #expect(imported.item(id: "rolan-website")?.customIconID == icon.id)
        #expect(imported.item(id: "rolan-file")?.customIconID == icon.id)
        let directory = context.root.appendingPathComponent("Icons", isDirectory: true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["\(icon.id).png"])
        #expect(try Data(contentsOf: directory.appendingPathComponent("\(icon.id).png")) == bytes)
        let restorePoint = try #require(try await store.snapshots().snapshots.first { $0.kind == .beforeImport })
        let undo = try await store.previewRestore(id: restorePoint.id)
        #expect(try await store.restore(undo) == original)
    }

    @Test func refusesConflictingIconBytesBeforeLinkingThemIntoTheLibrary() async throws {
        let context = setup()
        defer { try? FileManager.default.removeItem(at: context.root) }
        let store = LauncherLibraryStore(repository: context.repository)
        let icon = try LauncherCustomIcon(id: String(repeating: "2", count: 64), bytes: fixtureIcon())
        let plan = try await store.previewRolanImport(groups: try groups(), batchID: batchID, icons: ["rolan-website": icon])
        let directory = context.root.appendingPathComponent("Icons", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let replacement = Data("occupied".utf8)
        let target = directory.appendingPathComponent("\(icon.id).png")
        try replacement.write(to: target)

        await #expect(throws: LauncherCustomIcon.Failure.conflictingImage) { try await store.mergeRolanImport(plan) }
        #expect(try Data(contentsOf: target) == replacement)
        #expect(try await store.load() == LauncherLibrary.initial)
    }

    private func fixtureIcon() throws -> Data {
        try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jR1sAAAAASUVORK5CYII="))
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
