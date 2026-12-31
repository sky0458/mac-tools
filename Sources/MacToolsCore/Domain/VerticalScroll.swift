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
    /// Uses the mouse's vertical choice when absent.
    public var mouseHorizontal: ScrollDirection?
    /// Uses the trackpad's vertical choice when absent.
    public var trackpadHorizontal: ScrollDirection?
    public var mouseStep: DiscreteScrollStep?
    public var trackpadStep: DiscreteScrollStep?
    public var applications: [String: ScrollApplicationRule]?
    public var devices: [String: ScrollDeviceRule]?
    public var deviceVariants: [String: ScrollSourceVariants<ScrollDeviceRule>]?
    public var applicationVariants: [String: ScrollSourceVariants<ScrollApplicationRule>]?

    /// Uses the legacy three-line wheel step when the user has not chosen a value.
    public var effectiveMouseStep: DiscreteScrollStep {
        mouseStep ?? DiscreteScrollStep(enabled: true, lines: 3)
    }

    /// Leaves trackpad deltas unchanged unless the user enables adjustments for discrete ticks.
    public var effectiveTrackpadStep: DiscreteScrollStep {
        trackpadStep ?? DiscreteScrollStep(enabled: false, lines: 3)
    }

    public init(
        enabled: Bool = false,
        mouse: ScrollDirection = .traditional,
        trackpad: ScrollDirection = .natural,
        mouseHorizontal: ScrollDirection? = nil,
        trackpadHorizontal: ScrollDirection? = nil,
        mouseStep: DiscreteScrollStep? = nil,
        trackpadStep: DiscreteScrollStep? = nil,
        applications: [String: ScrollApplicationRule]? = nil,
        devices: [String: ScrollDeviceRule]? = nil,
        deviceVariants: [String: ScrollSourceVariants<ScrollDeviceRule>]? = nil,
        applicationVariants: [String: ScrollSourceVariants<ScrollApplicationRule>]? = nil
    ) {
        self.enabled = enabled
        self.mouse = mouse
        self.trackpad = trackpad
        self.mouseHorizontal = mouseHorizontal
        self.trackpadHorizontal = trackpadHorizontal
        self.mouseStep = mouseStep
        self.trackpadStep = trackpadStep
        self.applications = applications
        self.devices = devices
        self.deviceVariants = deviceVariants
        self.applicationVariants = applicationVariants
    }
}

/// Separate settings for a source's wheel ticks and smooth gestures.
public struct ScrollSourceVariants<Rule: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public var discrete: Rule?
    public var continuous: Rule?

    public init(discrete: Rule? = nil, continuous: Rule? = nil) {
        self.discrete = discrete
        self.continuous = continuous
    }

    public subscript(continuous: Bool) -> Rule? {
        get { continuous ? self.continuous : discrete }
        set {
            if continuous { self.continuous = newValue } else { discrete = newValue }
        }
    }
}

/// A line override for individual discrete wheel ticks.
public struct DiscreteScrollStep: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var lines: Int
    /// Older Scroll Reverser wheel adjustments applied only to the vertical axis.
    public var verticalOnly: Bool?

    public init(enabled: Bool, lines: Int, verticalOnly: Bool? = nil) {
        self.enabled = enabled
        self.lines = lines
        self.verticalOnly = verticalOnly
    }

    /// Returns the final signed line delta for an eligible tick.
    public func lineOverride(for current: Int64, continuous: Bool, reverse: Bool) -> Int64? {
        guard enabled, !continuous, (1...30).contains(lines), current == -1 || current == 1 else {
            return nil
        }
        let magnitude = Int64(lines)
        let negative = (current < 0) != reverse
        return negative ? -magnitude : magnitude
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
