#if os(macOS)
import AppKit
import CoreFoundation
import CoreGraphics

@MainActor
enum NotesDisplayAdapter {
    struct Display {
        let id: String
        let visibleBounds: CGRect
    }

    static func available() -> [Display] {
        NSScreen.screens.map { Display(id: identifier(for: $0), visibleBounds: $0.visibleFrame) }
    }

    static func identifier(for screen: NSScreen) -> String {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        let id = number?.uint32Value ?? 0
        if let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
           let value = CFUUIDCreateString(nil, uuid) {
            return value as String
        }
        return "display-\(id)"
    }
}
#endif
