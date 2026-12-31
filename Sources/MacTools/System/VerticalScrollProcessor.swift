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
        var verticalGesture = ScrollGesture()
        var horizontalGesture = ScrollGesture()
    }

    private struct AxisFields {
        let lines: CGEventField
        let fixed: CGEventField
        let points: CGEventField
        let hid: HIDScrollDevices.Event.Axis

        static var vertical: Self {
            Self(lines: .scrollWheelEventDeltaAxis1, fixed: .scrollWheelEventFixedPtDeltaAxis1,
                 points: .scrollWheelEventPointDeltaAxis1, hid: .vertical)
        }

        static var horizontal: Self {
            Self(lines: .scrollWheelEventDeltaAxis2, fixed: .scrollWheelEventFixedPtDeltaAxis2,
                 points: .scrollWheelEventPointDeltaAxis2, hid: .horizontal)
        }
    }

    private let reader = HIDScrollDevices()
    private let applications: ScrollApplicationSources
    private let lock = NSLock()
    private let resolver = DispatchSource.makeUserDataAddSource(queue: .global(qos: .utility))
    private var slots = Array(repeating: Slot(), count: 16)
    private var settings: VerticalScrollSettings

    init(
        settings: VerticalScrollSettings,
        applicationsChanged: @escaping @MainActor @Sendable ([ScrollApplicationSources.Observation]) -> Void
    ) {
        self.settings = settings
        applications = ScrollApplicationSources(rules: settings.applications ?? [:], resolved: applicationsChanged)
        resolver.setEventHandler { [weak self] in self?.resolvePending() }
        resolver.resume()
    }

    deinit { resolver.cancel() }

    var senderAvailable: Bool { reader.senderAvailable }

    func update(_ settings: VerticalScrollSettings) {
        lock.withLock {
            self.settings = settings
            applications.update(settings.applications ?? [:])
        }
    }

    func transform(_ type: CGEventType, _ event: CGEvent) {
        guard type == .scrollWheel, lock.try() else { return }
        defer { lock.unlock() }
        let momentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
        let continuous = momentum != 0 || event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        let phase = continuous ? gesturePhase(event, momentum: momentum) : .discrete
        let deviceEvent: Void? = reader.withEvent(event) { hid in
            guard hid.sender != 0,
                  let index = slots.firstIndex(where: { $0.sender == hid.sender || $0.sender == 0 }) else { return }
            if slots[index].sender == 0 {
                slots[index].sender = hid.sender
                resolver.add(data: 1)
            }
            let vertical: ScrollDirection
            let horizontal: ScrollDirection
            let step: DiscreteScrollStep?
            switch slots[index].kind {
            case .mouse:
                vertical = settings.mouse
                horizontal = settings.mouseHorizontal ?? vertical
                step = settings.effectiveMouseStep
            case .trackpad:
                vertical = settings.trackpad
                horizontal = settings.trackpadHorizontal ?? vertical
                step = settings.effectiveTrackpadStep
            default:
                vertical = .system
                horizontal = .system
                step = nil
            }
            var readOrientation = false
            var systemNatural: Bool?
            func wantsReverse(_ direction: ScrollDirection) -> Bool {
                if (direction == .natural || direction == .traditional) && !readOrientation {
                    systemNatural = NSEvent(cgEvent: event)?.isDirectionInvertedFromDevice
                    readOrientation = true
                }
                return direction.reverses(systemIsNatural: systemNatural)
            }
            let reverseVertical = slots[index].verticalGesture.shouldReverse(
                phase: phase, proposed: wantsReverse(vertical)
            )
            let reverseHorizontal = slots[index].horizontalGesture.shouldReverse(
                phase: phase, proposed: wantsReverse(horizontal)
            )
            rewrite(.vertical, in: event, hid: hid, reverse: reverseVertical, step: step, continuous: continuous)
            rewrite(.horizontal, in: event, hid: hid, reverse: reverseHorizontal, step: step, continuous: continuous)
        }
        // A backing event with an unverified sender remains a device event.
        guard deviceEvent == nil, reader.senderAvailable,
              let pid = Int32(exactly: event.getIntegerValueField(.eventSourceUnixProcessID)),
              let adjustment = applications.adjustment(pid: pid, timestamp: event.timestamp, phase: phase)
        else { return }
        rewrite(.vertical, in: event, hid: nil, reverse: adjustment.verticalReverse,
                step: adjustment.step, continuous: continuous)
        rewrite(.horizontal, in: event, hid: nil, reverse: adjustment.horizontalReverse,
                step: adjustment.step, continuous: continuous)
    }

    func sourceName(of event: CGEvent) -> String? {
        guard reader.senderAvailable else { return nil }
        if let name = reader.withEvent(event, { hid in
            lock.withLock {
                switch slots.first(where: { $0.sender != 0 && $0.sender == hid.sender })?.kind {
                case .mouse: "鼠标"
                case .trackpad: "触控板"
                default: "未识别设备"
                }
            }
        }) { return name }
        guard let pid = Int32(exactly: event.getIntegerValueField(.eventSourceUnixProcessID)),
              let observation = applications.observation(for: pid, timestamp: event.timestamp) else { return nil }
        return observation.name
    }

    private func rewrite(
        _ fields: AxisFields, in event: CGEvent, hid: HIDScrollDevices.Event?,
        reverse: Bool, step: DiscreteScrollStep?, continuous: Bool
    ) {
        guard reverse || (!continuous && step?.enabled == true) else { return }
        let lines = event.getIntegerValueField(fields.lines)
        if let override = step?.lineOverride(for: lines, continuous: continuous, reverse: reverse) {
            // An integer line replacement lets Quartz derive the fixed and point deltas for a stepped tick.
            event.setIntegerValueField(fields.lines, value: override)
            return
        }
        guard reverse else { return }
        let delta = VerticalScrollDelta(lines: lines, fixed: event.getDoubleValueField(fields.fixed),
                                         points: event.getIntegerValueField(fields.points))
        let hidValue = hid?.delta(for: fields.hid)
        guard let reversed = delta.reversed, hidValue?.isFinite != false else { return }
        event.setIntegerValueField(fields.lines, value: reversed.lines)
        event.setDoubleValueField(fields.fixed, value: reversed.fixed)
        event.setIntegerValueField(fields.points, value: reversed.points)
        if let hidValue { hid?.setDelta(-hidValue, for: fields.hid) }
    }

    private func gesturePhase(_ event: CGEvent, momentum: Int64) -> ScrollGesture.Phase {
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
