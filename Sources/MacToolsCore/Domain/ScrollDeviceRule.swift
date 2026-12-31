import Foundation

/// A physical source whose device class has been verified.
public enum ScrollDeviceKind: String, Codable, Hashable, Sendable {
    case mouse
    case trackpad
}

public enum ScrollDeviceHorizontalDirection: String, Codable, Hashable, Sendable {
    case inherit
    case followVertical
    case system
    case natural
    case traditional
    case reversed
}

/// Overrides the class defaults for a verified physical scroll source.
public struct ScrollDeviceRule: Codable, Equatable, Sendable {
    public var vertical: ScrollDirection?
    public var horizontal: ScrollDeviceHorizontalDirection
    public var step: DiscreteScrollStep?
    public var alias: String?
    public var reportedName: String?

    public init(
        vertical: ScrollDirection? = nil,
        horizontal: ScrollDeviceHorizontalDirection = .inherit,
        step: DiscreteScrollStep? = nil,
        alias: String? = nil,
        reportedName: String? = nil
    ) {
        self.vertical = vertical
        self.horizontal = horizontal
        self.step = step
        self.alias = alias
        self.reportedName = reportedName
    }

    public func effectiveVertical(inheriting classVertical: ScrollDirection) -> ScrollDirection {
        vertical ?? classVertical
    }

    /// Accepts the effective class horizontal direction and effective device vertical direction.
    public func effectiveHorizontal(inheriting classHorizontal: ScrollDirection, vertical: ScrollDirection) -> ScrollDirection {
        switch horizontal {
        case .inherit: classHorizontal
        case .followVertical: vertical
        case .system: .system
        case .natural: .natural
        case .traditional: .traditional
        case .reversed: .reversed
        }
    }
}

public enum ScrollDeviceIdentity {
    /// Combines confirmed device metadata. Callers must supply a SHA-256 digest in hexadecimal form if a serial is available.
    public static func key(
        kind: ScrollDeviceKind,
        transport: String?,
        vendorID: Int?,
        productID: Int?,
        serialDigest: String?,
        productName: String?
    ) -> String? {
        let digest: String
        if let serialDigest {
            let bytes = serialDigest.utf8
            guard bytes.count == 64, bytes.allSatisfy(isHexDigit) else { return nil }
            digest = serialDigest.lowercased()
        } else {
            digest = ""
        }

        let model: String
        if let vendorID, let productID,
           let vendor = UInt16(exactly: vendorID), let product = UInt16(exactly: productID),
           vendor != 0, product != 0 {
            model = "id:\(vendor):\(product)"
        } else if let name = normalized(productName) {
            model = "name:\(name)"
        } else {
            return nil
        }

        let fields = ["hid-v1", kind.rawValue, normalized(transport) ?? "", model, digest]
        let key = fields.map(escape).joined(separator: "|")
        return key.count <= 255 ? key : nil
    }

    private static func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let text = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty, text.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return text.lowercased().precomposedStringWithCanonicalMapping
    }

    private static func escape(_ field: String) -> String {
        field.replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: "|", with: "%7C")
    }

    private static func isHexDigit(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
    }
}

extension VerticalScrollSettings {
    /// Saves a bounded set of overrides by device identity. Default rules are removed from storage.
    @discardableResult
    public mutating func setDeviceRule(_ rule: ScrollDeviceRule, for deviceKey: String) -> Bool {
        guard !deviceKey.isEmpty, deviceKey.count <= 255,
              deviceKey == deviceKey.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }

        var updatedRule = rule
        updatedRule.alias = normalizedScrollDeviceLabel(rule.alias)
        updatedRule.reportedName = normalizedScrollDeviceLabel(rule.reportedName)

        var rules = devices ?? [:]
        if updatedRule.vertical == nil, updatedRule.horizontal == .inherit,
           updatedRule.step == nil, updatedRule.alias == nil {
            rules.removeValue(forKey: deviceKey)
        } else {
            let savedSources = Set(rules.keys).union((deviceVariants ?? [:]).keys)
            guard savedSources.contains(deviceKey) || savedSources.count < 16 else { return false }
            rules[deviceKey] = updatedRule
        }
        devices = rules.isEmpty ? nil : rules
        return true
    }
}

private func normalizedScrollDeviceLabel(_ value: String?) -> String? {
    guard let value else { return nil }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    let limited = String(trimmed.prefix(64)).trimmingCharacters(in: .whitespacesAndNewlines)
    return limited.isEmpty ? nil : limited
}
