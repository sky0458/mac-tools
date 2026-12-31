/// Direction relative to the system event or to the device's natural direction.
public enum ScrollDirection: String, Codable, Hashable, Sendable {
    case system
    case reversed
    case natural
    case traditional

    public func reverses(systemIsNatural: Bool?) -> Bool {
        switch self {
        case .system: false
        case .reversed: true
        case .natural: systemIsNatural == false
        case .traditional: systemIsNatural == true
        }
    }
}

/// Saved choices for recognized mouse and trackpad events.
public struct VerticalScrollSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var mouse: ScrollDirection
    public var trackpad: ScrollDirection

    public init(
        enabled: Bool = false,
        mouse: ScrollDirection = .traditional,
        trackpad: ScrollDirection = .natural
    ) {
        self.enabled = enabled
        self.mouse = mouse
        self.trackpad = trackpad
    }
}

/// Holds one decision across the direct and inertial portions of a continuous gesture.
public struct ScrollGesture: Sendable {
    public enum Phase: Sendable {
        case discrete
        case began
        case continuation
        case finished
    }

    private var decision: Bool?

    public init() {}

    /// The caller supplies the end of the gesture, including its momentum if present.
    public mutating func shouldReverse(phase: Phase, proposed: @autoclosure () -> Bool) -> Bool {
        switch phase {
        case .discrete:
            return proposed()
        case .began:
            let value = proposed()
            decision = value
            return value
        case .continuation:
            let stored = decision ?? proposed()
            decision = stored
            return stored
        case .finished:
            let stored = decision ?? proposed()
            decision = nil
            return stored
        }
    }
}

/// One vertical delta with all three representations from the same event.
public struct VerticalScrollDelta: Equatable, Sendable {
    public let lines: Int64
    public let fixed: Double
    public let points: Int64

    public init(lines: Int64, fixed: Double, points: Int64) {
        self.lines = lines
        self.fixed = fixed
        self.points = points
    }

    /// Returns a complete replacement only when every field can be reversed safely.
    public var reversed: Self? {
        guard lines != .min, points != .min, fixed.isFinite else { return nil }
        return Self(lines: -lines, fixed: -fixed, points: -points)
    }
}
