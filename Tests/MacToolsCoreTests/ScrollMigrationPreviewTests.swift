import Foundation
import MacToolsCore
import Testing

struct ScrollMigrationPreviewTests {
    @Test func preservesRelativeReversalAcrossBothSystemDirectionsAndIndependentAxes() throws {
        let preview = try preview([
            "ReverseX": true, "ReverseY": false, "ReverseMouse": true, "ReverseTrackpad": false,
            "DiscreteScrollStepSize": 27, "InvertScrollingOn": true,
        ])

        #expect(preview.legacy.mouseHorizontal.reverses(systemIsNatural: true))
        #expect(preview.legacy.mouseHorizontal.reverses(systemIsNatural: false))
        #expect(preview.legacy.mouseVertical == .system)
        #expect(preview.legacy.trackpadHorizontal == .system)
        #expect(preview.legacy.trackpadVertical == .system)
        #expect(preview.legacy.step == DiscreteScrollStep(enabled: true, lines: 27, verticalOnly: true))
        #expect(preview.previouslyEnabled == true)
    }

    @Test func usesLegacyDefaultsAndKeepsDisabledAndClampedStepsDistinct() throws {
        let disabled = try preview(["DiscreteScrollStepSize": 0])
        #expect(disabled.legacy.mouseVertical == .reversed)
        #expect(disabled.legacy.trackpadVertical == .reversed)
        #expect(disabled.legacy.mouseHorizontal == .system)
        #expect(disabled.legacy.step == DiscreteScrollStep(enabled: false, lines: 3, verticalOnly: true))
        #expect(disabled.issues.isEmpty)

        let adjusted = try preview(["DiscreteScrollStepSize": 80, "ReverseY": "yes"])
        #expect(adjusted.legacy.step.lines == 30)
        #expect(Set(adjusted.issues) == [.unsupportedValues, .adjustedStep])
    }

    @Test func rejectsUnrelatedOrMalformedPreferenceCopies() throws {
        #expect(throws: ScrollMigrationPreview.Failure.unsupportedPreferences) { try preview(["AppleLocale": "en_US"]) }
        #expect(throws: ScrollMigrationPreview.Failure.invalidPreferences) {
            try ScrollMigrationPreview.inspect(Data("broken".utf8))
        }
    }

    @Test func importMakesRulesAvailableWithTheTapOffAndSupportsScopedUndo() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = SettingsRepository(file: root.appendingPathComponent("settings.json"))
        let journal = root.appendingPathComponent("Migrations")
        let appRule = ScrollApplicationRule(vertical: .reversed)
        let original = VerticalScrollSettings(enabled: true, applications: ["org.example.fixture": appRule])
        try repository.save(SavedSettings(menuBarEnabled: true, verticalScroll: original))
        let store = ScrollMigrationStore(settings: repository, journalDirectory: journal)
        let id = String(repeating: "2", count: 64)
        let proposal = try await store.propose(try preview(["ReverseX": true, "InvertScrollingOn": true]), id: id)

        #expect(try repository.read().verticalScroll == original)
        #expect(try await store.apply(proposal).outcome == .applied)
        #expect(try await store.apply(proposal).outcome == .alreadyApplied)
        let migrated = try #require(repository.read().verticalScroll)
        #expect(!migrated.enabled)
        #expect(migrated.mouseHorizontal == .reversed)
        #expect(migrated.applications == original.applications)

        try repository.update { $0.menuBarEnabled = false }
        let restored = ScrollMigrationStore(settings: repository, journalDirectory: journal)
        let batch = try #require(try await restored.latestUndo())
        let undo = try await restored.proposeUndo(batch.batchID)
        #expect(try await restored.undo(undo).outcome == .undone)
        #expect(try repository.read() == SavedSettings(menuBarEnabled: false, verticalScroll: original))
    }

    private func preview(_ fields: [String: Any]) throws -> ScrollMigrationPreview {
        let bytes = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
        return try ScrollMigrationPreview.inspect(bytes)
    }
}
