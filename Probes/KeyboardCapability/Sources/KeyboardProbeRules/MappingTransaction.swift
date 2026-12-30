public struct MappingRow: Codable, Equatable, Sendable {
    public let source: UInt64
    public let destination: UInt64

    enum CodingKeys: String, CodingKey {
        case source = "HIDKeyboardModifierMappingSrc"
        case destination = "HIDKeyboardModifierMappingDst"
    }

    public init(source: UInt64, destination: UInt64) {
        self.source = source
        self.destination = destination
    }
}

public struct MappingTransaction: Codable, Sendable {
    public enum Recovery: Equatable, Sendable {
        case alreadyRestored
        case restoreOriginal
        case conflict
    }

    public let version: Int
    public let boot: String
    public let service: UInt64
    public let original: [MappingRow]
    public let applied: [MappingRow]

    public static let leftOption: UInt64 = 0x7000000E2
    public static let leftCommand: UInt64 = 0x7000000E3

    public init?(boot: String, service: UInt64, original: [MappingRow]) {
        guard !boot.isEmpty, service != 0,
              Set(original.map(\.source)).count == original.count else { return nil }
        let retained = original.filter { $0.source != Self.leftOption && $0.source != Self.leftCommand }
        let proposed = retained + [
            MappingRow(source: Self.leftOption, destination: Self.leftCommand),
            MappingRow(source: Self.leftCommand, destination: Self.leftOption),
        ]
        guard !Self.sameMapping(proposed, original) else { return nil }
        version = 1
        self.boot = boot
        self.service = service
        self.original = original
        applied = proposed
    }

    public func recovery(boot: String, service: UInt64, current: [MappingRow]) -> Recovery {
        guard version == 1, boot == self.boot, service == self.service,
              let proposal = Self(boot: boot, service: service, original: original),
              Self.sameMapping(proposal.applied, applied) else { return .conflict }
        if Self.sameMapping(current, original) { return .alreadyRestored }
        if Self.sameMapping(current, applied) { return .restoreOriginal }
        return .conflict
    }

    public static func sameMapping(_ lhs: [MappingRow], _ rhs: [MappingRow]) -> Bool {
        lhs.sorted { $0.source < $1.source } == rhs.sorted { $0.source < $1.source }
    }
}
