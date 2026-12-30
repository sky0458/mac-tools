public struct FixturePair: Equatable, Sendable {
    let movingID: UInt32
    let anchorID: UInt32
    let displayID: UInt32
    let movingIsLeft: Bool

    public init(movingID: UInt32, anchorID: UInt32, displayID: UInt32, movingIsLeft: Bool) {
        self.movingID = movingID
        self.anchorID = anchorID
        self.displayID = displayID
        self.movingIsLeft = movingIsLeft
    }

    func matchesIdentity(of other: Self) -> Bool {
        movingID == other.movingID && anchorID == other.anchorID && displayID == other.displayID
    }
}

public struct ProbeSession: Sendable {
    public enum Check: Sendable {
        case start
        case moved
        case restored
    }

    public enum Result: Equatable, Sendable {
        case startRecorded
        case moveVerified
        case restorationVerified
        case unreadable
        case wrongStep
        case sameOrder
        case differentOrder
        case invalidated
    }

    private enum Phase {
        case ready
        case waitingForMove(FixturePair)
        case waitingForRestore(FixturePair)
    }

    private var phase: Phase = .ready

    public init() {}

    public mutating func check(_ action: Check, pair: FixturePair?) -> Result {
        switch (phase, action) {
        case (.ready, .start):
            guard let pair else { return .unreadable }
            phase = .waitingForMove(pair)
            return .startRecorded
        case let (.waitingForMove(original), .moved):
            guard let pair else { return .unreadable }
            guard pair.matchesIdentity(of: original) else { return invalidate() }
            guard pair.movingIsLeft != original.movingIsLeft else { return .sameOrder }
            phase = .waitingForRestore(original)
            return .moveVerified
        case let (.waitingForRestore(original), .restored):
            guard let pair else { return .unreadable }
            guard pair.matchesIdentity(of: original) else { return invalidate() }
            guard pair.movingIsLeft == original.movingIsLeft else { return .differentOrder }
            phase = .ready
            return .restorationVerified
        default:
            return .wrongStep
        }
    }

    @discardableResult
    public mutating func invalidate() -> Result {
        phase = .ready
        return .invalidated
    }
}
