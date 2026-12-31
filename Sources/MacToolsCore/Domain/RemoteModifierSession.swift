/// Tracks Option and Command in one login session using the Quartz key codes and NX flag bits.
public struct RemoteModifierSession: Sendable {
    public enum Input: Sendable {
        case keyDown(UInt16)
        case keyUp(UInt16)
        case flagsChanged(UInt16)
        case pointer
    }

    public enum Modifier: UInt16, Sendable {
        case leftCommand = 55
        case rightCommand = 54
        case leftOption = 58
        case rightOption = 61

        fileprivate var sideFlag: UInt64 {
            switch self {
            case .leftCommand: 0x08
            case .rightCommand: 0x10
            case .leftOption: 0x20
            case .rightOption: 0x40
            }
        }

        fileprivate init?(sideFlag: UInt64) {
            switch sideFlag {
            case 0x08: self = .leftCommand
            case 0x10: self = .rightCommand
            case 0x20: self = .leftOption
            case 0x40: self = .rightOption
            default: return nil
            }
        }
    }

    public struct Edge: Equatable, Sendable {
        public let modifier: Modifier
        public let pressed: Bool
        public let flags: UInt64
    }

    public enum Delivery: Equatable, Sendable {
        case suppress
        case deliver(flags: UInt64, replayKeyboardEvent: Bool)
    }

    private static let command: UInt64 = 0x10_0000
    private static let option: UInt64 = 0x08_0000
    private static let commandSides: UInt64 = 0x18
    private static let optionSides: UInt64 = 0x60
    private static let mappedFlags = command | option | commandSides | optionSides

    private var explicitlyHeld: UInt64 = 0
    private var emitted: UInt64 = 0
    private var otherFlags: UInt64 = 0

    public init() {}

    /// Emits at most four ordered edges before delivering the event. The callback need not allocate a plan.
    public mutating func process(_ input: Input, flags: UInt64, emit: (Edge) throws -> Void) rethrows -> Delivery {
        otherFlags = flags & ~Self.mappedFlags
        let source: Modifier?
        let keyboard: Bool
        switch input {
        case .keyDown(let code), .keyUp(let code):
            source = Modifier(rawValue: code)
            keyboard = true
        case .flagsChanged(let code):
            source = Modifier(rawValue: code)
            keyboard = false
        case .pointer:
            source = nil
            keyboard = false
        }

        var explicitFamily: UInt64 = 0
        if let source {
            let side = source.sideFlag
            explicitFamily = side & Self.optionSides == 0 ? Self.commandSides : Self.optionSides
            switch input {
            case .keyDown:
                explicitlyHeld |= side
            case .keyUp:
                explicitlyHeld &= ~side
            case .flagsChanged:
                let aggregate = explicitFamily == Self.optionSides ? Self.option : Self.command
                updateExplicitSides(side, family: explicitFamily, aggregate: aggregate, flags: flags)
            case .pointer:
                break
            }
        }

        var wanted = explicitlyHeld
        if explicitFamily != Self.optionSides && wanted & Self.optionSides == 0 {
            wanted |= Self.inferredSides(flags, family: Self.optionSides, aggregate: Self.option)
        }
        if explicitFamily != Self.commandSides && wanted & Self.commandSides == 0 {
            wanted |= Self.inferredSides(flags, family: Self.commandSides, aggregate: Self.command)
        }
        let target = ((wanted & Self.commandSides) << 2) | ((wanted & Self.optionSides) >> 2)
        let changed = target != emitted
        try reconcile(target, emit: emit)
        if source != nil { return .suppress }
        let result = outputFlags(for: emitted)
        return .deliver(flags: result, replayKeyboardEvent: keyboard && (changed || result != flags))
    }

    /// Releases the modifier edges emitted by this session and forgets its explicit input state.
    public mutating func releaseAll(preserving flags: UInt64? = nil, emit: (Edge) throws -> Void) rethrows {
        explicitlyHeld = 0
        if let flags { otherFlags = flags & ~Self.mappedFlags }
        try reconcile(0, emit: emit)
        otherFlags = 0
    }

    private func outputFlags(for sides: UInt64) -> UInt64 {
        var flags = otherFlags | sides
        if sides & Self.commandSides != 0 { flags |= Self.command }
        if sides & Self.optionSides != 0 { flags |= Self.option }
        return flags
    }

    private mutating func updateExplicitSides(_ side: UInt64, family: UInt64, aggregate: UInt64, flags: UInt64) {
        let reported = flags & family
        if reported != 0 {
            explicitlyHeld = (explicitlyHeld & ~family) | reported
        } else if flags & aggregate == 0 {
            explicitlyHeld &= ~family
        } else if explicitlyHeld & side == 0 {
            explicitlyHeld |= side
        } else if explicitlyHeld & (family & ~side) != 0 {
            explicitlyHeld &= ~side
        }
    }

    private static func inferredSides(_ flags: UInt64, family: UInt64, aggregate: UInt64) -> UInt64 {
        let reported = flags & family
        guard reported == 0, flags & aggregate != 0 else { return reported }
        // Aggregate-only sources give no side preference. Use the left key until an explicit edge is seen.
        return UInt64(1) << family.trailingZeroBitCount
    }

    private mutating func reconcile(_ target: UInt64, emit: (Edge) throws -> Void) rethrows {
        var releasing = emitted & ~target
        while releasing != 0 {
            let side = UInt64(1) << releasing.trailingZeroBitCount
            releasing &= ~side
            let next = emitted & ~side
            if let key = Modifier(sideFlag: side) {
                try emit(Edge(modifier: key, pressed: false, flags: outputFlags(for: next)))
            }
            emitted = next
        }
        var pressing = target & ~emitted
        while pressing != 0 {
            let side = UInt64(1) << pressing.trailingZeroBitCount
            pressing &= ~side
            let next = emitted | side
            if let key = Modifier(sideFlag: side) {
                try emit(Edge(modifier: key, pressed: true, flags: outputFlags(for: next)))
            }
            emitted = next
        }
    }
}
