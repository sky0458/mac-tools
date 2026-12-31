#if os(macOS)
import CoreGraphics
import Foundation
import MacToolsCore

/// Applies one modifier plan on the tap thread. Stop and the callback share a short, bounded critical section.
final class RemoteKeyboardProcessor: @unchecked Sendable {
    private enum PostingFailure: Error { case edgeUnavailable }
    private static let replayMarker = Int64.random(in: 1...Int64.max)
    private let replaySource: CGEventSource
    private let fault: @Sendable () -> Void
    private let lock = NSLock()
    private var session = RemoteModifierSession()
    private var active = true

    init?(fault: @escaping @Sendable () -> Void) {
        guard let source = CGEventSource(stateID: .privateState) else { return nil }
        replaySource = source
        self.fault = fault
    }

    static func modifiersReleased() -> Bool {
        let held: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        return CGEventSource.flagsState(.combinedSessionState).intersection(held).isEmpty
    }

    func transform(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard event.getIntegerValueField(.eventSourceUserData) != Self.replayMarker,
              lock.try() else { return true }
        defer { lock.unlock() }
        guard active else { return true }

        let input: RemoteModifierSession.Input
        switch type {
        case .keyDown, .keyUp, .flagsChanged:
            guard let code = UInt16(exactly: event.getIntegerValueField(.keyboardEventKeycode)) else { return true }
            switch type {
            case .keyDown: input = .keyDown(code)
            case .keyUp: input = .keyUp(code)
            default: input = .flagsChanged(code)
            }
        default:
            input = .pointer
        }

        let source = replaySource
        let originalFlags = event.flags.rawValue
        let delivery: RemoteModifierSession.Delivery
        do {
            delivery = try session.process(input, flags: originalFlags) { edge in
                guard Self.post(edge, source: source) else { throw PostingFailure.edgeUnavailable }
            }
        } catch {
            active = false
            fault()
            return true
        }

        switch delivery {
        case .suppress:
            return false
        case .deliver(let flags, let replay):
            if replay {
                event.setSource(source)
                event.flags = CGEventFlags(rawValue: flags)
                event.setIntegerValueField(.eventSourceUserData, value: Self.replayMarker)
                event.post(tap: .cghidEventTap)
                return false
            }
            if flags != originalFlags { event.flags = CGEventFlags(rawValue: flags) }
            return true
        }
    }

    func bypass() { lock.withLock { active = false } }

    func releaseModifiers() {
        lock.withLock {
            let source = replaySource
            let flags = CGEventSource.flagsState(.combinedSessionState).rawValue
            session.releaseAll(preserving: flags) { _ = Self.post($0, source: source) }
        }
    }

    private static func post(_ edge: RemoteModifierSession.Edge, source: CGEventSource) -> Bool {
        guard let event = CGEvent(
            keyboardEventSource: source, virtualKey: edge.modifier.rawValue, keyDown: edge.pressed
        ) else { return false }
        event.type = .flagsChanged
        event.flags = CGEventFlags(rawValue: edge.flags)
        event.setIntegerValueField(.eventSourceUserData, value: replayMarker)
        event.post(tap: .cghidEventTap)
        return true
    }
}
#endif
