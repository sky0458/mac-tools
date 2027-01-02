#if os(macOS)
import AppKit

// Observes the native gesture without consuming it, including this app's own dividers.
// The local/global split follows Hidden Bar's CommandDragWatcher (MIT).
@MainActor
final class MenuBarDragMonitor {
    private var global: Any?
    private var local: Any?
    private var origin: CGPoint?
    private var completed: ((CGPoint) -> Void)?

    func start(completed: @escaping (CGPoint) -> Void) {
        guard self.completed == nil else { return }
        self.completed = completed
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp]
        global = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            MainActor.assumeIsolated { self?.observe(event) }
        }
        local = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            MainActor.assumeIsolated { self?.observe(event) }
            return event
        }
    }

    func stop() {
        if let global { NSEvent.removeMonitor(global) }
        if let local { NSEvent.removeMonitor(local) }
        global = nil
        local = nil
        completed = nil
        origin = nil
    }

    private func observe(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            origin = nil
            guard event.modifierFlags.contains(.command), let point = event.cgEvent?.location,
                  MenuBarDisplays.current().contains(where: { $0.band.contains(point) }) else { return }
            origin = point
        } else if let from = origin {
            origin = nil
            guard let to = event.cgEvent?.location, hypot(to.x - from.x, to.y - from.y) >= 3 else { return }
            completed?(from)
        }
    }
}
#endif
