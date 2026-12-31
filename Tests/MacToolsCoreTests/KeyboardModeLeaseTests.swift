import Foundation
import MacToolsCore
import Testing

struct KeyboardModeLeaseTests {
    @Test func anActiveModePreventsAnotherInstanceFromClaimingTheSameDirectory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = try KeyboardModeLease(directory: directory)
        try withExtendedLifetime(first) {
            #expect(throws: KeyboardModeLease.Failure.occupied) { try KeyboardModeLease(directory: directory) }
            let differentUserDirectory = directory.appendingPathComponent("Other")
            _ = try KeyboardModeLease(directory: differentUserDirectory)
        }
    }

    @Test func releasingAKeyboardModeAllowsRepeatedHandovers() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }

        for _ in 0..<100 {
            let mode = try KeyboardModeLease(directory: directory)
            _ = withExtendedLifetime(mode) {
                #expect(throws: KeyboardModeLease.Failure.occupied) { try KeyboardModeLease(directory: directory) }
            }
        }
    }
}
