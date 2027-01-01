#if os(macOS)
import AppKit
import CoreGraphics
import MacToolsCore

@MainActor
struct MenuBarInventoryAdapter {
    private struct Display: Sendable {
        let id: UInt32
        let menuBand: CGRect
    }

    private struct Metadata: Sendable {
        let window: UInt32
        let pid: Int32
        let owner: String?
        let name: String?
        let display: UInt32
        let x: Double
    }

    /// Reads text metadata on demand. The public status layer is a candidate list.
    func inventory() async -> [MenuBarTextItem]? {
        let thickness = NSStatusBar.system.thickness
        let displays = NSScreen.screens.compactMap { screen -> Display? in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { return nil }
            let id = number.uint32Value
            let bounds = CGDisplayBounds(id)
            let height = min(bounds.height, max(thickness, screen.safeAreaInsets.top))
            return Display(id: id, menuBand: CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: height))
        }
        let metadata = await Task.detached(priority: .userInitiated) { Self.capture(displays: displays) }.value
        guard let metadata else { return nil }

        var applications: [Int32: (String?, String?, Date?)] = [:]
        return metadata.map { row in
            if applications[row.pid] == nil {
                let application = NSRunningApplication(processIdentifier: row.pid)
                applications[row.pid] = (application?.localizedName, application?.bundleIdentifier, application?.launchDate)
            }
            let (appName, bundle, launched) = applications[row.pid] ?? (nil, nil, nil)
            return MenuBarTextItem(id: row.window, pid: row.pid, appName: appName ?? row.owner,
                                   title: row.name, bundleID: bundle, displayID: row.display, minX: row.x,
                                   ownerStartedAt: launched)
        }
    }

    private nonisolated static func capture(displays: [Display]) -> [Metadata]? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let level = CGWindowLevelForKey(.statusWindow)
        return windows.compactMap { window in
            guard (window[kCGWindowLayer as String] as? NSNumber)?.int32Value == level,
                  let id = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  !frame.isEmpty, frame.midX.isFinite, frame.midY.isFinite else { return nil }
            let center = CGPoint(x: frame.midX, y: frame.midY)
            let matching = displays.filter { $0.menuBand.contains(center) }
            guard matching.count == 1, let display = matching.first else { return nil }
            return Metadata(window: id, pid: pid, owner: window[kCGWindowOwnerName as String] as? String,
                            name: window[kCGWindowName as String] as? String, display: display.id, x: Double(frame.minX))
        }
    }
}
#endif
