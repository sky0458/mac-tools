import MacToolsCore
import Testing

struct MenuBarCollapseCountdownTests {
    @Test func leavingAfterAProlongedInteractionStartsTheFullDelay() {
        let start = ContinuousClock.now
        var countdown = MenuBarCollapseCountdown(delay: .seconds(5))

        #expect(countdown.update(at: start, interacting: true) == .paused)
        #expect(countdown.update(at: start + .seconds(10), interacting: true) == .paused)
        #expect(countdown.update(at: start + .seconds(12), interacting: false) == .wait(.seconds(5)))
        #expect(countdown.update(at: start + .seconds(16), interacting: false) == .wait(.seconds(1)))
        #expect(countdown.update(at: start + .seconds(17), interacting: false) == .collapse)
    }

    @Test func renewedInteractionDiscardsTheElapsedIdleTime() {
        let start = ContinuousClock.now
        var countdown = MenuBarCollapseCountdown(delay: .seconds(5))

        #expect(countdown.update(at: start, interacting: false) == .wait(.seconds(5)))
        #expect(countdown.update(at: start + .seconds(4), interacting: true) == .paused)
        #expect(countdown.update(at: start + .seconds(5), interacting: false) == .wait(.seconds(5)))
        #expect(countdown.update(at: start + .seconds(9), interacting: false) == .wait(.seconds(1)))
        #expect(countdown.update(at: start + .seconds(10), interacting: false) == .collapse)
    }
}
