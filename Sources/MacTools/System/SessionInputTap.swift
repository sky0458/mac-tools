#if os(macOS)
import CoreFoundation
import CoreGraphics
import Dispatch
import Foundation

/// One active event tap. Control changes synchronize through a short lock.
/// The transform runs exclusively on its tap thread and never waits for that lock.
final class SessionInputTap: @unchecked Sendable {
    typealias Transform = @Sendable (CGEventType, CGEvent) -> Bool

    enum Status: Sendable {
        case running
        case ended(StopReason)
    }

    enum StopReason: Equatable, Sendable {
        case requested
        case unavailable
        case stoppedBySystem
    }

    private let mask: CGEventMask
    private var transform: Transform
    private let report: @Sendable (Status) -> Void
    private let lock = NSLock()
    private var stopped = false
    private var loop: CFRunLoop?
    private var systemDisabled = false
    #if MAC_TOOLS_TAP_TIMING
    private var timings = TapLatencySamples()
    #endif

    init(
        mask: CGEventMask,
        transform: @escaping Transform,
        report: @escaping @Sendable (Status) -> Void
    ) {
        self.mask = mask
        self.transform = transform
        self.report = report
    }

    func start() {
        let thread = Thread { [self] in
            report(.ended(run()))
            #if MAC_TOOLS_TAP_TIMING
            timings.report()
            #endif
        }
        thread.name = "MacTools Session Input"
        thread.start()
    }

    func update(_ transform: @escaping Transform) {
        lock.withLock { self.transform = transform }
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

    private func run() -> StopReason {
        let currentLoop = CFRunLoopGetCurrent()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let tap = Unmanaged<SessionInputTap>.fromOpaque(context).takeUnretainedValue()
                #if MAC_TOOLS_TAP_TIMING
                let start = DispatchTime.now().uptimeNanoseconds
                #endif
                let passed = tap.receive(type, event)
                #if MAC_TOOLS_TAP_TIMING
                tap.timings.record(DispatchTime.now().uptimeNanoseconds - start, type: type, passed: passed)
                #endif
                return passed ? Unmanaged.passUnretained(event) : nil
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return .unavailable
        }
        defer { CFMachPortInvalidate(tap) }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        else {
            return .unavailable
        }
        let shouldStart = lock.withLock {
            guard !stopped else { return false }
            loop = currentLoop
            return true
        }
        guard shouldStart else { return .requested }
        defer { lock.withLock { loop = nil } }
        CFRunLoopAddSource(currentLoop, source, .defaultMode)
        defer { CFRunLoopRemoveSource(currentLoop, source, .defaultMode) }
        CGEvent.tapEnable(tap: tap, enable: true)
        defer { CGEvent.tapEnable(tap: tap, enable: false) }
        guard CGEvent.tapIsEnabled(tap: tap) else {
            return .unavailable
        }
        report(.running)
        CFRunLoopRun()
        if systemDisabled { return .stoppedBySystem }
        return lock.withLock { stopped ? .requested : .stoppedBySystem }
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            systemDisabled = true
            CFRunLoopStop(CFRunLoopGetCurrent())
            return true
        }
        guard lock.try() else { return true }
        defer { lock.unlock() }
        return stopped || transform(type, event)
    }
}
#endif
