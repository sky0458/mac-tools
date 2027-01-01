#if os(macOS)
import AppKit

// Observes the native gesture without consuming it, including this app's own dividers.
// The local/global split follows Hidden Bar's CommandDragWatcher (MIT).
@MainActor
final class MenuBarDragMonitor {
    private var global: Any?
    private var local: Any?
    private var tracking = false
    private var completed: (() -> Void)?

    func start(completed: @escaping () -> Void) {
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
        tracking = false
    }

    private func observe(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            tracking = event.modifierFlags.contains(.command) && event.cgEvent.map { cgEvent in
                MenuBarDisplays.current().contains { $0.band.contains(cgEvent.location) }
            } == true
        } else if tracking {
            tracking = false
            completed?()
        }
    }
}
#endif
