import MacToolsCore
import Testing

struct VerticalScrollTests {
    @Test func defaultsKeepSystemInputUntilExplicitOptIn() {
        let settings = VerticalScrollSettings()

        #expect(!settings.enabled)
        #expect(settings.mouse == .traditional)
        #expect(settings.trackpad == .natural)
    }

    @Test func directionsApplyAgainstKnownSystemOrientation() {
        #expect(!ScrollDirection.system.reverses(systemIsNatural: true))
        #expect(!ScrollDirection.system.reverses(systemIsNatural: false))
        #expect(ScrollDirection.reversed.reverses(systemIsNatural: true))
        #expect(ScrollDirection.reversed.reverses(systemIsNatural: false))
        #expect(!ScrollDirection.natural.reverses(systemIsNatural: true))
        #expect(ScrollDirection.natural.reverses(systemIsNatural: false))
        #expect(ScrollDirection.traditional.reverses(systemIsNatural: true))
        #expect(!ScrollDirection.traditional.reverses(systemIsNatural: false))
    }

    @Test func unknownSystemOrientationOnlyAllowsRelativeReversal() {
        #expect(!ScrollDirection.system.reverses(systemIsNatural: nil))
        #expect(ScrollDirection.reversed.reverses(systemIsNatural: nil))
        #expect(!ScrollDirection.natural.reverses(systemIsNatural: nil))
        #expect(!ScrollDirection.traditional.reverses(systemIsNatural: nil))
    }

    @Test func activeGestureKeepsItsFirstDecisionThroughMomentumAndFinish() {
        var gesture = ScrollGesture()

        let began = gesture.shouldReverse(phase: .began, proposed: true)
        let continuation = gesture.shouldReverse(phase: .continuation, proposed: false)
        let finished = gesture.shouldReverse(phase: .finished, proposed: false)
        let next = gesture.shouldReverse(phase: .continuation, proposed: false)

        #expect(began)
        #expect(continuation)
        #expect(finished)
        #expect(!next)
    }

    @Test func firstObservedContinuationAndNewBeginningBothEstablishADecision() {
        var gesture = ScrollGesture()

        let first = gesture.shouldReverse(phase: .continuation, proposed: false)
        let continuation = gesture.shouldReverse(phase: .continuation, proposed: true)
        let began = gesture.shouldReverse(phase: .began, proposed: true)
        let afterBeginning = gesture.shouldReverse(phase: .continuation, proposed: false)

        #expect(!first)
        #expect(!continuation)
        #expect(began)
        #expect(afterBeginning)
    }

    @Test func discreteEventsUseLiveChoiceWithoutAffectingAContinuousGesture() {
        var gesture = ScrollGesture()
        _ = gesture.shouldReverse(phase: .began, proposed: false)

        let firstWheelTick = gesture.shouldReverse(phase: .discrete, proposed: true)
        let secondWheelTick = gesture.shouldReverse(phase: .discrete, proposed: false)
        let continuation = gesture.shouldReverse(phase: .continuation, proposed: true)

        #expect(firstWheelTick)
        #expect(!secondWheelTick)
        #expect(!continuation)
    }

    @Test func reversalChangesAllThreeRepresentationsTogether() {
        let delta = VerticalScrollDelta(lines: 2, fixed: -1.75, points: 14)

        #expect(delta.reversed == VerticalScrollDelta(lines: -2, fixed: 1.75, points: -14))
        #expect(delta.reversed?.reversed == delta)
    }

    @Test func reversalRejectsOverflowAndNonFiniteValues() {
        #expect(VerticalScrollDelta(lines: .min, fixed: 1, points: 2).reversed == nil)
        #expect(VerticalScrollDelta(lines: 1, fixed: 1, points: .min).reversed == nil)
        #expect(VerticalScrollDelta(lines: 1, fixed: .infinity, points: 2).reversed == nil)
        #expect(VerticalScrollDelta(lines: 1, fixed: -.infinity, points: 2).reversed == nil)
        #expect(VerticalScrollDelta(lines: 1, fixed: .nan, points: 2).reversed == nil)
    }
}
