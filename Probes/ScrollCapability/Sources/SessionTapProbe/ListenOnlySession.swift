#if os(macOS)
import CoreFoundation
import CoreGraphics

public enum ProbeTapResult: String, Sendable {
    case elapsed
    case disabled
    case unavailable
}

/// A bounded read-only diagnostic on the caller's run loop. The observer never owns the event.
public enum ListenOnlySession {
    public static func capture(
        events: [CGEventType], seconds: CFTimeInterval, observe: @escaping (CGEventType, CGEvent) -> Void
    ) -> ProbeTapResult {
        guard seconds > 0, !events.isEmpty else { return .unavailable }
        let mask = events.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let state = State(observe: observe)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: mask, callback: { proxy, type, event, context in
                ListenOnlySession.receive(proxy, type, event, context)
            }, userInfo: Unmanaged.passUnretained(state).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            return .unavailable
        }
        let loop = CFRunLoopGetCurrent()
        CFRunLoopAddSource(loop, source, .defaultMode)
        CGEvent.tapEnable(tap: tap, enable: true)
        if CGEvent.tapIsEnabled(tap: tap) {
            CFRunLoopRunInMode(.defaultMode, seconds, false)
        } else {
            state.disabled = true
        }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFRunLoopRemoveSource(loop, source, .defaultMode)
        CFMachPortInvalidate(tap)
        return state.disabled ? .disabled : .elapsed
    }

    private final class State {
        let observe: (CGEventType, CGEvent) -> Void
        var disabled = false
        init(observe: @escaping (CGEventType, CGEvent) -> Void) { self.observe = observe }
    }

    private static func receive(
        _ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ context: UnsafeMutableRawPointer?
    ) -> Unmanaged<CGEvent>? {
        if let context {
            let state = Unmanaged<State>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                state.disabled = true
                CFRunLoopStop(CFRunLoopGetCurrent())
            } else if !state.disabled {
                state.observe(type, event)
            }
        }
        return Unmanaged.passUnretained(event)
    }
}
#endif
