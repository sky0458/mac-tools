import Foundation
import MacToolsCore
import Testing

struct SettingsRepositoryTests {
    @Test func persistsChosenIntentAcrossInstances() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("settings.json")
        #expect(try SettingsRepository(file: file).read() == SavedSettings())
        try SettingsRepository(file: file).save(SavedSettings(menuBarEnabled: true))
        #expect(try SettingsRepository(file: file).read().menuBarEnabled)
    }

    @Test func preservesMalformedSettingsForRecovery() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let invalid = Data("{".utf8)
        try invalid.write(to: file)
        #expect(throws: DecodingError.self) { try SettingsRepository(file: file).read() }
        #expect(try Data(contentsOf: file) == invalid)
    }

    @Test func updatesShortcutWithoutChangingMenuBarIntent() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        // A file stored by the host before shortcut support had no shortcut field.
        try Data("{\"menuBarEnabled\":true}".utf8).write(to: file)
        let repository = SettingsRepository(file: file)
        let shortcut = Shortcut(keyCode: 43, keyLabel: ",", modifiers: [.control, .option])
        #expect(try repository.read().settingsShortcut == nil)
        try repository.update { $0.settingsShortcut = shortcut }
        #expect(try repository.read() == SavedSettings(menuBarEnabled: true, settingsShortcut: shortcut))
        try repository.update { $0.menuBarEnabled = false }
        #expect(try repository.read().settingsShortcut == shortcut)
    }

    @Test func validatesShortcutAndComparesPhysicalKeys() {
        let shortcut = Shortcut(keyCode: 43, keyLabel: ",", modifiers: [.control, .option])
        #expect(shortcut.isValid)
        #expect(shortcut.description == "⌃⌥,")
        #expect(shortcut.usesSameKeys(as: Shortcut(keyCode: 43, keyLabel: ";", modifiers: [.control, .option])))
        #expect(!Shortcut(keyCode: 43, keyLabel: ",", modifiers: []).isValid)
    }
}
