#if os(macOS)
import CoreFoundation
import CoreGraphics
import HIDScrollDevices
import ScrollProbeRules
import SessionTapProbe

/// Created, observed and torn down on one run loop.
final class ScrollSampler {
    private let reader = HIDScrollDevices()
    private var samples = ScrollSamples()
    func run(seconds: CFTimeInterval) -> Bool {
        print("Observing scroll for \(Int(seconds)) seconds. This tap does not modify events.")
        let result = ListenOnlySession.capture(events: [.scrollWheel], seconds: seconds) { _, event in
            self.observe(event)
        }
        guard result != .unavailable else {
            print("No active scroll observer. Check Input Monitoring permission and the interactive session.")
            return false
        }
        report(result)
        return true
    }

    private func observe(_ event: CGEvent) {
        samples.record(sender: reader.withEvent(event) { $0.sender } ?? 0,
                       continuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
                       momentum: event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0,
                       vertical: event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1) != 0
                           || event.getIntegerValueField(.scrollWheelEventDeltaAxis1) != 0,
                       horizontal: event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2) != 0
                           || event.getIntegerValueField(.scrollWheelEventDeltaAxis2) != 0)
    }

    private func report(_ result: ProbeTapResult) {
        var totals: [ScrollOrigin: ScrollCounts] = [.unknown: samples.unassigned]
        for sample in samples.senders {
            let origin: ScrollOrigin = switch HIDScrollDevices.kind(of: sample.sender) {
            case .mouse: .mouse
            case .trackpad: .trackpad
            case .unknown: .unknown
            }
            totals[origin, default: ScrollCounts()].add(sample.counts)
        }
        print("senderSPI=\(reader.senderAvailable) tap=\(result.rawValue) inputMonitoring=\(CGPreflightListenEventAccess())")
        for origin in [ScrollOrigin.mouse, .trackpad, .unknown] {
            let count = totals[origin, default: ScrollCounts()]
            print("\(origin.rawValue): total=\(count.total) continuous=\(count.continuous) discrete=\(count.discrete) momentum=\(count.momentum) vertical=\(count.vertical) horizontal=\(count.horizontal)")
        }
    }
}
#endif
