#if os(macOS)
import CoreFoundation
import CoreGraphics
import ScrollProbeRules

/// Created, observed and torn down on one run loop.
final class ScrollSampler {
    private let reader = ScrollHIDReader()
    private var samples = ScrollSamples()
    private var tapStopped = false

    func run(seconds: CFTimeInterval) -> Bool {
        let mask = CGEventMask(1) << CGEventType.scrollWheel.rawValue
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                         eventsOfInterest: mask, callback: Self.receive, userInfo: context),
              let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            print("No active scroll observer. Check Input Monitoring permission and the interactive session.")
            return false
        }
        let loop = CFRunLoopGetCurrent()
        CFRunLoopAddSource(loop, source, .defaultMode)
        CGEvent.tapEnable(tap: tap, enable: true)
        print("Observing scroll for \(Int(seconds)) seconds. This tap does not modify events.")
        CFRunLoopRunInMode(.defaultMode, seconds, false)
        CGEvent.tapEnable(tap: tap, enable: false)
        CFRunLoopRemoveSource(loop, source, .defaultMode)
        CFMachPortInvalidate(tap)
        report()
        return true
    }

    private static func receive(
        _ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ context: UnsafeMutableRawPointer?
    ) -> Unmanaged<CGEvent>? {
        guard let context else { return Unmanaged.passUnretained(event) }
        let sampler = Unmanaged<ScrollSampler>.fromOpaque(context).takeUnretainedValue()
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            sampler.tapStopped = true
            CFRunLoopStop(CFRunLoopGetCurrent())
        case .scrollWheel:
            sampler.observe(event)
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }

    private func observe(_ event: CGEvent) {
        samples.record(sender: reader.sender(of: event),
                       continuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
                       momentum: event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0,
                       vertical: event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1) != 0
                           || event.getIntegerValueField(.scrollWheelEventDeltaAxis1) != 0,
                       horizontal: event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2) != 0
                           || event.getIntegerValueField(.scrollWheelEventDeltaAxis2) != 0)
    }

    private func report() {
        var totals: [ScrollOrigin: ScrollCounts] = [.unknown: samples.unassigned]
        for sample in samples.senders {
            totals[reader.origin(of: sample.sender), default: ScrollCounts()].add(sample.counts)
        }
        print("senderSPI=\(reader.senderAvailable) tapStopped=\(tapStopped) inputMonitoring=\(CGPreflightListenEventAccess())")
        for origin in [ScrollOrigin.mouse, .trackpad, .unknown] {
            let count = totals[origin, default: ScrollCounts()]
            print("\(origin.rawValue): total=\(count.total) continuous=\(count.continuous) discrete=\(count.discrete) momentum=\(count.momentum) vertical=\(count.vertical) horizontal=\(count.horizontal)")
        }
    }
}
#endif
