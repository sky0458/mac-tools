public struct Shortcut: Codable, Equatable, Sendable {
    public struct Modifiers: OptionSet, Codable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }

        public static let control = Self(rawValue: 1 << 0)
        public static let option = Self(rawValue: 1 << 1)
        public static let shift = Self(rawValue: 1 << 2)
        public static let command = Self(rawValue: 1 << 3)
    }

    public let keyCode: UInt32
    public let keyLabel: String
    public let modifiers: Modifiers

    public init(keyCode: UInt32, keyLabel: String, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.keyLabel = keyLabel
        self.modifiers = modifiers
    }

    public var isValid: Bool {
        let supported: Modifiers = [.control, .option, .shift, .command]
        return keyCode <= 127 && !keyLabel.isEmpty && keyLabel.count <= 8
            && !modifiers.isEmpty && supported.isSuperset(of: modifiers)
    }

    public var description: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + keyLabel
    }

    public func usesSameKeys(as other: Self) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }
}
