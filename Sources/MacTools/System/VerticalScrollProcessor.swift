#if os(macOS)
import AppKit
import CoreGraphics
import HIDScrollDevices
import MacToolsCore

/// A fixed-size sender cache with an out-of-band resolver. Cache contention passes the event through.
final class VerticalScrollProcessor: @unchecked Sendable {
    struct DeviceObservation: Sendable {
        let identifier: String
        let name: String
        let kind: ScrollDeviceKind
    }

    private struct Slot {
        var sender: UInt64 = 0
        var kind: HIDScrollKind?
        var observation: DeviceObservation?
        var rule: ScrollDeviceRule?
        var variants: ScrollSourceVariants<ScrollDeviceRule>?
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
    private let mouseName = localized("鼠标")
    private let trackpadName = localized("触控板")
    private let unknownDeviceName = localized("未识别设备")
    private let applications: ScrollApplicationSources
    private let lock = NSLock()
    private let resolver: any DispatchSourceUserDataOr
    private let devicesChanged: @MainActor @Sendable ([DeviceObservation]) -> Void
    private var deviceMonitor: HIDServiceRemovals?
    private var slots = Array(repeating: Slot(), count: 16)
    private var priorDeviceLookup: UInt64 = 0
    private var settings: VerticalScrollSettings

    init(
        settings: VerticalScrollSettings,
        applicationsChanged: @escaping @MainActor @Sendable ([ScrollApplicationSources.Observation]) -> Void,
        devicesChanged: @escaping @MainActor @Sendable ([DeviceObservation]) -> Void
    ) {
        self.settings = settings
        applications = ScrollApplicationSources(settings: settings, resolved: applicationsChanged)
        self.devicesChanged = devicesChanged
        let queue = DispatchQueue(label: "MacTools Scroll Device Resolver", qos: .utility)
        resolver = DispatchSource.makeUserDataOrSource(queue: queue)
        resolver.setEventHandler { [weak self] in
            guard let self else { return }
            self.resolvePending(recheck: self.resolver.data & 2 != 0)
        }
        resolver.resume()
        if reader.senderAvailable {
            deviceMonitor = HIDServiceRemovals(queue: queue) { [weak self] _ in self?.recheckDevices() }
        }
    }

    deinit { resolver.cancel() }

    var senderAvailable: Bool { reader.senderAvailable }

    func recheckDevices() { resolver.or(data: 2) }

    func update(_ settings: VerticalScrollSettings) {
        lock.withLock {
            self.settings = settings
            for index in slots.indices {
                if let key = slots[index].observation?.identifier {
                    slots[index].rule = settings.devices?[key]
                    slots[index].variants = settings.deviceVariants?[key]
                }
            }
            applications.update(settings)
        }
    }

    func transform(_ type: CGEventType, _ event: CGEvent) {
        guard type == .scrollWheel, lock.try() else { return }
        defer { lock.unlock() }
        let momentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
        let continuous = momentum != 0 || event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        let phase = continuous ? gesturePhase(event, momentum: momentum) : .discrete
        let deviceEvent: Void? = reader.withEvent(event) { hid in
            guard hid.sender != 0, let index = deviceSlot(for: hid.sender, timestamp: event.timestamp) else { return }
            let rule = slots[index].variants?[continuous] ?? slots[index].rule
            let vertical: ScrollDirection
            let horizontal: ScrollDirection
            let step: DiscreteScrollStep?
            switch slots[index].kind {
            case .mouse:
                vertical = rule?.effectiveVertical(inheriting: settings.mouse) ?? settings.mouse
                let baseHorizontal = settings.mouseHorizontal ?? settings.mouse
                horizontal = rule?.effectiveHorizontal(inheriting: baseHorizontal, vertical: vertical) ?? baseHorizontal
                step = rule?.step ?? settings.effectiveMouseStep
            case .trackpad:
                vertical = rule?.effectiveVertical(inheriting: settings.trackpad) ?? settings.trackpad
                let baseHorizontal = settings.trackpadHorizontal ?? settings.trackpad
                horizontal = rule?.effectiveHorizontal(inheriting: baseHorizontal, vertical: vertical) ?? baseHorizontal
                step = rule?.step ?? settings.effectiveTrackpadStep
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
            rewrite(.horizontal, in: event, hid: hid, reverse: reverseHorizontal,
                    step: step?.verticalOnly == true ? nil : step, continuous: continuous)
        }
        // A backing event with an unverified sender remains a device event.
        guard deviceEvent == nil, reader.senderAvailable,
              let pid = Int32(exactly: event.getIntegerValueField(.eventSourceUnixProcessID)),
              let adjustment = applications.adjustment(pid: pid, timestamp: event.timestamp, phase: phase, continuous: continuous)
        else { return }
        rewrite(.vertical, in: event, hid: nil, reverse: adjustment.verticalReverse,
                step: adjustment.step, continuous: continuous)
        rewrite(.horizontal, in: event, hid: nil, reverse: adjustment.horizontalReverse,
                step: adjustment.step, continuous: continuous)
    }

    func sourceName(of event: CGEvent) -> String? {
        guard reader.senderAvailable else { return nil }
        let precise = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
            || event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0
        if let name = reader.withEvent(event, { hid in
            lock.withLock {
                let slot = slots.first { $0.sender != 0 && $0.sender == hid.sender }
                if let observation = slot?.observation {
                    return slot?.variants?[precise]?.alias ?? slot?.rule?.alias ?? observation.name
                }
                return switch slot?.kind {
                case .mouse: mouseName
                case .trackpad: trackpadName
                default: unknownDeviceName
                }
            }
        }) { return name }
        guard let pid = Int32(exactly: event.getIntegerValueField(.eventSourceUnixProcessID)) else { return nil }
        return applications.name(of: pid, timestamp: event.timestamp, continuous: precise)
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

    private func deviceSlot(for sender: UInt64, timestamp: UInt64) -> Int? {
        if let index = slots.firstIndex(where: { $0.sender == sender }) { return index }
        let index = slots.firstIndex(where: { $0.sender == 0 })
            ?? slots.firstIndex(where: { $0.kind == .unknown })
        guard let index, timestamp > priorDeviceLookup, timestamp - priorDeviceLookup >= 125_000_000 else { return nil }
        slots[index] = Slot()
        slots[index].sender = sender
        priorDeviceLookup = timestamp
        resolver.or(data: 1)
        return index
    }

    private func resolvePending(recheck: Bool) {
        if recheck {
            let known = lock.withLock { slots.filter { $0.sender != 0 }.map(\.sender) }
            let absent = Set(known.filter { !HIDScrollDevices.contains($0) })
            if !absent.isEmpty {
                lock.withLock {
                    for index in slots.indices where absent.contains(slots[index].sender) { slots[index] = Slot() }
                }
            }
        }
        let unresolved = lock.withLock { slots.filter { $0.sender != 0 && $0.kind == nil }.map(\.sender) }
        for id in unresolved {
            let device = HIDScrollDevices.device(of: id)
            let observation = device.flatMap(Self.describe)
            lock.withLock {
                if let index = slots.firstIndex(where: { $0.sender == id }) {
                    slots[index].kind = device?.kind ?? .unknown
                    slots[index].observation = observation
                    if let observation {
                        slots[index].rule = settings.devices?[observation.identifier]
                        slots[index].variants = settings.deviceVariants?[observation.identifier]
                    }
                }
            }
        }
        let observations = lock.withLock { slots.compactMap(\.observation) }
        Task { @MainActor [weak self] in self?.devicesChanged(observations) }
    }

    private static func describe(_ device: HIDScrollDevices.Device) -> DeviceObservation? {
        let kind: ScrollDeviceKind = device.kind == .trackpad ? .trackpad : .mouse
        guard let identifier = ScrollDeviceIdentity.key(
            kind: kind, transport: device.transport, vendorID: device.vendorID, productID: device.productID,
            serialDigest: device.serialDigest, productName: device.productName
        ) else { return nil }
        let name = device.productName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = kind == .trackpad ? localized("触控板") : localized("鼠标")
        return DeviceObservation(identifier: identifier, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? fallback, kind: kind)
    }
}
#endif
