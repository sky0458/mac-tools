#if os(macOS) && MAC_TOOLS_TAP_TIMING
import CoreGraphics
import Foundation
import os

/// Optional release-build instrumentation. Only the tap thread touches these fixed buffers.
struct TapLatencySamples {
    private struct Ring {
        private var durations = Array(repeating: UInt64(0), count: 65_536)
        private var next = 0
        private var count = 0

        mutating func append(_ nanoseconds: UInt64) {
            durations[next] = nanoseconds
            next += 1
            if next == durations.count { next = 0 }
            if count < durations.count { count += 1 }
        }

        func report(_ category: String, to log: Logger) {
            guard count > 0 else { return }
            let ordered = durations.prefix(count).sorted()
            let p95 = ordered[(count * 95 + 99) / 100 - 1]
            let p99 = ordered[(count * 99 + 99) / 100 - 1]
            log.notice("Tap timing \(category, privacy: .public) samples=\(count, privacy: .public) p95_ns=\(p95, privacy: .public) p99_ns=\(p99, privacy: .public)")
        }
    }

    private var scrolling = Ring()
    private var session = Ring()
    private var replaced = Ring()

    mutating func record(_ nanoseconds: UInt64, type: CGEventType, passed: Bool) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput: break
        case .scrollWheel: scrolling.append(nanoseconds)
        default:
            if passed { session.append(nanoseconds) }
            else { replaced.append(nanoseconds) }
        }
    }

    func report() {
        let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "MacTools", category: "Input Performance")
        scrolling.report("scrolling", to: log)
        session.report("session", to: log)
        replaced.report("replaced", to: log)
    }
}
#endif
