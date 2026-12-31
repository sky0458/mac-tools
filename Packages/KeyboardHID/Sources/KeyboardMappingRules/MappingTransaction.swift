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

/// The independently selected Option and Command pairs to swap.
public struct MappingSides: Codable, Equatable, Sendable {
    public let left: Bool
    public let right: Bool

    public init(left: Bool, right: Bool) {
        self.left = left
        self.right = right
    }
}

/// A reproducible proposal with the original mapping required for recovery.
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
    /// Version 1 records omit this field and always describe a left-side swap.
    public let sides: MappingSides?

    public static let leftOption: UInt64 = 0x7000000E2
    public static let leftCommand: UInt64 = 0x7000000E3
    public static let rightOption: UInt64 = 0x7000000E6
    public static let rightCommand: UInt64 = 0x7000000E7

    /// Preserves the existing wire format for the left-only capability probe.
    public init?(boot: String, service: UInt64, original: [MappingRow]) {
        self.init(boot: boot, service: service, original: original, version: 1, sides: nil)
    }

    public init?(boot: String, service: UInt64, original: [MappingRow], sides: MappingSides) {
        self.init(boot: boot, service: service, original: original, version: 2, sides: sides)
    }

    private init?(boot: String, service: UInt64, original: [MappingRow], version: Int, sides: MappingSides?) {
        guard !boot.isEmpty, !boot.contains(where: \.isWhitespace), service != 0,
              let proposed = Self.proposal(version: version, sides: sides, original: original) else { return nil }
        self.version = version
        self.boot = boot
        self.service = service
        self.original = original
        applied = proposed
        self.sides = sides
    }

    public func recovery(boot: String, service: UInt64, current: [MappingRow]) -> Recovery {
        guard boot == self.boot, service == self.service,
              let validated = Self(boot: boot, service: service, original: original, version: version, sides: sides),
              Self.sameMapping(validated.applied, applied) else { return .conflict }
        if Self.sameMapping(current, original) { return .alreadyRestored }
        if Self.sameMapping(current, applied) { return .restoreOriginal }
        return .conflict
    }

    public static func sameMapping(_ lhs: [MappingRow], _ rhs: [MappingRow]) -> Bool {
        lhs.sorted { $0.source < $1.source } == rhs.sorted { $0.source < $1.source }
    }

    private static func proposal(version: Int, sides: MappingSides?, original: [MappingRow]) -> [MappingRow]? {
        let selected: MappingSides
        switch (version, sides) {
        case (1, nil): selected = MappingSides(left: true, right: false)
        case (2, let sides?): selected = sides
        default: return nil
        }
        guard selected.left || selected.right,
              Set(original.map(\.source)).count == original.count else { return nil }

        var overrides: [MappingRow] = []
        if selected.left {
            overrides.append(MappingRow(source: leftOption, destination: leftCommand))
            overrides.append(MappingRow(source: leftCommand, destination: leftOption))
        }
        if selected.right {
            overrides.append(MappingRow(source: rightOption, destination: rightCommand))
            overrides.append(MappingRow(source: rightCommand, destination: rightOption))
        }
        let replacedSources = Set(overrides.map(\.source))
        let updated = original.filter { !replacedSources.contains($0.source) } + overrides
        return Self.sameMapping(original, updated) ? nil : updated
    }
}
