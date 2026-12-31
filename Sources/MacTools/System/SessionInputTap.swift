#if os(macOS)
import CoreFoundation
import CoreGraphics
import Foundation

/// One active event tap. Control changes synchronize through a short lock.
/// The transform runs exclusively on its tap thread and never waits for that lock.
final class SessionInputTap: @unchecked Sendable {
    enum Status: Sendable {
        case running
        case unavailable
        case stoppedBySystem
    }

    private let mask: CGEventMask
    private let transform: @Sendable (CGEventType, CGEvent) -> Void
    private let report: @Sendable (Status) -> Void
    private let lock = NSLock()
    private var stopped = false
    private var loop: CFRunLoop?

    init(
        events: [CGEventType],
        transform: @escaping @Sendable (CGEventType, CGEvent) -> Void,
        report: @escaping @Sendable (Status) -> Void
    ) {
        mask = events.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        self.transform = transform
        self.report = report
    }

    func start() {
        let thread = Thread { [self] in run() }
        thread.name = "MacTools Session Input"
        thread.start()
    }

    /// Stops new transforms before requesting that the worker remove its port.
    func stop() {
        let loop = lock.withLock {
            stopped = true
            return self.loop
        }
        if let loop {
            CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) {
                CFRunLoopStop(CFRunLoopGetCurrent())
            }
            CFRunLoopWakeUp(loop)
        }
    }

    private func run() {
        let currentLoop = CFRunLoopGetCurrent()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, context in
                if let context {
                    Unmanaged<SessionInputTap>.fromOpaque(context).takeUnretainedValue().receive(type, event)
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            report(.unavailable)
            return
        }
        defer { CFMachPortInvalidate(tap) }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        else {
            report(.unavailable)
            return
        }
        let shouldStart = lock.withLock {
            guard !stopped else { return false }
            loop = currentLoop
            return true
        }
        guard shouldStart else { return }
        defer { lock.withLock { loop = nil } }
        CFRunLoopAddSource(currentLoop, source, .defaultMode)
        defer { CFRunLoopRemoveSource(currentLoop, source, .defaultMode) }
        CGEvent.tapEnable(tap: tap, enable: true)
        defer { CGEvent.tapEnable(tap: tap, enable: false) }
        guard CGEvent.tapIsEnabled(tap: tap) else {
            report(.unavailable)
            return
        }
        report(.running)
        CFRunLoopRun()
        if lock.withLock({ !stopped }) { report(.stoppedBySystem) }
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            CFRunLoopStop(CFRunLoopGetCurrent())
            return
        }
        guard lock.try() else { return }
        defer { lock.unlock() }
        if !stopped { transform(type, event) }
    }
}
#endif
