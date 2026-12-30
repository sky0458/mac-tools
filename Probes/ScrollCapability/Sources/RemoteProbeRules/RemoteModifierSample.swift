public struct ModifierSnapshot: Equatable, Sendable {
    public let control: Bool
    public let option: Bool
    public let command: Bool

    public init(control: Bool, option: Bool, command: Bool) {
        self.control = control
        self.option = option
        self.command = command
    }

    /// Preview only. The observer never writes this result into an event.
    public var projected: Self {
        Self(control: control, option: command, command: option)
    }
}

public struct RemoteModifierSample: Sendable {
    public enum Kind: Sendable {
        case flagsChanged
        case tab
        case c
        case otherKey
        case click
        case drag
        case scroll
    }

    public private(set) var modifierChanges = 0
    public private(set) var optionTabCount = 0
    public private(set) var optionCCount = 0
    public private(set) var pointerWithOption = 0
    public private(set) var pointerWithCommand = 0
    public private(set) var latest: ModifierSnapshot?

    public init() {}

    public mutating func observe(_ kind: Kind, modifiers: ModifierSnapshot) {
        switch kind {
        case .flagsChanged:
            latest = modifiers
            modifierChanges += 1
        case .tab:
            if modifiers.option { optionTabCount += 1 }
        case .c:
            if modifiers.option { optionCCount += 1 }
        case .click, .drag, .scroll:
            if modifiers.option { pointerWithOption += 1 }
            if modifiers.command { pointerWithCommand += 1 }
        case .otherKey:
            break
        }
    }
}
