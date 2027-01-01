#if os(macOS)
import Foundation
import os

/// Records timing boundaries for Instruments with no document or input data.
@MainActor
enum PerformanceTrace {
    private static let signposter = OSSignposter(logger: Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "MacTools", category: "Performance"
    ))

    static func mark(_ name: StaticString) { signposter.emitEvent(name) }

    static func begin(_ name: StaticString) -> OSSignpostIntervalState? {
        guard signposter.isEnabled else { return nil }
        return signposter.beginInterval(name, id: signposter.makeSignpostID())
    }

    static func end(_ name: StaticString, _ state: OSSignpostIntervalState?) {
        if let state { signposter.endInterval(name, state) }
    }
}
#endif
