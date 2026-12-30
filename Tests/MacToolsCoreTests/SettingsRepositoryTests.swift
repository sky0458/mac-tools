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
}
