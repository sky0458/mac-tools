#if os(macOS)
import Foundation
import KeyboardMappingRules
import MacToolsCore

/// Serializes HID transactions away from AppKit and keeps the process lock while an owned mapping is active.
actor LocalKeyboardMappingWorker {
    enum Failure: Error, Sendable {
        case recoveryDirectoryUnavailable
    }

    private let hardware = KeyboardHIDAdapter()
    private var lease: ExclusiveFileLease?
    private var generation: UInt64 = 0

    func pending() throws -> LocalKeyboardMappingRecord? {
        try journal().repository.load()
    }

    func reserveRemoteMode() throws -> ExclusiveFileLease {
        let journal = try journal()
        let lease = try ExclusiveFileLease(directory: journal.directory, scope: .keyboard)
        guard try journal.repository.load() == nil else { throw LocalKeyboardMapping.Failure.recoveryPending }
        return lease
    }

    func apply(_ sides: MappingSides, to device: LocalKeyboardDevice) async throws -> LocalKeyboardMappingRecord {
        let expectedGeneration = generation
        try await waitForModifiers()
        try Task.checkCancellation()
        guard expectedGeneration == generation else { throw CancellationError() }

        let journal = try journal()
        try claim(journal.directory)
        do {
            return try LocalKeyboardMapping(hardware: hardware, journal: journal.repository).apply(sides, to: device)
        } catch {
            // A write that could have happened remains owned until recovery or process exit.
            releaseIfClear(journal.repository)
            throw error
        }
    }

    func recover(removedService: UInt64?) async throws -> LocalKeyboardMapping.Recovery {
        generation &+= 1
        let expectedGeneration = generation
        let journal = try journal()
        guard try journal.repository.load() != nil else {
            lease = nil
            return .nothingPending
        }
        try claim(journal.directory)
        let mapping = LocalKeyboardMapping(hardware: hardware, journal: journal.repository)
        do {
            if let retired = try mapping.retire(.bootChanged) {
                lease = nil
                return retired
            }
            if let removedService, let retired = try mapping.retire(.serviceTerminated(removedService)) {
                lease = nil
                return retired
            }
        } catch {
            releaseIfClear(journal.repository)
            throw error
        }
        let result: LocalKeyboardMapping.Recovery
        do {
            result = try mapping.recover()
        } catch LocalKeyboardMapping.Failure.modifiersHeld {
            try await waitForModifiers()
            guard expectedGeneration == generation else { throw CancellationError() }
            result = try mapping.recover()
        }
        lease = nil
        return result
    }

    private func waitForModifiers() async throws {
        for _ in 0..<40 {
            try Task.checkCancellation()
            if hardware.modifiersReleased() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw LocalKeyboardMapping.Failure.modifiersHeld
    }

    private func claim(_ directory: URL) throws {
        if lease == nil { lease = try ExclusiveFileLease(directory: directory, scope: .keyboard) }
    }

    private func releaseIfClear(_ repository: LocalKeyboardRecoveryRepository) {
        do {
            if try repository.load() == nil { lease = nil }
        } catch {
            // An unreadable record still prevents another process from taking ownership.
        }
    }

    private func journal() throws -> (directory: URL, repository: LocalKeyboardRecoveryRepository) {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { throw Failure.recoveryDirectoryUnavailable }
        let directory = support.appendingPathComponent("MacTools", isDirectory: true)
            .appendingPathComponent("LocalKeyboard", isDirectory: true)
        return (directory, LocalKeyboardRecoveryRepository(directory: directory))
    }

}
#endif
