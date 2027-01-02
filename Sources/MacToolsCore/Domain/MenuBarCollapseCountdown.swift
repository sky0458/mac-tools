/// Measures one uninterrupted interval without menu bar interaction.
public struct MenuBarCollapseCountdown: Sendable {
    public enum Decision: Equatable, Sendable {
        case paused
        case wait(Duration)
        case collapse
    }

    private let delay: Duration
    private var deadline: ContinuousClock.Instant?

    public init(delay: Duration) { self.delay = delay }

    /// A hover or open menu discards the previous deadline. Idle time starts again when interaction ends.
    public mutating func update(at now: ContinuousClock.Instant, interacting: Bool) -> Decision {
        if interacting {
            deadline = nil
            return .paused
        }
        let idleDeadline = deadline ?? now.advanced(by: delay)
        deadline = idleDeadline
        let remaining = now.duration(to: idleDeadline)
        return remaining > .zero ? .wait(remaining) : .collapse
    }
}
