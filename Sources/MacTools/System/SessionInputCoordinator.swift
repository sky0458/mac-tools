#if os(macOS)
import CoreGraphics

/// Routes both input features through the same session tap and replaces a changed mask after teardown.
@MainActor
final class SessionInputCoordinator {
    enum Feature {
        case scroll
        case keyboard
    }

    enum Status {
        case running
        case unavailable
        case stoppedBySystem
    }

    private struct Subscription {
        let mask: CGEventMask
        let transform: SessionInputTap.Transform
        let report: @MainActor (Status) -> Void
    }

    private var scroll: Subscription?
    private var keyboard: Subscription?
    private var tap: SessionInputTap?
    private var installedMask: CGEventMask = 0
    private var generation: UInt64 = 0
    private var stopping = false
    private var running = false

    func register(
        _ feature: Feature, events: [CGEventType], transform: @escaping SessionInputTap.Transform,
        report: @escaping @MainActor (Status) -> Void
    ) {
        let mask = events.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let subscription = Subscription(mask: mask, transform: transform, report: report)
        switch feature {
        case .scroll: scroll = subscription
        case .keyboard: keyboard = subscription
        }
        synchronize()
        if running { report(.running) }
    }

    func unregister(_ feature: Feature) {
        switch feature {
        case .scroll: scroll = nil
        case .keyboard: keyboard = nil
        }
        synchronize()
    }

    private func synchronize() {
        guard !stopping else { return }
        let mask = (scroll?.mask ?? 0) | (keyboard?.mask ?? 0)
        let scrollTransform = scroll?.transform
        let keyboardTransform = keyboard?.transform
        let route: SessionInputTap.Transform = { type, event in
            if type == .scrollWheel, let scrollTransform { _ = scrollTransform(type, event) }
            return keyboardTransform?(type, event) ?? true
        }

        if let tap {
            if installedMask == mask {
                tap.update(route)
            } else {
                running = false
                stopping = true
                tap.stop()
            }
            return
        }
        guard mask != 0 else { return }
        generation &+= 1
        let current = generation
        let tap = SessionInputTap(mask: mask, transform: route) { [weak self] status in
            Task { @MainActor in self?.receive(status, generation: current) }
        }
        self.tap = tap
        installedMask = mask
        tap.start()
    }

    private func receive(_ status: SessionInputTap.Status, generation: UInt64) {
        guard generation == self.generation, tap != nil else { return }
        switch status {
        case .running:
            guard !stopping else { return }
            running = true
            scroll?.report(.running)
            keyboard?.report(.running)
        case .ended(let reason):
            tap = nil
            installedMask = 0
            running = false
            let requestedReplacement = stopping && reason == .unavailable
            stopping = false
            if requestedReplacement || reason == .requested {
                synchronize()
                return
            }
            let scrollReport = scroll?.report
            let keyboardReport = keyboard?.report
            scroll = nil
            keyboard = nil
            let failure: Status = reason == .unavailable ? .unavailable : .stoppedBySystem
            scrollReport?(failure)
            keyboardReport?(failure)
        }
    }
}
#endif
