import Foundation
import KeyboardMappingRules
import MacToolsCore
import Testing

struct KeySwitchMigrationPreviewTests {
    private let apple = "00000000-0000-4000-8000-000000000001"
    private let custom = "9B883A1A-5507-4312-809D-F203B0B1A05C"
    private let external = "701BAD34-2E96-44DF-A574-08A033F395B1"

    @Test func readsIndependentOldSidesAndLegacyShortcutIndices() throws {
        let input = try plist(["left": false, "right": true, "hotkeyIndex": 1])
        let preview = try KeySwitchMigrationPreview.physicalPreferences(input)
        #expect(preview.version == .physicalV1)
        #expect(preview.sides == MappingSides(left: false, right: true))
        #expect(preview.toggle == .assigned(Shortcut(keyCode: 103, keyLabel: "F11", modifiers: [.control, .shift])))
        #expect(preview.restore == nil)

        let disabled = try KeySwitchMigrationPreview.physicalPreferences(plist(["hotkeyIndex": -1]))
        #expect(disabled.toggle == .disabled)
        #expect(disabled.sides == MappingSides(left: true, right: true))
        let unknown = try KeySwitchMigrationPreview.physicalPreferences(plist(["hotkeyIndex": "F12"]))
        #expect(unknown.toggle == nil)
        #expect(unknown.issues == [.unsupportedShortcut])
    }

    @Test func configuredProfilesRetainSupportedPairsAndArchiveAdvancedRulesSeparately() throws {
        let configuration = try json(targetProfile: apple)
        let preview = try KeySwitchMigrationPreview.physicalConfiguration(configuration, hasRecovery: true)
        #expect(preview.version == .physicalV2)
        #expect(preview.sides == MappingSides(left: false, right: true))
        #expect(preview.legacyDeviceCount == 1)
        #expect(preview.hasLegacyRecovery)
        #expect(preview.issues == [.advancedProfiles])
        #expect(preview.profiles.map(\.name) == ["Apple", "Fixture Caps"])
        #expect(preview.profiles.last?.supportedSides == nil)
        #expect(preview.restore == .assigned(Shortcut(keyCode: 103, keyLabel: "F11", modifiers: [.control, .shift])))

        let advanced = try KeySwitchMigrationPreview.physicalConfiguration(json(targetProfile: custom))
        #expect(advanced.sides == nil)
        #expect(advanced.profiles == preview.profiles)
    }

    @Test func protectsAgainstInvalidBindingsAndPreservesExistingKeysWhenTheSourceDuplicatesThem() throws {
        let invalid = try json(targetProfile: "B00A5196-14EF-45B3-B01C-837E2EB8C244")
        #expect(throws: KeySwitchMigrationPreview.Failure.invalidConfiguration) {
            try KeySwitchMigrationPreview.physicalConfiguration(invalid)
        }
        let duplicate = try KeySwitchMigrationPreview.physicalConfiguration(json(targetProfile: apple, toggleKey: 103))
        #expect(duplicate.issues.contains(.duplicateShortcuts))
        #expect(duplicate.toggle == nil)
        #expect(duplicate.restore == nil)
    }

    @Test func restoresPreviousSettingsAfterAnImportWithoutCopyingDeviceBindingsOrActivationFlags() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = SettingsRepository(file: root.appendingPathComponent("settings.json"))
        let start = KeyboardPreferences(shortcutTarget: .remote)
        try repository.save(SavedSettings(menuBarEnabled: true, keyboard: start))
        let journal = root.appendingPathComponent("Migrations")
        let store = KeySwitchMigrationStore(settings: repository, journalDirectory: journal)
        let preview = try KeySwitchMigrationPreview.physicalConfiguration(json(targetProfile: apple), hasRecovery: true)
        let id = String(repeating: "8", count: 64)
        let proposal = try await store.propose(preview, id: id)

        #expect(try repository.read().keyboard == start)
        #expect(try await store.apply(proposal).outcome == .applied)
        #expect(try await store.apply(proposal).outcome == .alreadyApplied)
        let result = try repository.read()
        #expect(result.keyboard == KeyboardPreferences(shortcutTarget: .local, swapLeft: false, swapRight: true,
                                                       requiresLegacyRecovery: true))
        #expect(result.legacyKeyboardProfiles?.count == 2)
        let wire = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        #expect(!wire.contains("test-serial"))
        #expect(!wire.contains("autoReconnect"))
        #expect(!wire.contains("lastActive"))

        try repository.update { $0.menuBarEnabled = false }
        let resumed = KeySwitchMigrationStore(settings: repository, journalDirectory: journal)
        let undo = try await resumed.proposeUndo(id)
        #expect(try await resumed.undo(undo).outcome == .undone)
        #expect(try repository.read() == SavedSettings(menuBarEnabled: false, keyboard: start))
    }

    @Test func remoteSwitchesAreReadFromTheirNamespaceWithExplicitDisabledShortcut() throws {
        let data = try plist([
            "remote.mapping.v1": Data(#"{"control":"control","option":"command","command":"option"}"#.utf8),
            "remote.tap.position.v3": "sessionHead", "remote.replay.v3": false,
            "remote.shortcut.v1": Data(#"{"code":111,"control":true}"#.utf8), "remote.shortcut.disabled": true,
            "left": false, "right": false, "hotkeyIndex": 1, "enabled": true,
        ])
        let preview = try KeySwitchMigrationPreview.remotePreferences(data)
        #expect(preview.version == .remoteV2)
        #expect(preview.remote?.supportsMapping == true)
        #expect(preview.remote?.position == .sessionHead)
        #expect(preview.remote?.replay == false)
        #expect(preview.toggle == .disabled)
        #expect(preview.sides == nil)
        #expect(Set(preview.issues) == [.remotePosition, .remoteReplay])
    }

    @Test func unsupportedRemoteMappingsKeepTheirControlShortcutOutOfTheProposal() throws {
        let data = try plist([
            "remote.mapping.v1": Data(#"{"control":"command","option":"option","command":"control"}"#.utf8),
            "remote.shortcut.v1": Data(#"{"code":111,"control":true}"#.utf8),
        ])
        let preview = try KeySwitchMigrationPreview.remotePreferences(data)
        #expect(preview.remote?.supportsMapping == false)
        #expect(preview.toggle == nil)
        #expect(Set(preview.issues) == [.remoteMapping, .unsupportedShortcut])
    }

    @Test func compatibleRemoteImportUpdatesTheShortcutTargetAndRetainsLocalRulesUntilUndone() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = SettingsRepository(file: root.appendingPathComponent("settings.json"))
        let original = KeyboardPreferences(swapLeft: false, swapRight: true, requiresLegacyRecovery: true)
        let restore = Shortcut(keyCode: 103, keyLabel: "F11", modifiers: [.control, .shift])
        let initial = SavedSettings(keyboard: original, keyboardShortcuts: [ShortcutAction.keyboardRestore.rawValue: .assigned(restore)])
        try repository.save(initial)
        let store = KeySwitchMigrationStore(settings: repository, journalDirectory: root.appendingPathComponent("Migrations"))
        let data = try plist(["remote.shortcut.v1": Data(#"{"code":111,"control":true}"#.utf8)])
        let preview = try KeySwitchMigrationPreview.remotePreferences(data)
        let id = String(repeating: "e", count: 64)
        let proposal = try await store.propose(preview, id: id)

        #expect(try await store.apply(proposal).outcome == .applied)
        let saved = try repository.read()
        #expect(saved.keyboard == KeyboardPreferences(shortcutTarget: .remote, swapLeft: false, swapRight: true,
                                                      requiresLegacyRecovery: true))
        let shortcuts = ShortcutPreferences(repository: repository)
        #expect(try shortcuts.chosen(for: .keyboardToggle) == Shortcut(keyCode: 111, keyLabel: "F12", modifiers: [.control, .shift]))
        #expect(try shortcuts.chosen(for: .keyboardRestore) == restore)
        let undo = try await store.proposeUndo(id)
        #expect(try await store.undo(undo).outcome == .undone)
        #expect(try repository.read() == initial)
    }

    private func plist(_ source: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: source, format: .xml, options: 0)
    }

    private func json(targetProfile: String, toggleKey: Int = 111) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "version": 2,
            "profiles": [
                ["id": apple, "name": "Apple", "rules": [
                    ["HIDKeyboardModifierMappingSrc": MappingTransaction.rightOption,
                     "HIDKeyboardModifierMappingDst": MappingTransaction.rightCommand],
                    ["HIDKeyboardModifierMappingSrc": MappingTransaction.rightCommand,
                     "HIDKeyboardModifierMappingDst": MappingTransaction.rightOption],
                ]],
                ["id": custom, "name": "Fixture Caps", "rules": [
                    ["HIDKeyboardModifierMappingSrc": 0x700000039, "HIDKeyboardModifierMappingDst": 0x700000029],
                ]],
            ],
            "devices": [["id": external, "profileID": targetProfile, "identity": ["serial": "test-serial"],
                         "autoReconnect": true, "lastActive": true]],
            "target": external,
            "toggleShortcut": ["code": toggleKey, "modifiers": 4608, "label": "test"],
            "restoreShortcut": ["code": 103, "modifiers": 4608, "label": "test"],
            "restoreOnLaunch": true,
        ])
    }
}
