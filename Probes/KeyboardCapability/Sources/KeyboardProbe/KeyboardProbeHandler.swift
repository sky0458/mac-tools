#if os(macOS)
import CoreGraphics
import Foundation
import KeyboardHIDBridge
import KeyboardMappingRules

enum ProbeError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self { case .message(let message): message }
    }
}

struct KeyboardProbeHandler {
    struct Candidate: Decodable {
        let id: UInt64
        let name: String
        let transport: String
    }

    func candidates() throws -> [Candidate] {
        guard let data = MKExternalKeyboardsJSON() else {
            throw ProbeError.message("Cannot read external keyboards. Check Input Monitoring.")
        }
        return try JSONDecoder().decode([Candidate].self, from: data)
    }

    func apply(to choice: Candidate, store: RecoveryStore) throws -> MappingTransaction {
        guard try store.load() == nil else { throw ProbeError.message("A recovery record is pending. Run --recover.") }
        guard let boot = MKBootID() else { throw ProbeError.message("Cannot identify this boot session.") }
        let original = try read(choice.id)
        guard let record = MappingTransaction(boot: boot, service: choice.id, original: original) else {
            throw ProbeError.message("Mapping is already active or contains duplicate source keys.")
        }
        try waitForReleasedModifiers()
        try store.save(record)
        guard MappingTransaction.sameMapping(try read(choice.id), original) else {
            throw ProbeError.message("Mapping changed before the write. Recovery record retained.")
        }
        guard try write(record.applied, to: choice.id),
              MappingTransaction.sameMapping(try read(choice.id), record.applied) else {
            throw ProbeError.message("Write or readback was inconclusive. Run --recover with the same device and boot.")
        }
        return record
    }

    func recover(_ record: MappingTransaction, store: RecoveryStore) throws {
        guard let boot = MKBootID(), boot == record.boot else {
            throw ProbeError.message("Recovery requires the original boot and service. Record retained.")
        }
        let current = try read(record.service)
        switch record.recovery(boot: boot, service: record.service, current: current) {
        case .alreadyRestored:
            try store.clear()
        case .restoreOriginal:
            try waitForReleasedModifiers()
            guard MappingTransaction.sameMapping(try read(record.service), record.applied),
                  try write(record.original, to: record.service),
                  MappingTransaction.sameMapping(try read(record.service), record.original) else {
                throw ProbeError.message("Restore or readback failed. Recovery record retained.")
            }
            try store.clear()
        case .conflict:
            throw ProbeError.message("Current value differs from both recorded values. Recovery record retained.")
        }
    }

    private func read(_ id: UInt64) throws -> [MappingRow] {
        guard let data = MKReadMappingJSON(id) else {
            throw ProbeError.message("The original external keyboard or its mapping is unavailable.")
        }
        return try JSONDecoder().decode([MappingRow].self, from: data)
    }

    private func write(_ rows: [MappingRow], to id: UInt64) throws -> Bool {
        MKWriteMappingJSON(id, try JSONEncoder().encode(rows))
    }

    private func waitForReleasedModifiers() throws {
        let modifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        for _ in 0..<40 {
            if CGEventSource.flagsState(.combinedSessionState).intersection(modifiers).isEmpty { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
        throw ProbeError.message("Release all modifier keys and try again.")
    }
}
#endif
