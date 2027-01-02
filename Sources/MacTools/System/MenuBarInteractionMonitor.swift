#if os(macOS)
import AppKit
import CoreGraphics
import MacToolsCore

/// Observes the expanded bar without intercepting pointer events.
@MainActor
final class MenuBarInteractionMonitor {
    private var display: MenuBarDisplay?
    private var appKitBand = CGRect.null
    private var wasHovering = false
    private var global: Any?
    private var local: Any?
    private var onHoverChanged: (() -> Void)?

    private var isHovering: Bool { appKitBand.contains(NSEvent.mouseLocation) }
    var isUsingMenuOrDragging: Bool { display.map(Self.isUsingMenuOrDragging(on:)) == true }

    func start(on display: MenuBarDisplay, onHoverChanged: @escaping () -> Void) {
        guard self.display == nil else { return }
        self.display = display
        appKitBand = Self.appKitBand(for: display)
        wasHovering = isHovering
        self.onHoverChanged = onHoverChanged
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        global = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }
        local = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            MainActor.assumeIsolated { self?.pointerMoved() }
            return event
        }
    }

    func sampleHover() -> Bool {
        wasHovering = isHovering
        return wasHovering
    }

    func stop() {
        if let global { NSEvent.removeMonitor(global) }
        if let local { NSEvent.removeMonitor(local) }
        global = nil
        local = nil
        display = nil
        appKitBand = .null
        onHoverChanged = nil
    }

    static func isInteracting(on display: MenuBarDisplay) -> Bool {
        appKitBand(for: display).contains(NSEvent.mouseLocation) || isUsingMenuOrDragging(on: display)
    }

    private func pointerMoved() {
        let hovering = isHovering
        guard hovering != wasHovering else { return }
        wasHovering = hovering
        onHoverChanged?()
    }

    private static func appKitBand(for display: MenuBarDisplay) -> CGRect {
        guard let top = NSScreen.screens.first?.frame.maxY else { return .null }
        let band = display.band
        return CGRect(x: band.minX, y: top - band.maxY, width: band.width, height: band.height)
    }

    // Native menus have a popup window layer and hang from the band. Window titles and images are unnecessary.
    private static func isUsingMenuOrDragging(on display: MenuBarDisplay) -> Bool {
        if CGEventSource.buttonState(.combinedSessionState, button: .left)
            || CGEventSource.buttonState(.combinedSessionState, button: .right) { return true }
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return false }
        let popupLayer = Int(CGWindowLevelForKey(.popUpMenuWindow))
        return windows.contains { window in
            guard window[kCGWindowLayer as String] as? Int == popupLayer,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
            return display.hasAttachedMenu(frame)
        }
    }
}
#endif
