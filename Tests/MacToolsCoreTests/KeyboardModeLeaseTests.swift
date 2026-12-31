import Foundation
import MacToolsCore
import Testing

struct KeyboardModeLeaseTests {
    @Test func anActiveModePreventsAnotherInstanceFromClaimingTheSameDirectory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = try ExclusiveFileLease(directory: directory, scope: .keyboard)
        try withExtendedLifetime(first) {
            #expect(throws: ExclusiveFileLease.Failure.occupied) {
                try ExclusiveFileLease(directory: directory, scope: .keyboard)
            }
            let differentUserDirectory = directory.appendingPathComponent("Other")
            _ = try ExclusiveFileLease(directory: differentUserDirectory, scope: .keyboard)
        }
    }

    @Test func releasingAKeyboardModeAllowsRepeatedHandovers() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }

        for _ in 0..<100 {
            let mode = try ExclusiveFileLease(directory: directory, scope: .keyboard)
            _ = withExtendedLifetime(mode) {
                #expect(throws: ExclusiveFileLease.Failure.occupied) {
                    try ExclusiveFileLease(directory: directory, scope: .keyboard)
                }
            }
        }
    }
}
