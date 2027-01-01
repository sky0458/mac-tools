import Foundation
import MacToolsCore
import Testing

struct NotesWorkspaceImportTests {
    private let workspaceID = "df95d8a4-d8f7-4a6a-ad2a-2d859d9f6236"
    private let groupID = "e7153fb7-bfb7-4002-bb51-edb43371c00c"
    private let firstID = "5f838a57-2069-4919-b202-bef8a03966d7"
    private let trashID = "e8c6c118-6f08-40ee-ad69-76765d357aaf"
    private let linkedID = "341af990-38d9-4bb3-8021-df9d685973c2"

    @Test func copiesValidContentAndKeepsUnsafeAndMissingReferencesOutOfTheNewWorkspace() async throws {
        let fixture = try makeSource()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let base = fixture.root.appendingPathComponent("MacTools Notes")
        let store = NotesWorkspaceImportStore(base: base) { $0.starts(with: [0x89, 0x50]) }
        let preview = try await store.inspect(fixture.source)
        #expect(preview.noteCount == 2)
        #expect(preview.trashCount == 1)
        #expect(preview.openCount == 1)
        #expect(preview.skippedNotes == 1)
        #expect(preview.assetCount == 1)
        #expect(preview.missingImages == 1)
        #expect(preview.skippedFiles == 2)
        #expect(preview.recoveryCount == 2)
        #expect(!preview.hasDuplicate)

        let result = try await store.apply(preview.token, destination: .importWorkspace)
        let docs = NotesWorkspaceStore(repository: NotesWorkspaceRepository(root: result.directory, recoveryRoot: base))
        let imported = try await docs.load(createIfMissing: false)
        let id = try #require(UUID(uuidString: firstID))
        let document = try await docs.open(id, in: imported.id)
        #expect(imported.id == UUID(uuidString: workspaceID))
        #expect(imported.groups[groupID] == "交接")
        #expect(document.contents == fixture.body)
        #expect(document.metadata.pinned)
        #expect(document.metadata.paper == .rose)
        #expect(document.metadata.imageSizes["attached"] == .compact)
        let localAsset = result.directory.appendingPathComponent("assets/ok.png")
        #expect(try Data(contentsOf: localAsset) == fixture.image)
        let stash = result.directory.appendingPathComponent(".recovery/\(firstID).previous.md")
        #expect(try Data(contentsOf: stash) == Data("旧正文".utf8))
        #expect(!FileManager.default.fileExists(atPath: result.directory.appendingPathComponent("notes/\(linkedID).md").path))
        #expect(try Data(contentsOf: fixture.source.appendingPathComponent("workspace.json")) == fixture.index)
    }

    @Test func duplicateWorkspaceCanBeReusedOrCommittedWithANewIdentityAfterRestart() async throws {
        let fixture = try makeSource()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let base = fixture.root.appendingPathComponent("MacTools Notes")
        let original = NotesWorkspaceImportStore(base: base) { !$0.isEmpty }
        let first = try await original.inspect(fixture.source)
        let imported = try await original.apply(first.token, destination: .importWorkspace)

        let resumed = NotesWorkspaceImportStore(base: base) { !$0.isEmpty }
        let duplicate = try await resumed.inspect(fixture.source)
        #expect(duplicate.hasDuplicate)
        await #expect(throws: NotesWorkspaceImportStore.Failure.duplicateWorkspace) {
            try await resumed.apply(duplicate.token, destination: .importWorkspace)
        }
        let existing = try await resumed.apply(duplicate.token, destination: .keepExisting)
        #expect(existing.directory == imported.directory)
        #expect(existing.reusedExisting)
        let another = try await resumed.inspect(fixture.source)
        let copy = try await resumed.apply(another.token, destination: .copy)
        #expect(copy.directory != imported.directory)
        let notes = NotesWorkspaceStore(repository: NotesWorkspaceRepository(root: copy.directory, recoveryRoot: base))
        let reopened = try await notes.load(createIfMissing: false)
        #expect(reopened.id != UUID(uuidString: workspaceID))
        #expect(reopened.notes[firstID]?.title == "交接笔记")
    }

    @Test func rejectsUnsupportedIndicesAndDiscardsUnconfirmedStages() async throws {
        let fixture = try makeSource()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let base = fixture.root.appendingPathComponent("MacTools Notes")
        let store = NotesWorkspaceImportStore(base: base) { _ in true }
        let selected = try await store.inspect(fixture.source)
        await store.discard()
        await #expect(throws: NotesWorkspaceImportStore.Failure.invalidPreview) {
            try await store.apply(selected.token, destination: .importWorkspace)
        }
        let destination = base.appendingPathComponent("Imported Workspaces/\(workspaceID)")
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        try Data(#"{"version":2}"#.utf8).write(to: fixture.source.appendingPathComponent("workspace.json"))
        await #expect(throws: NotesWorkspaceImportStore.Failure.incompatibleVersion(2)) { try await store.inspect(fixture.source) }
    }

    @Test func mergingDuplicatesMakesANewWorkspaceWithBothSetsOfNotesAndPreservesLocalDuplicates() async throws {
        let fixture = try makeSource()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let base = fixture.root.appendingPathComponent("MacTools Notes")
        let store = NotesWorkspaceImportStore(base: base) { !$0.isEmpty }
        let original = try await store.inspect(fixture.source)
        let saved = try await store.apply(original.token, destination: .importWorkspace)
        let addedID = "2dd5b767-5b57-4a80-a2bd-983fe117785f"
        let revision = try #require(JSONSerialization.jsonObject(with: fixture.index) as? [String: Any])
        var catalog = revision
        var notes = try #require(catalog["notes"] as? [String: [String: Any]])
        notes[firstID]?["title"] = "来源改名"
        notes[addedID] = ["title": "追加便签", "group": groupID]
        catalog["notes"] = notes
        try JSONSerialization.data(withJSONObject: catalog).write(to: fixture.source.appendingPathComponent("workspace.json"))
        try Data("追加".utf8).write(to: fixture.source.appendingPathComponent("notes/\(addedID).md"))

        let duplicate = try await store.inspect(fixture.source)
        let merge = try await store.previewMerge(duplicate.token)
        #expect(merge.addedNotes == 1)
        #expect(merge.duplicateNotes == 2)
        #expect(merge.noteCount == 3)
        let result = try await store.applyMerge(merge.token)
        #expect(result.directory != saved.directory)
        let merged = NotesWorkspaceStore(repository: NotesWorkspaceRepository(root: result.directory, recoveryRoot: base))
        let reopened = try await merged.load(createIfMissing: false)
        #expect(reopened.notes[firstID]?.title == "交接笔记")
        #expect(reopened.notes[addedID]?.title == "追加便签")
        #expect(!FileManager.default.fileExists(atPath: saved.directory.appendingPathComponent("notes/\(addedID).md").path))
        #expect(try Data(contentsOf: result.directory.appendingPathComponent("notes/\(addedID).md")) == Data("追加".utf8))
    }

    @Test func sameNamedDifferentImagesBlockMergingAndStillAllowSeparateCopies() async throws {
        let fixture = try makeSource()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let base = fixture.root.appendingPathComponent("MacTools Notes")
        let store = NotesWorkspaceImportStore(base: base) { !$0.isEmpty }
        let original = try await store.inspect(fixture.source)
        let saved = try await store.apply(original.token, destination: .importWorkspace)
        let changed = Data([0x89, 0x50, 0x00, 0x01])
        try changed.write(to: fixture.source.appendingPathComponent("assets/ok.png"))
        let duplicate = try await store.inspect(fixture.source)

        await #expect(throws: NotesWorkspaceImportStore.Failure.conflictingAssets) {
            try await store.previewMerge(duplicate.token)
        }
        let newCopy = try await store.apply(duplicate.token, destination: .copy)
        #expect(try Data(contentsOf: newCopy.directory.appendingPathComponent("assets/ok.png")) == changed)
        #expect(try Data(contentsOf: saved.directory.appendingPathComponent("assets/ok.png")) == fixture.image)
    }

    @Test func looseMarkdownPreservesBytesAndRecognizesTheSameSelectionAfterReordering() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let first = root.appendingPathComponent("草稿.md")
        let second = root.appendingPathComponent("作业.md")
        let linked = root.appendingPathComponent("链接.md")
        let bytes = Data("# Markdown\r\n![缺图](../assets/missing.png)\r\n".utf8)
        try bytes.write(to: first)
        try Data("次要".utf8).write(to: second)
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: first)
        let store = NotesWorkspaceImportStore(base: root.appendingPathComponent("App")) { _ in false }

        let preview = try await store.inspectMarkdownDirectory(root, fingerprint: Self.fixtureFingerprint)
        #expect(preview.noteCount == 2)
        #expect(preview.skippedNotes == 1)
        #expect(preview.missingImages == 1)
        let saved = try await store.apply(preview.token, destination: .importWorkspace)
        let notes = NotesWorkspaceStore(repository: NotesWorkspaceRepository(root: saved.directory, recoveryRoot: root))
        let workspace = try await notes.load(createIfMissing: false)
        let entry = try #require(workspace.entries.first { $0.metadata.title == "草稿" })
        #expect(try await notes.open(entry.id, in: workspace.id).contents == bytes)
        let repeated = try await store.inspectMarkdown([second, first], fingerprint: Self.fixtureFingerprint)
        #expect(repeated.hasDuplicate)
    }

    @Test func chosenLegacyDraftsMatchBothIdentitiesAndStaySeparateFromTheCurrentBody() async throws {
        let fixture = try makeSource()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let base = fixture.root.appendingPathComponent("MacTools Notes")
        let recovery = fixture.root.appendingPathComponent("Legacy Recovery")
        try FileManager.default.createDirectory(at: recovery, withIntermediateDirectories: false)
        let draft = Data("恢复草稿\r\n".utf8)
        try draft.write(to: recovery.appendingPathComponent("\(workspaceID)-\(firstID).md"))
        try Data("已回收".utf8).write(to: recovery.appendingPathComponent("\(workspaceID)-\(trashID).md"))
        try Data("无关".utf8).write(to: recovery.appendingPathComponent("\(UUID().uuidString)-\(firstID).md"))
        let store = NotesWorkspaceImportStore(base: base) { !$0.isEmpty }
        let workspace = try await store.inspect(fixture.source)
        let report = try await store.inspectRecovery(workspace.token, from: recovery)
        #expect(report.differentDrafts == 1)
        #expect(report.identicalDrafts == 1)
        #expect(report.skippedFiles == 1)

        let copied = try await store.apply(workspace.token, destination: .copy)
        let notes = NotesWorkspaceStore(repository: NotesWorkspaceRepository(root: copied.directory,
                                                                               recoveryRoot: base.appendingPathComponent("Recovery")))
        let catalog = try await notes.load(createIfMissing: false)
        let noteID = try #require(UUID(uuidString: firstID))
        let reopened = try await notes.open(noteID, in: catalog.id)
        let comparison = try #require(try await notes.recoveryComparison(for: reopened))
        #expect(comparison.stored == String(decoding: fixture.body, as: UTF8.self))
        #expect(comparison.draft == String(decoding: draft, as: UTF8.self))
        #expect(try Data(contentsOf: comparison.location) == draft)
    }

    @Test func rememberedPapersLoadOnlyOnRequestAndRespectCurrentWindowCapacity() async throws {
        let fixture = try makeSource()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let base = fixture.root.appendingPathComponent("MacTools Notes")
        let migration = NotesWorkspaceImportStore(base: base) { !$0.isEmpty }
        let preview = try await migration.inspect(fixture.source)
        let saved = try await migration.apply(preview.token, destination: .importWorkspace)
        let store = NotesWorkspaceStore(repository: NotesWorkspaceRepository(root: saved.directory, recoveryRoot: base))
        let workspace = try await store.load(createIfMissing: false)
        let openID = try #require(UUID(uuidString: firstID))
        let limited = try await store.rememberedPapers(in: workspace.id, excluding: [], limit: 0)
        #expect(limited.documents.isEmpty)
        #expect(limited.deferredCount == 1)
        let opened = try await store.rememberedPapers(in: workspace.id, excluding: [], limit: 12)
        #expect(opened.documents.map(\.id) == [openID])
        #expect(opened.documents.first?.contents == fixture.body)
        let repeated = try await store.rememberedPapers(in: workspace.id, excluding: [openID], limit: 11)
        #expect(repeated.documents.isEmpty)
        #expect(repeated.deferredCount == 0)
    }

    @Test func undoArchivesManagedCopiesAcrossRestartsAndProtectsTheSelectedWorkspace() async throws {
        let fixture = try makeSource()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let base = fixture.root.appendingPathComponent("MacTools Notes")
        let migration = NotesWorkspaceImportStore(base: base) { !$0.isEmpty }
        let proposal = try await migration.inspect(fixture.source)
        let receipt = try await migration.apply(proposal.token, destination: .importWorkspace)
        let resumed = NotesWorkspaceImportStore(base: base) { !$0.isEmpty }
        let last = try #require(try await resumed.recentCopy())
        #expect(last.id == receipt.id)
        let workspaces = NotesWorkspaces(base: base)
        _ = try await workspaces.choose(.existing(receipt.directory, bookmark: nil))
        await #expect(throws: NotesWorkspaceImportStore.Failure.activeWorkspace) { try await resumed.undoCopy(last.id) }

        _ = try await workspaces.choose(.builtIn)
        let archived = try await resumed.undoCopy(last.id)
        #expect(try await resumed.recentCopy() == nil)
        #expect(!FileManager.default.fileExists(atPath: receipt.directory.path))
        #expect(try Data(contentsOf: archived.appendingPathComponent("notes/\(firstID).md")) == fixture.body)
        let again = try await resumed.inspect(fixture.source)
        #expect(!again.hasDuplicate)
        let reimported = try await resumed.apply(again.token, destination: .importWorkspace)
        let secondArchive = try await resumed.undoCopy(reimported.id)
        #expect(secondArchive != archived)
        #expect(try Data(contentsOf: fixture.source.appendingPathComponent("workspace.json")) == fixture.index)
    }

    private static func fixtureFingerprint(_ bytes: Data) -> String {
        let value = String(decoding: bytes, as: UTF8.self)
        if value.hasPrefix("mac-tools-markdown-v1:") { return String(repeating: "1", count: 64) }
        return String(repeating: value.contains("草稿") ? "2" : "3", count: 64)
    }

    private func makeSource() throws -> (root: URL, source: URL, index: Data, body: Data, image: Data) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("PA-Notes-Fixture")
        for child in ["notes", "assets", ".recovery"] {
            try FileManager.default.createDirectory(at: source.appendingPathComponent(child), withIntermediateDirectories: true)
        }
        let index = try JSONSerialization.data(withJSONObject: [
            "version": 1, "id": workspaceID, "name": "迁移示例", "groups": [groupID: "交接"],
            "notes": [
                firstID: ["title": "交接笔记", "group": groupID, "open": true, "pinned": true,
                          "paper": "rose", "image_sizes": ["attached": "compact"]],
                trashID: ["title": "待恢复", "trashed": true],
                linkedID: ["title": "拒绝外部链接"],
            ],
        ])
        let body = Data("# 交接\r\n![有效](../assets/ok.png)\r\n![缺图](../assets/missing.png)\r\n![不安全](../../private.png)\r\n".utf8)
        let image = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jR1sAAAAASUVORK5CYII="))
        try index.write(to: source.appendingPathComponent("workspace.json"))
        try body.write(to: source.appendingPathComponent("notes/\(firstID).md"))
        try Data("已回收".utf8).write(to: source.appendingPathComponent("notes/\(trashID).md"))
        try image.write(to: source.appendingPathComponent("assets/ok.png"))
        try index.write(to: source.appendingPathComponent(".recovery/workspace.json"))
        try Data("旧正文".utf8).write(to: source.appendingPathComponent(".recovery/\(firstID).previous.md"))
        let outside = root.appendingPathComponent("outside.md")
        try Data("outside".utf8).write(to: outside)
        let files = FileManager.default
        try files.createSymbolicLink(at: source.appendingPathComponent("notes/\(linkedID).md"), withDestinationURL: outside)
        try files.createSymbolicLink(at: source.appendingPathComponent("assets/link.png"), withDestinationURL: outside)
        return (root, source, index, body, image)
    }
}
