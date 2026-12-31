import Foundation
import MacToolsCore
import Testing

struct ScrollMigrationPreviewTests {
    @Test func preservesRelativeReversalAcrossBothSystemDirectionsAndIndependentAxes() throws {
        let preview = try preview([
            "ReverseX": true, "ReverseY": false, "ReverseMouse": true, "ReverseTrackpad": false,
            "DiscreteScrollStepSize": 27, "InvertScrollingOn": true,
        ])
        let rules = try #require(preview.legacy)

        #expect(rules.mouseHorizontal.reverses(systemIsNatural: true))
        #expect(rules.mouseHorizontal.reverses(systemIsNatural: false))
        #expect(rules.mouseVertical == .system)
        #expect(rules.trackpadHorizontal == .system)
        #expect(rules.trackpadVertical == .system)
        #expect(rules.step == DiscreteScrollStep(enabled: true, lines: 27, verticalOnly: true))
        #expect(preview.previouslyEnabled == true)
    }

    @Test func usesLegacyDefaultsAndKeepsDisabledAndClampedStepsDistinct() throws {
        let disabled = try preview(["DiscreteScrollStepSize": 0])
        let rules = try #require(disabled.legacy)
        #expect(rules.mouseVertical == .reversed)
        #expect(rules.trackpadVertical == .reversed)
        #expect(rules.mouseHorizontal == .system)
        #expect(rules.step == DiscreteScrollStep(enabled: false, lines: 3, verticalOnly: true))
        #expect(disabled.issues.isEmpty)

        let adjusted = try preview(["DiscreteScrollStepSize": 80, "ReverseY": "yes"])
        #expect(adjusted.legacy?.step.lines == 30)
        #expect(Set(adjusted.issues) == [.unsupportedValues, .adjustedStep])
    }

    @Test func installsDistinctDeviceAndApplicationVariantsWithoutStoringSerialsOrSightingStatistics() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = SettingsRepository(file: root.appendingPathComponent("settings.json"))
        let store = ScrollMigrationStore(settings: repository, journalDirectory: root.appendingPathComponent("Migrations"))
        let serialDigest = String(repeating: "3", count: 64)
        let export: [String: Any] = ["Sources": [
            "device|USB|101|203|sn:test%23serial#discrete": [
                "Kind": 0, "Category": 1, "Continuous": false, "VerticalMode": 2, "HorizontalMatchesVertical": true,
                "StepSizeEnabled": true, "StepSize": 38, "CustomName": "Fixture mouse", "ScrollTotal": 12_345,
            ],
            "device|USB|101|203|sn:test%23serial#continuous": [
                "Kind": 0, "Category": 1, "Continuous": true, "VerticalMode": 1, "HorizontalMode": 0,
            ],
            "app|org.example.fixture#continuous": [
                "Kind": 3, "Category": 2, "Continuous": true, "VerticalMode": 3, "HorizontalMatchesVertical": false,
            ],
        ], "InvertScrollingOn": true]
        let bytes = try PropertyListSerialization.data(fromPropertyList: export, format: .xml, options: 0)
        let preview = try ScrollMigrationPreview.inspect(bytes) { $0 == "test#serial" ? serialDigest : nil }
        let sources = try #require(preview.sources)
        #expect(sources.rowCount == 3)
        #expect(sources.deviceCount == 1)
        #expect(sources.applicationCount == 1)
        #expect(preview.issues == [.adjustedStep])

        let proposal = try await store.propose(preview, id: String(repeating: "b", count: 64))
        _ = try await store.apply(proposal)
        let saved = try #require(repository.read().verticalScroll)
        let key = try #require(ScrollDeviceIdentity.key(kind: .mouse, transport: "USB", vendorID: 101, productID: 203,
                                                       serialDigest: serialDigest, productName: nil))
        let device = try #require(saved.deviceVariants?[key])
        #expect(device[false]?.vertical == .traditional)
        #expect(device[false]?.horizontal == .followVertical)
        #expect(device[false]?.step?.lines == 30)
        #expect(device[false]?.alias == "Fixture mouse")
        #expect(device[true]?.vertical == .natural)
        #expect(device[true]?.horizontal == .system)
        #expect(device[true]?.step == nil)
        #expect(saved.applicationVariants?["org.example.fixture"]?[true]?.horizontal == .system)
        #expect(saved.applicationVariants?["org.example.fixture"]?[false] == nil)
        #expect(!saved.enabled)
        let encoded = String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
        #expect(!encoded.contains("test#serial"))
        #expect(!encoded.contains("12345"))
    }

    @Test func ambiguousAndUnverifiableSourcesLeaveActiveRulesUntouched() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = SettingsRepository(file: root.appendingPathComponent("settings.json"))
        try repository.save(SavedSettings(verticalScroll: VerticalScrollSettings(enabled: true)))
        let store = ScrollMigrationStore(settings: repository, journalDirectory: root.appendingPathComponent("Migrations"))
        let preview = try preview(["Sources": [
            "device|USB|101|203#discrete": ["Kind": 0, "Category": 1, "VerticalMode": 3],
            "device|usb|101|203#discrete": ["Kind": 0, "Category": 1, "VerticalMode": 0],
            "app|/foreign/processor#discrete": ["Kind": 3, "Category": 2, "VerticalMode": 3],
            "remote|USB|101|203#discrete": ["Kind": 1, "Category": 1, "VerticalMode": 3],
        ]])

        #expect(Set(preview.issues) == [.duplicatedSource, .unidentifiedSource])
        #expect(preview.sources?.deviceCount == 0)
        #expect(preview.sources?.applicationCount == 0)
        let proposal = try await store.propose(preview, id: String(repeating: "c", count: 64))
        #expect(!proposal.hasChanges)
        #expect(try repository.read().verticalScroll?.enabled == true)
    }

    @Test func importSharesTheSourceLimitAndKeepsRoomForExistingIdentities() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = SettingsRepository(file: root.appendingPathComponent("settings.json"))
        let store = ScrollMigrationStore(settings: repository, journalDirectory: root.appendingPathComponent("Migrations"))
        let values = (0..<16).map { ("org.example.app\($0)", ScrollApplicationRule(vertical: .reversed)) }
        let existing = VerticalScrollSettings(applications: Dictionary(uniqueKeysWithValues: values))
        try repository.save(SavedSettings(verticalScroll: existing))
        let row = ["Kind": 3, "Category": 2, "VerticalMode": 0]
        let preview = try preview(["Sources": ["app|org.example.app0#discrete": row, "app|org.example.new#discrete": row]])
        let sources = try #require(preview.sources)
        #expect(sources.installableCount(in: existing) == 1)

        let proposal = try await store.propose(preview, id: String(repeating: "d", count: 64))
        var proposed = try #require(proposal.after.value)
        #expect(proposed.applicationVariants?["org.example.app0"]?.discrete?.vertical == .system)
        #expect(proposed.applicationVariants?["org.example.new"] == nil)
        #expect(proposed.applications == existing.applications)
        let inserted = proposed.setApplicationRule(ScrollApplicationRule(vertical: .reversed), for: "org.example.new")
        #expect(!inserted)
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
