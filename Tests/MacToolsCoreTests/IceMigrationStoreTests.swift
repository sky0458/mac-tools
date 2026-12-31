import Foundation
import MacToolsCore
import Testing

struct IceMigrationStoreTests {
    private let id = String(repeating: "a", count: 64)

    @Test func importsOnceAndUndoesAfterRestartWithoutRevertingUnrelatedSettings() async throws {
        let setup = location()
        defer { try? FileManager.default.removeItem(at: setup.root) }
        let initial = SavedSettings(menuBarEnabled: true, menuBarCollapseDelay: 6)
        try setup.settings.save(initial)
        let store = IceMigrationStore(settings: setup.settings, journalDirectory: setup.journal)
        let preview = try plan()
        let proposal = try await store.propose(preview, id: id)
        #expect(proposal.before.delay == 6)
        #expect(proposal.after.delay == 19)
        #expect(try setup.settings.read() == initial)

        #expect(try await store.apply(proposal).outcome == .applied)
        #expect(try await store.apply(proposal).outcome == .alreadyApplied)
        let migrated = try setup.settings.read()
        #expect(migrated.menuBarAutoCollapse == false)
        #expect(migrated.menuBarCollapseDelay == 19)
        let binding = Shortcut(keyCode: 103, keyLabel: "F11", modifiers: [.control])
        #expect(try ShortcutPreferences(repository: setup.settings).chosen(for: .menuBarHidden) == binding)
        #expect(migrated.menuBarEnabled)
        let notes = Shortcut(keyCode: 122, keyLabel: "F1", modifiers: [.control, .shift])
        try ShortcutPreferences(repository: setup.settings).set(notes, for: .notes)

        let resumed = IceMigrationStore(settings: setup.settings, journalDirectory: setup.journal)
        let last = try #require(try await resumed.latestUndo())
        #expect(last.batchID == id)
        let undo = try await resumed.proposeUndo(last.batchID)
        #expect(try await resumed.undo(undo).outcome == .undone)
        let restored = try setup.settings.read()
        #expect(restored.menuBarCollapseDelay == initial.menuBarCollapseDelay)
        #expect(restored.menuBarAutoCollapse == initial.menuBarAutoCollapse)
        #expect(restored.menuBarShortcuts == nil)
        #expect(restored.notesShortcut == .assigned(notes))
        #expect(try await resumed.latestUndo() == nil)
    }

    @Test func recoversACommitWhoseFinalJournalWriteWasInterrupted() async throws {
        let setup = location()
        defer { try? FileManager.default.removeItem(at: setup.root) }
        try setup.settings.save(SavedSettings(menuBarCollapseDelay: 8))
        let store = IceMigrationStore(settings: setup.settings, journalDirectory: setup.journal)
        let preview = try plan()
        let proposal = try await store.propose(preview, id: id)
        _ = try await store.apply(proposal, at: Date(timeIntervalSince1970: 1_750_000_000))
        let file = setup.journal.appendingPathComponent("ice-\(id).json")
        let stored = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
        var record = try #require(stored as? [String: Any])
        record["phase"] = "prepared"
        try JSONSerialization.data(withJSONObject: record).write(to: file, options: .atomic)

        let resumed = IceMigrationStore(settings: setup.settings, journalDirectory: setup.journal)
        let existing = try await resumed.propose(preview, id: id)
        #expect(existing.alreadyApplied)
        let history = try #require(try await resumed.latestUndo())
        #expect(history.date == Date(timeIntervalSince1970: 1_750_000_000))
        #expect(try await resumed.proposeUndo(id).after.delay == 8)
    }

    @Test func rejectsAStaleProposalAndDoesNotOverwriteANewerMenuBarEditDuringUndo() async throws {
        let setup = location()
        defer { try? FileManager.default.removeItem(at: setup.root) }
        let store = IceMigrationStore(settings: setup.settings, journalDirectory: setup.journal)
        let preview = try plan()
        let stale = try await store.propose(preview, id: id)
        try setup.settings.update { $0.menuBarCollapseDelay = 9 }
        await #expect(throws: IceMigrationStore.Failure.stateChanged) { try await store.apply(stale) }
        #expect(try setup.settings.read().menuBarCollapseDelay == 9)

        let fresh = try await store.propose(preview, id: id)
        _ = try await store.apply(fresh)
        let undo = try await store.proposeUndo(id)
        try setup.settings.update { $0.menuBarCollapseDelay = 23 }
        await #expect(throws: IceMigrationStore.Failure.stateChanged) { try await store.undo(undo) }
        #expect(try setup.settings.read().menuBarCollapseDelay == 23)
    }

    @Test func refusesToReplaceSettingsWhenItCannotStageARecoveryRecord() async throws {
        let setup = location()
        defer { try? FileManager.default.removeItem(at: setup.root) }
        let initial = SavedSettings(menuBarCollapseDelay: 8)
        try setup.settings.save(initial)
        let preview = try plan()
        let store = IceMigrationStore(settings: setup.settings, journalDirectory: setup.journal)
        let proposal = try await store.propose(preview, id: id)
        try Data("occupied".utf8).write(to: setup.journal)

        await #expect(throws: IceMigrationStore.Failure.invalidBatch) { try await store.apply(proposal) }
        #expect(try setup.settings.read() == initial)
    }

    @Test func rejectsALinkInPlaceOfTheMigrationDirectory() async throws {
        let setup = location()
        defer { try? FileManager.default.removeItem(at: setup.root) }
        try setup.settings.save(SavedSettings(menuBarCollapseDelay: 8))
        let other = setup.root.appendingPathComponent("Other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: setup.journal, withDestinationURL: other)
        let store = IceMigrationStore(settings: setup.settings, journalDirectory: setup.journal)
        let preview = try plan()

        await #expect(throws: IceMigrationStore.Failure.invalidBatch) { try await store.propose(preview, id: id) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: other.path).isEmpty)
    }

    private func plan() throws -> IceMigrationPreview {
        let data = try PropertyListSerialization.data(fromPropertyList: [
            "AutoRehide": false, "RehideInterval": 19,
            "Hotkeys": ["ToggleHiddenSection": Data("[103,1]".utf8)],
        ], format: .binary, options: 0)
        return try IceMigrationPreview.inspect(data)
    }

    private func location() -> (root: URL, settings: SettingsRepository, journal: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (root, SettingsRepository(file: root.appendingPathComponent("settings.json")),
                root.appendingPathComponent("Migrations", isDirectory: true))
    }
}
