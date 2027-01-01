#if os(macOS)
import AppKit
import CoreGraphics
import MacToolsCore

@MainActor
enum MenuBarDisplays {
    static func current() -> [MenuBarDisplay] {
        let thickness = NSStatusBar.system.thickness
        return NSScreen.screens.compactMap { screen in
            guard let id = identifier(for: screen) else { return nil }
            return MenuBarDisplay(id: id, bounds: CGDisplayBounds(id), menuBarHeight: max(thickness, screen.safeAreaInsets.top))
        }
    }

    static func identifier(for screen: NSScreen?) -> UInt32? {
        (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    static func quartzFrame(of item: NSStatusItem?) -> CGRect? {
        guard let frame = item?.button?.window?.frame, !frame.isEmpty,
              let top = NSScreen.screens.first?.frame.maxY else { return nil }
        return CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
    }
}
#endif
