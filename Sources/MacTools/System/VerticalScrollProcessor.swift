#if os(macOS)
import AppKit
import CoreGraphics
import HIDScrollDevices
import MacToolsCore

/// A fixed-size sender cache with an out-of-band resolver. Cache contention passes the event through.
final class VerticalScrollProcessor: @unchecked Sendable {
    private struct Slot {
        var sender: UInt64 = 0
        var kind: HIDScrollKind?
        var gesture = ScrollGesture()
    }

    private let reader = HIDScrollDevices()
    private let lock = NSLock()
    private let resolver = DispatchSource.makeUserDataAddSource(queue: .global(qos: .utility))
    private var slots = Array(repeating: Slot(), count: 16)
    private var settings: VerticalScrollSettings

    init(settings: VerticalScrollSettings) {
        self.settings = settings
        resolver.setEventHandler { [weak self] in self?.resolvePending() }
        resolver.resume()
    }

    deinit { resolver.cancel() }

    var senderAvailable: Bool { reader.senderAvailable }

    func update(_ settings: VerticalScrollSettings) {
        lock.withLock { self.settings = settings }
    }

    func transform(_ type: CGEventType, _ event: CGEvent) {
        guard type == .scrollWheel, lock.try() else { return }
        defer { lock.unlock() }
        _ = reader.withEvent(event) { hid in
            guard hid.sender != 0,
                  let index = slots.firstIndex(where: { $0.sender == hid.sender || $0.sender == 0 }) else { return }
            if slots[index].sender == 0 {
                slots[index].sender = hid.sender
                resolver.add(data: 1)
            }
            let direction: ScrollDirection = switch slots[index].kind {
            case .mouse: settings.mouse
            case .trackpad: settings.trackpad
            default: .system
            }
            let phase = gesturePhase(event)
            let reverse = slots[index].gesture.shouldReverse(phase: phase, proposed: wantsReverse(direction, event))
            guard reverse else { return }
            let delta = VerticalScrollDelta(
                lines: event.getIntegerValueField(.scrollWheelEventDeltaAxis1),
                fixed: event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1),
                points: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
            )
            let hidValue = hid.verticalDelta
            guard let reversed = delta.reversed, hidValue?.isFinite != false else { return }
            event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: reversed.lines)
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: reversed.fixed)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: reversed.points)
            if let hidValue { hid.setVerticalDelta(-hidValue) }
        }
    }

    private func wantsReverse(_ direction: ScrollDirection, _ event: CGEvent) -> Bool {
        switch direction {
        case .natural, .traditional:
            direction.reverses(systemIsNatural: NSEvent(cgEvent: event)?.isDirectionInvertedFromDevice)
        default:
            direction.reverses(systemIsNatural: nil)
        }
    }

    private func gesturePhase(_ event: CGEvent) -> ScrollGesture.Phase {
        guard event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 else { return .discrete }
        let momentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
        let phase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
        // Quartz represents momentum end as 3, touch cancellation as bit 3, and touch begin as bit 0.
        if momentum == 3 || phase & 8 != 0 { return .finished }
        if momentum == 0 && phase & 1 != 0 { return .began }
        return .continuation
    }

    private func resolvePending() {
        let unresolved = lock.withLock { slots.filter { $0.sender != 0 && $0.kind == nil }.map(\.sender) }
        for id in unresolved {
            let kind = HIDScrollDevices.kind(of: id)
            lock.withLock {
                if let index = slots.firstIndex(where: { $0.sender == id }) {
                    slots[index].kind = kind
                }
            }
        }
    }
}
#endif
