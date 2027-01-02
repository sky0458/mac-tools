#if os(macOS)
import AppKit
import ApplicationServices
import Darwin
import MacToolsCore
import os

// MenuBarAgent ownership and AXExtrasMenuBar fallback adapted from Hidden Bar (MIT).
struct MenuBarAccessibilityInventory {
    struct Item: Equatable, Sendable {
        let pid: Int32
        let bundle: String?
        let title: String?
        let frame: CGRect
        let display: UInt32
        let systemControl: Bool
        let isInputSourceMenu: Bool
    }

    struct Reading: Sendable {
        let items: [Item]
    }

    private struct RunningApp: Sendable {
        let pid: Int32
        let bundle: String?
    }

    static var usesAgent: Bool { ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 }
    static let agentBundle = "com.apple.MenuBarAgent"

    @MainActor
    func read(displays: [MenuBarDisplay], anchors: [CGRect] = [], allowApplicationFallback: Bool = true) async -> Reading? {
        guard AXIsProcessTrusted(), !displays.isEmpty else { return nil }
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> RunningApp? in
            guard !app.isTerminated, app.processIdentifier > 0,
                  !["xpc", "appex"].contains(app.bundleURL?.pathExtension ?? "") else { return nil }
            return RunningApp(pid: app.processIdentifier, bundle: app.bundleIdentifier)
        }
        let agent = NSRunningApplication.runningApplications(withBundleIdentifier: Self.agentBundle).first?.processIdentifier
        return await Task.detached(priority: .userInitiated) {
            if let agent, let items = Self.readAgent(agent, apps: apps, displays: displays, anchors: anchors), !items.isEmpty {
                if !allowApplicationFallback || (items.contains(where: { $0.pid == getpid() })
                    && items.contains(where: { $0.pid != getpid() && !$0.systemControl })) {
                    return Reading(items: items)
                }
                let extras = Self.readApps(apps, displays: displays)
                return Reading(items: Self.merging(items, extras))
            }
            guard allowApplicationFallback else { return nil }
            return Reading(items: Self.readApps(apps, displays: displays))
        }.value
    }

    private static func readAgent(_ pid: Int32, apps: [RunningApp], displays: [MenuBarDisplay], anchors: [CGRect]) -> [Item]? {
        let byPID = Dictionary(apps.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let agent = RunningApp(pid: pid, bundle: agentBundle)
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.15)
        guard let windows = children(of: application, attribute: kAXWindowsAttribute) else { return nil }
        var bars: [UInt32: (anchorMatches: Int, items: [Item])] = [:]
        for window in windows {
            var rows: [UInt32: [Item]] = [:]
            for element in children(of: window) ?? [] {
                guard let frame = frame(of: element), let display = MenuBarDisplay.containing(frame, among: displays) else { continue }
                let contents = children(of: element) ?? []
                let ownerPID = contents.lazy.compactMap(Self.owner).first { $0 != pid } ?? pid
                let source = ownerPID == pid ? agent : (byPID[ownerPID] ?? RunningApp(pid: ownerPID, bundle: nil))
                let item = makeItem(element, child: contents.first, app: source, frame: frame, display: display.id)
                if rows[display.id]?.contains(where: { samePosition($0, item) }) != true {
                    rows[display.id, default: []].append(item)
                }
            }
            for (display, items) in rows {
                // MenuBarAgent can expose copies from other Spaces on the same display.
                // Prefer the surface whose owned controls match the actual status-item windows.
                let matches = items.count { item in
                    item.pid == getpid() && anchors.contains { item.frame.intersects($0) }
                }
                if let previous = bars[display], (previous.anchorMatches, previous.items.count) >= (matches, items.count) { continue }
                bars[display] = (matches, items)
            }
        }
        return bars.values.flatMap(\.items)
    }

    private static func readApps(_ apps: [RunningApp], displays: [MenuBarDisplay]) -> [Item] {
        let workers = min(6, apps.count)
        guard workers > 0 else { return [] }
        let result = OSAllocatedUnfairLock(initialState: [Item]())
        DispatchQueue.concurrentPerform(iterations: workers) { worker in
            let rows = stride(from: worker, to: apps.count, by: workers).flatMap { index in
                let app = apps[index]
                let application = AXUIElementCreateApplication(app.pid)
                AXUIElementSetMessagingTimeout(application, 0.08)
                guard let bar = attribute("AXExtrasMenuBar", of: application),
                      CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [Item]() }
                return (children(of: bar as! AXUIElement) ?? []).compactMap { element in
                    guard let frame = frame(of: element),
                          let display = MenuBarDisplay.containing(frame, among: displays) else { return nil }
                    return makeItem(element, child: nil, app: app, frame: frame, display: display.id)
                }
            }
            result.withLock { $0.append(contentsOf: rows) }
        }
        return result.withLock { $0 }
    }

    private static func makeItem(_ element: AXUIElement, child: AXUIElement?, app: RunningApp,
                                 frame: CGRect, display: UInt32) -> Item {
        let inputSourceOwner = MenuBarTextItem.isInputSourceMenuOwner(app.bundle)
        let system = app.bundle == agentBundle || app.bundle == "com.apple.controlcenter" || inputSourceOwner
        let title = string(kAXTitleAttribute, of: element)
        let identifier = system ? (child.flatMap { string(kAXIdentifierAttribute, of: $0) }
            ?? string(kAXIdentifierAttribute, of: element)) : nil
        return Item(pid: app.pid, bundle: app.bundle,
                    title: system ? systemTitle(identifier,
                                                fallback: title ?? string(kAXDescriptionAttribute, of: element)) : title,
                    frame: frame, display: display, systemControl: system,
                    isInputSourceMenu: inputSourceOwner || identifier == "com.apple.menuextra.textinput")
    }

    private static func systemTitle(_ identifier: String?, fallback: String?) -> String? {
        switch identifier {
        case "com.apple.menuextra.clock": return "Clock"
        case "com.apple.menuextra.controlcenter": return "BentoBox"
        default:
            return fallback ?? identifier?.split(separator: ".").last.map(String.init)
        }
    }

    private static func merging(_ agent: [Item], _ extras: [Item]) -> [Item] {
        let attributed = agent.filter { item in
            item.bundle != agentBundle || !extras.contains { !$0.systemControl && sameLocation($0, item) }
        }
        return attributed + extras.filter { item in !attributed.contains(where: { samePosition($0, item) }) }
    }

    private static func samePosition(_ lhs: Item, _ rhs: Item) -> Bool {
        lhs.pid == rhs.pid && sameLocation(lhs, rhs)
    }

    private static func sameLocation(_ lhs: Item, _ rhs: Item) -> Bool {
        lhs.display == rhs.display
            && abs(lhs.frame.midX - rhs.frame.midX) <= 1 && abs(lhs.frame.midY - rhs.frame.midY) <= 1
    }

    static func owner(of element: AXUIElement) -> Int32? {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success && pid > 0 ? pid : nil
    }

    static func children(of element: AXUIElement, attribute name: String = kAXChildrenAttribute) -> [AXUIElement]? {
        guard let children = attribute(name, of: element) as? [AXUIElement] else { return nil }
        for child in children { AXUIElementSetMessagingTimeout(child, 0.15) }
        return children
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let positionValue = attribute(kAXPositionAttribute, of: element),
              let sizeValue = attribute(kAXSizeAttribute, of: element),
              CFGetTypeID(positionValue) == AXValueGetTypeID(), CFGetTypeID(sizeValue) == AXValueGetTypeID() else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size), size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: position, size: size)
    }

    private static func string(_ name: String, of element: AXUIElement) -> String? {
        (attribute(name, of: element) as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}
#endif
