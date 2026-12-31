import KeyboardMappingRules

/// One journaled change bound to the boot and exact external service selected by the user.
public struct LocalKeyboardMappingRecord: Codable, Sendable {
    public let device: LocalKeyboardDevice
    public let transaction: MappingTransaction

    public init?(device: LocalKeyboardDevice, transaction: MappingTransaction) {
        guard device.id == transaction.service else { return nil }
        self.device = device
        self.transaction = transaction
    }

    public func matches(_ other: Self) -> Bool {
        device == other.device && transaction.boot == other.transaction.boot
            && transaction.version == other.transaction.version && transaction.service == other.transaction.service
            && transaction.sides == other.transaction.sides
            && MappingTransaction.sameMapping(transaction.original, other.transaction.original)
            && MappingTransaction.sameMapping(transaction.applied, other.transaction.applied)
    }
}

/// The hardware boundary supplies authoritative reads and verifies exact service identity independently of names.
public protocol LocalKeyboardMappingHardware {
    func bootSession() throws -> String
    func currentDevice(_ service: UInt64) throws -> LocalKeyboardDevice?
    func mapping(for device: LocalKeyboardDevice) throws -> [MappingRow]
    func replace(_ expected: [MappingRow], with mapping: [MappingRow], for device: LocalKeyboardDevice, boot: String) throws
    func modifiersReleased() -> Bool
}

/// The caller holds an exclusive operation boundary for the complete hardware and journal transaction.
public protocol LocalKeyboardMappingJournal {
    func load() throws -> LocalKeyboardMappingRecord?
    func begin(_ record: LocalKeyboardMappingRecord) throws
    func finish(_ record: LocalKeyboardMappingRecord) throws
    func archive(_ record: LocalKeyboardMappingRecord) throws
}

/// Applies one verified mapping and recovers through the same evidence used by the initial write.
public struct LocalKeyboardMapping {
    public enum Failure: Error, Equatable, Sendable {
        case recoveryPending
        case deviceUnavailable
        case differentBoot
        case invalidRecord
        case invalidOrUnchangedMapping
        case modifiersHeld
        case mappingChanged
        case verificationFailed
    }

    public enum Recovery: Equatable, Sendable {
        case nothingPending
        case alreadyRestored
        case restored
        case removedServiceArchived
        case previousBootArchived
    }

    public enum InactiveServiceEvidence: Sendable {
        case bootChanged
        case serviceTerminated(UInt64)
    }

    private let hardware: any LocalKeyboardMappingHardware
    private let journal: any LocalKeyboardMappingJournal

    public init(hardware: any LocalKeyboardMappingHardware, journal: any LocalKeyboardMappingJournal) {
        self.hardware = hardware
        self.journal = journal
    }

    public func apply(_ sides: MappingSides, to device: LocalKeyboardDevice) throws -> LocalKeyboardMappingRecord {
        guard try journal.load() == nil else { throw Failure.recoveryPending }
        let boot = try hardware.bootSession()
        try confirm(device, boot: boot)
        let original = try hardware.mapping(for: device)
        guard let transaction = MappingTransaction(boot: boot, service: device.id, original: original, sides: sides),
              let record = LocalKeyboardMappingRecord(device: device, transaction: transaction) else {
            throw Failure.invalidOrUnchangedMapping
        }
        guard hardware.modifiersReleased() else { throw Failure.modifiersHeld }
        try journal.begin(record)

        // The durable record precedes the final comparison and every device write.
        try confirm(device, boot: boot)
        guard MappingTransaction.sameMapping(try hardware.mapping(for: device), original) else {
            throw Failure.mappingChanged
        }
        guard hardware.modifiersReleased() else { throw Failure.modifiersHeld }
        try hardware.replace(original, with: transaction.applied, for: device, boot: boot)
        try verify(transaction.applied, device: device, boot: boot)
        return record
    }

    public func recover() throws -> Recovery {
        guard let record = try journal.load() else { return .nothingPending }
        let plan = try verifiedPlan(record)
        try confirm(record.device, boot: plan.boot)
        let current = try hardware.mapping(for: record.device)
        switch plan.recovery(boot: plan.boot, service: plan.service, current: current) {
        case .alreadyRestored:
            try journal.finish(record)
            return .alreadyRestored
        case .restoreOriginal:
            guard hardware.modifiersReleased() else { throw Failure.modifiersHeld }
            try confirm(record.device, boot: plan.boot)
            guard MappingTransaction.sameMapping(try hardware.mapping(for: record.device), plan.applied) else {
                throw Failure.mappingChanged
            }
            guard hardware.modifiersReleased() else { throw Failure.modifiersHeld }
            try hardware.replace(plan.applied, with: plan.original, for: record.device, boot: plan.boot)
            try verify(plan.original, device: record.device, boot: plan.boot)
            try journal.finish(record)
            return .restored
        case .conflict:
            throw Failure.mappingChanged
        }
    }

    /// Archives a validated record after the system has invalidated the original service.
    /// This operation never reads or changes the mapping on a replacement service.
    public func retire(_ evidence: InactiveServiceEvidence) throws -> Recovery? {
        guard let record = try journal.load() else { return .nothingPending }
        let plan = try verifiedPlan(record)
        let boot = try hardware.bootSession()
        guard !boot.isEmpty else { throw Failure.differentBoot }
        let result: Recovery
        switch evidence {
        case .bootChanged:
            guard boot != plan.boot else { return nil }
            result = .previousBootArchived
        case .serviceTerminated(let service):
            guard boot == plan.boot, service == plan.service else { return nil }
            guard try hardware.currentDevice(service) == nil else { throw Failure.deviceUnavailable }
            result = .removedServiceArchived
        }
        try journal.archive(record)
        return result
    }

    private func verifiedPlan(_ record: LocalKeyboardMappingRecord) throws -> MappingTransaction {
        let plan = record.transaction
        guard record.device.id == plan.service,
              plan.recovery(boot: plan.boot, service: plan.service, current: plan.original) == .alreadyRestored else {
            throw Failure.invalidRecord
        }
        return plan
    }

    private func confirm(_ device: LocalKeyboardDevice, boot: String) throws {
        guard !boot.isEmpty, try hardware.bootSession() == boot else { throw Failure.differentBoot }
        guard try hardware.currentDevice(device.id) == device else { throw Failure.deviceUnavailable }
    }

    private func verify(_ expected: [MappingRow], device: LocalKeyboardDevice, boot: String) throws {
        try confirm(device, boot: boot)
        guard MappingTransaction.sameMapping(try hardware.mapping(for: device), expected) else {
            throw Failure.verificationFailed
        }
    }
}
