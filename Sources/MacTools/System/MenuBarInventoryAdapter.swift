#if os(macOS)
import AppKit
import CoreGraphics
import Darwin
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

    /// Reads text metadata on demand using the menu bar's current system owner.
    func inventory() async -> [MenuBarTextItem]? {
        let displays = MenuBarDisplays.current()
        if MenuBarAccessibilityInventory.usesAgent {
            guard let read = await MenuBarAccessibilityInventory().read(displays: displays) else { return nil }
            return Self.textItems(from: read.items)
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

    static func textItems(from items: [MenuBarAccessibilityInventory.Item]) -> [MenuBarTextItem] {
        let ordered = items.filter { $0.pid != getpid() }.sorted {
            ($0.display, $0.frame.minX, $0.pid) < ($1.display, $1.frame.minX, $1.pid)
        }
        var names: [Int32: (String?, Date?)] = [:]
        return ordered.enumerated().map { index, row in
            if names[row.pid] == nil {
                let app = NSRunningApplication(processIdentifier: row.pid)
                names[row.pid] = (app?.localizedName, app?.launchDate)
            }
            let (name, launched) = names[row.pid] ?? (nil, nil)
            return MenuBarTextItem(id: UInt32(index + 1), pid: row.pid, appName: name, title: row.title,
                                   bundleID: row.bundle, displayID: row.display, minX: Double(row.frame.minX),
                                   ownerStartedAt: launched, accessibilityFrame: row.frame, isInputSourceMenu: row.isInputSourceMenu)
        }
    }

    private nonisolated static func capture(displays: [MenuBarDisplay]) -> [Metadata]? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let level = CGWindowLevelForKey(.statusWindow)
        let membership = MenuBarPlacementReader.menuBarMembership()
        return windows.compactMap { window in
            guard let id = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  membership?.contains(id) ?? ((window[kCGWindowLayer as String] as? NSNumber)?.int32Value == level),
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
