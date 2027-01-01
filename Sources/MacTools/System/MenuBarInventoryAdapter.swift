#if os(macOS)
import AppKit
import CoreGraphics
import MacToolsCore

@MainActor
struct MenuBarInventoryAdapter {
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
        let displays = MenuBarDisplays.current()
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

    private nonisolated static func capture(displays: [MenuBarDisplay]) -> [Metadata]? {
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
                  let display = MenuBarDisplay.containing(frame, among: displays) else { return nil }
            return Metadata(window: id, pid: pid, owner: window[kCGWindowOwnerName as String] as? String,
                            name: window[kCGWindowName as String] as? String, display: display.id, x: Double(frame.minX))
        }
    }
}
#endif
