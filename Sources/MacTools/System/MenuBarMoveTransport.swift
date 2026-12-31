#if os(macOS)
import ApplicationServices
import CoreGraphics
import Darwin

/// Hands one addressed mouse phase to the session and the selected item's process.
/// Window field and routing reference Ice's MenuBarItemManager at 11edd39115f3.
@MainActor
enum MenuBarMoveTransport {
    struct Delivery {
        let emitted: Bool
        let acknowledged: Bool
    }

    @MainActor
    private final class State {
        let event: CGEvent
        let pid: pid_t
        let windowID: Int64
        let windowField: CGEventField
        let markerID: Int64
        let phaseID: Int64
        let stillCurrent: () -> Bool
        var emitted = false
        var forwarded = false
        var continuation: CheckedContinuation<Delivery, Never>?

        init(event: CGEvent, pid: pid_t, windowID: UInt32, windowField: CGEventField,
             stillCurrent: @escaping () -> Bool) {
            self.event = event
            self.pid = pid
            self.windowID = Int64(windowID)
            self.windowField = windowField
            self.stillCurrent = stillCurrent
            markerID = Int64.random(in: 1...Int64.max)
            phaseID = -markerID
        }

        func finish(_ acknowledged: Bool) {
            guard let continuation else { return }
            self.continuation = nil
            continuation.resume(returning: Delivery(emitted: emitted, acknowledged: acknowledged))
        }
    }

    static var canPost: Bool { AXIsProcessTrusted() && CGPreflightPostEventAccess() }

    static func send(
        _ type: CGEventType, to pid: pid_t, windowID: UInt32, point: CGPoint,
        stillCurrent: @escaping () -> Bool
    ) async -> Delivery {
        let unavailable = Delivery(emitted: false, acknowledged: false)
        guard stillCurrent(), canPost, let field = CGEventField(rawValue: 0x33),
              let source = CGEventSource(stateID: .hidSystemState),
              let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left),
              let marker = CGEvent(source: nil) else { return unavailable }
        let state = State(event: event, pid: pid, windowID: windowID, windowField: field,
                          stillCurrent: stillCurrent)
        marker.type = .null
        marker.setIntegerValueField(.eventSourceUserData, value: state.markerID)
        event.flags = type == .leftMouseDown ? .maskCommand : []
        event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(pid))
        event.setIntegerValueField(.eventSourceUserData, value: state.phaseID)
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: state.windowID)
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: state.windowID)
        event.setIntegerValueField(field, value: state.windowID)

        let context = Unmanaged.passUnretained(state).toOpaque()
        guard let targetTap = CGEvent.tapCreateForPid(
            pid: pid, place: .tailAppendEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(1) << CGEventType.null.rawValue,
            callback: { _, type, received, context in
                let consume = MainActor.assumeIsolated {
                    guard let context else { return false }
                    let state = Unmanaged<State>.fromOpaque(context).takeUnretainedValue()
                    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { state.finish(false) }
                    guard type == .null, state.continuation != nil,
                          received.getIntegerValueField(.eventSourceUserData) == state.markerID else { return false }
                    guard state.stillCurrent() else {
                        state.finish(false)
                        return true
                    }
                    if !state.emitted {
                        state.emitted = true
                        state.event.post(tap: .cgSessionEventTap)
                    }
                    return true
                }
                return consume ? nil : Unmanaged.passUnretained(received)
            }, userInfo: context
        ) else { return unavailable }
        defer { CFMachPortInvalidate(targetTap) }
        guard let sessionTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(1) << type.rawValue,
            callback: { _, type, received, context in
                MainActor.assumeIsolated {
                    guard let context else { return }
                    let state = Unmanaged<State>.fromOpaque(context).takeUnretainedValue()
                    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { state.finish(false) }
                    guard state.continuation != nil, state.emitted, !state.forwarded,
                          type == state.event.type,
                          received.getIntegerValueField(.eventSourceUserData) == state.phaseID,
                          received.getIntegerValueField(state.windowField) == state.windowID else { return }
                    guard state.stillCurrent() else {
                        state.finish(false)
                        return
                    }
                    state.forwarded = true
                    state.event.postToPid(state.pid)
                    state.finish(true)
                }
                return Unmanaged.passUnretained(received)
            }, userInfo: context
        ) else { return unavailable }
        defer { CFMachPortInvalidate(sessionTap) }
        guard let targetSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, targetTap, 0),
              let sessionSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, sessionTap, 0)
        else { return unavailable }
        let loop = CFRunLoopGetMain()
        CFRunLoopAddSource(loop, targetSource, .commonModes)
        CFRunLoopAddSource(loop, sessionSource, .commonModes)
        defer {
            CGEvent.tapEnable(tap: targetTap, enable: false)
            CGEvent.tapEnable(tap: sessionTap, enable: false)
            CFRunLoopRemoveSource(loop, targetSource, .commonModes)
            CFRunLoopRemoveSource(loop, sessionSource, .commonModes)
        }
        CGEvent.tapEnable(tap: targetTap, enable: true)
        CGEvent.tapEnable(tap: sessionTap, enable: true)
        guard CGEvent.tapIsEnabled(tap: targetTap), CGEvent.tapIsEnabled(tap: sessionTap) else { return unavailable }

        let deadline = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(250))
                state.finish(false)
            } catch {}
        }
        defer { deadline.cancel() }
        return await withCheckedContinuation { continuation in
            state.continuation = continuation
            marker.postToPid(pid)
        }
    }
}
#endif
