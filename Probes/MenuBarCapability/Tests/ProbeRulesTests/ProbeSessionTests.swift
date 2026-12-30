import ProbeRules
import Testing

struct ProbeSessionTests {
    private let left = FixturePair(movingID: 20, anchorID: 21, displayID: 1, movingIsLeft: true)
    private let right = FixturePair(movingID: 20, anchorID: 21, displayID: 1, movingIsLeft: false)

    @Test func verifiesMoveAndRestoration() {
        var session = ProbeSession()
        #expect(session.check(.start, pair: left) == .startRecorded)
        #expect(session.check(.moved, pair: right) == .moveVerified)
        #expect(session.check(.restored, pair: left) == .restorationVerified)
        #expect(session.check(.start, pair: right) == .startRecorded)
    }

    @Test func rejectsUnchangedOrderAndUnrestoredOrder() {
        var session = ProbeSession()
        #expect(session.check(.start, pair: left) == .startRecorded)
        #expect(session.check(.moved, pair: left) == .sameOrder)
        #expect(session.check(.moved, pair: right) == .moveVerified)
        #expect(session.check(.restored, pair: right) == .differentOrder)
        #expect(session.check(.restored, pair: left) == .restorationVerified)
    }

    @Test func unavailableReadDoesNotAdvanceVerification() {
        var session = ProbeSession()
        #expect(session.check(.start, pair: nil) == .unreadable)
        #expect(session.check(.start, pair: left) == .startRecorded)
        #expect(session.check(.moved, pair: nil) == .unreadable)
        #expect(session.check(.restored, pair: left) == .wrongStep)
        #expect(session.check(.start, pair: right) == .wrongStep)
        #expect(session.check(.moved, pair: right) == .moveVerified)
        #expect(session.check(.restored, pair: nil) == .unreadable)
        #expect(session.check(.restored, pair: left) == .restorationVerified)
    }

    @Test(arguments: [
        FixturePair(movingID: 99, anchorID: 21, displayID: 1, movingIsLeft: false),
        FixturePair(movingID: 20, anchorID: 99, displayID: 1, movingIsLeft: false),
        FixturePair(movingID: 20, anchorID: 21, displayID: 2, movingIsLeft: false),
    ])
    func rejectsStaleIdentity(_ changedPair: FixturePair) {
        var session = ProbeSession()
        #expect(session.check(.start, pair: left) == .startRecorded)
        #expect(session.check(.moved, pair: changedPair) == .invalidated)
        #expect(session.check(.moved, pair: right) == .wrongStep)
    }

    @Test func environmentChangeDiscardsOriginalOrder() {
        var session = ProbeSession()
        #expect(session.check(.start, pair: left) == .startRecorded)
        #expect(session.check(.moved, pair: right) == .moveVerified)
        session.invalidate()
        #expect(session.check(.restored, pair: left) == .wrongStep)
    }
}
