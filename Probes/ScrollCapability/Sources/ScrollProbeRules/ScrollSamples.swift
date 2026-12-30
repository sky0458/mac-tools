public enum ScrollOrigin: String, Hashable, Sendable {
    case mouse
    case trackpad
    case unknown

    public static func classify(trackpadEvidence: Bool, mouseEvidence: Bool) -> Self {
        if trackpadEvidence { return .trackpad }
        if mouseEvidence { return .mouse }
        return .unknown
    }
}

public struct ScrollCounts: Equatable, Sendable {
    public private(set) var continuous = 0
    public private(set) var discrete = 0
    public private(set) var momentum = 0
    public private(set) var vertical = 0
    public private(set) var horizontal = 0

    public init() {}

    public var total: Int { continuous + discrete }

    fileprivate mutating func record(continuous: Bool, momentum: Bool, vertical: Bool, horizontal: Bool) {
        if continuous { self.continuous += 1 } else { discrete += 1 }
        if momentum { self.momentum += 1 }
        if vertical { self.vertical += 1 }
        if horizontal { self.horizontal += 1 }
    }

    public mutating func add(_ other: Self) {
        continuous += other.continuous
        discrete += other.discrete
        momentum += other.momentum
        vertical += other.vertical
        horizontal += other.horizontal
    }
}

public struct ScrollSamples {
    public struct SenderSample {
        public fileprivate(set) var sender: UInt64 = 0
        public fileprivate(set) var counts = ScrollCounts()
    }

    private var samples: [SenderSample]
    public private(set) var unassigned = ScrollCounts()

    public init() {
        samples = Array(repeating: SenderSample(), count: 8)
    }

    public var senders: [SenderSample] { samples.filter { $0.sender != 0 } }

    public mutating func record(sender: UInt64, continuous: Bool, momentum: Bool, vertical: Bool, horizontal: Bool) {
        if sender != 0, let index = samples.firstIndex(where: { $0.sender == sender || $0.sender == 0 }) {
            samples[index].sender = sender
            samples[index].counts.record(
                continuous: continuous, momentum: momentum, vertical: vertical, horizontal: horizontal
            )
        } else {
            unassigned.record(continuous: continuous, momentum: momentum, vertical: vertical, horizontal: horizontal)
        }
    }
}
