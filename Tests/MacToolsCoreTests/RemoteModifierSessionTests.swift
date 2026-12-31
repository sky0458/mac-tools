import MacToolsCore
import Testing

struct RemoteModifierSessionTests {
    private let option: UInt64 = 0x08_0000
    private let command: UInt64 = 0x10_0000
    private let control: UInt64 = 0x04_0001
    private let shift: UInt64 = 0x02_0002

    @Test func unrelatedKeysAndPointerFlagsPassThroughWithoutReplay() {
        var session = RemoteModifierSession()
        let flags = control | shift

        let key = session.process(.keyDown(8), flags: flags) { _ in Issue.record("Unexpected modifier edge") }
        let pointer = session.process(.pointer, flags: flags) { _ in Issue.record("Unexpected modifier edge") }

        #expect(key == .deliver(flags: flags, replayKeyboardEvent: false))
        #expect(pointer == .deliver(flags: flags, replayKeyboardEvent: false))
    }

    @Test func rightOptionProducesRightCommandAndClearsOnlyThatSide() throws {
        var session = RemoteModifierSession()
        var edges: [RemoteModifierSession.Edge] = []

        let down = session.process(.flagsChanged(61), flags: option | 0x40 | control) { edges.append($0) }
        let up = session.process(.flagsChanged(61), flags: control) { edges.append($0) }

        #expect(down == .suppress)
        #expect(up == .suppress)
        #expect(edges.count == 2)
        let first = try #require(edges.first)
        let last = try #require(edges.last)
        #expect(first.modifier == .rightCommand)
        #expect(first.pressed)
        #expect(first.flags == command | 0x10 | control)
        #expect(last.modifier == .rightCommand)
        #expect(!last.pressed)
        #expect(last.flags == control)
    }

    @Test func repeatedTabDoesNotReleaseAnExplicitlyHeldOption() {
        var session = RemoteModifierSession()
        var edges: [RemoteModifierSession.Edge] = []
        _ = session.process(.keyDown(58), flags: option) { edges.append($0) }

        for _ in 0..<3 {
            let down = session.process(.keyDown(48), flags: option) { edges.append($0) }
            let up = session.process(.keyUp(48), flags: 0) { edges.append($0) }
            #expect(down == .deliver(flags: command | 0x08, replayKeyboardEvent: true))
            #expect(up == .deliver(flags: command | 0x08, replayKeyboardEvent: true))
        }

        #expect(edges.map { $0.pressed } == [true])
        _ = session.process(.keyUp(58), flags: 0) { edges.append($0) }
        #expect(edges.map { $0.pressed } == [true, false])
    }

    @Test func aggregateOnlyReleaseKeepsTheOtherSideHeld() {
        var session = RemoteModifierSession()
        var edges: [RemoteModifierSession.Edge] = []
        _ = session.process(.flagsChanged(58), flags: option) { edges.append($0) }
        _ = session.process(.flagsChanged(61), flags: option) { edges.append($0) }
        _ = session.process(.flagsChanged(58), flags: option) { edges.append($0) }
        let drag = session.process(.pointer, flags: 0) { edges.append($0) }

        #expect(edges.map { $0.modifier } == [.leftCommand, .rightCommand, .leftCommand])
        #expect(edges.map { $0.pressed } == [true, true, false])
        #expect(drag == .deliver(flags: command | 0x10, replayKeyboardEvent: false))
    }

    @Test func inferredPointerFlagsAreSwappedOnceAndExpireWithoutAnExplicitEdge() {
        var session = RemoteModifierSession()
        var edges: [RemoteModifierSession.Edge] = []

        let scroll = session.process(.pointer, flags: command | 0x08 | shift) { edges.append($0) }
        let next = session.process(.pointer, flags: shift) { edges.append($0) }

        #expect(scroll == .deliver(flags: option | 0x20 | shift, replayKeyboardEvent: false))
        #expect(next == .deliver(flags: shift, replayKeyboardEvent: false))
        #expect(edges.map { $0.modifier } == [.leftOption, .leftOption])
        #expect(edges.map { $0.pressed } == [true, false])
    }

    @Test func releasesTheInferredSideBeforeAdoptingAnExplicitRightSide() {
        var session = RemoteModifierSession()
        var edges: [RemoteModifierSession.Edge] = []
        _ = session.process(.keyDown(8), flags: option) { _ in }

        _ = session.process(.flagsChanged(61), flags: option | 0x40) { edges.append($0) }

        #expect(edges.map { $0.modifier } == [.leftCommand, .rightCommand])
        #expect(edges.map { $0.pressed } == [false, true])
        #expect(edges.map { $0.flags } == [0, command | 0x10])
    }

    @Test func emergencyReleaseIsIdempotentAndKeepsUnrelatedFlags() {
        var session = RemoteModifierSession()
        var edges: [RemoteModifierSession.Edge] = []
        _ = session.process(.keyDown(61), flags: option | control) { _ in }
        _ = session.process(.keyDown(55), flags: command | control | shift) { _ in }

        session.releaseAll { edges.append($0) }
        session.releaseAll { edges.append($0) }
        let next = session.process(.keyUp(48), flags: shift) { edges.append($0) }

        #expect(edges.map { $0.modifier } == [.rightCommand, .leftOption])
        #expect(edges.map { $0.pressed } == [false, false])
        #expect(edges.last?.flags == control | shift)
        #expect(next == .deliver(flags: shift, replayKeyboardEvent: false))
    }

    @Test func cleanupReleasesOnlyEdgesTheTapAcceptedBeforeDeliveryFailed() {
        enum Interrupted: Error, Equatable { case delivery }
        var session = RemoteModifierSession()
        var posted: [RemoteModifierSession.Edge] = []
        #expect(throws: Interrupted.delivery) {
            try session.process(.pointer, flags: option | command | shift) { edge in
                guard posted.isEmpty else { throw Interrupted.delivery }
                posted.append(edge)
            }
        }

        session.releaseAll(preserving: control) { posted.append($0) }

        #expect(posted.map { $0.modifier } == [.leftCommand, .leftCommand])
        #expect(posted.map { $0.pressed } == [true, false])
        #expect(posted.last?.flags == control)
    }
}
