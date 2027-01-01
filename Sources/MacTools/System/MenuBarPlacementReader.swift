#if os(macOS)
import AppKit
import CoreGraphics
import Darwin
import MacToolsCore

@MainActor
struct MenuBarPlacementReader {
    struct Snapshot {
        let displayID: UInt32
        let visible: [MenuBarPosition]
        let membership: Set<UInt32>
    }

    /// Captures one display's visible order while retaining authoritative session membership.
    func read(on displayID: UInt32) -> Snapshot? {
        let displays = MenuBarDisplays.current()
        guard displays.contains(where: { $0.id == displayID }),
              let membership = Self.menuBarMembership(),
              let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
              ) as? [[String: Any]] else { return nil }

        var visible: [MenuBarPosition] = []
        for window in windows {
            guard let id = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  membership.contains(id) else { continue }
            guard let pid = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let info = window[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: info as CFDictionary), !frame.isEmpty,
                  frame.minX.isFinite, frame.maxX.isFinite else { return nil }
            guard MenuBarDisplay.containing(frame, among: displays)?.id == displayID else { continue }
            visible.append(MenuBarPosition(id: id, pid: pid, minX: Double(frame.minX), maxX: Double(frame.maxX)))
        }
        guard Set(visible.map(\.id)).count == visible.count else { return nil }
        return Snapshot(displayID: displayID, visible: visible, membership: membership)
    }

    func bounds(of position: MenuBarPosition) -> CGRect? {
        bounds(ofWindow: position.id, owner: position.pid, requireVisible: false)
    }

    func activationPoint(for item: MenuBarTextItem) -> CGPoint? {
        guard contains(item.id), let frame = bounds(ofWindow: item.id, owner: item.pid, requireVisible: true),
              MenuBarDisplay.containing(frame, among: MenuBarDisplays.current())?.id == item.displayID else { return nil }
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    func contains(_ id: UInt32) -> Bool { Self.menuBarMembership()?.contains(id) == true }

    private func bounds(ofWindow id: UInt32, owner pid: Int32, requireVisible: Bool) -> CGRect? {
        guard let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
              let window = windows.first(where: {
                  ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == id
                      && ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid
                      && (!requireVisible || ($0[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true)
              }),
              let info = window[kCGWindowBounds as String] as? [String: Any],
              let frame = CGRect(dictionaryRepresentation: info as CFDictionary),
              !frame.isEmpty, frame.midY.isFinite, frame.minX.isFinite, frame.maxX.isFinite else { return nil }
        return frame
    }

    nonisolated static func menuBarMembership() -> Set<UInt32>? {
        typealias Connection = @convention(c) () -> Int32
        typealias MenuBarList = @convention(c) (
            Int32, Int32, Int32, UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<Int32>?
        ) -> Int32
        guard let framework = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
                                     RTLD_LAZY | RTLD_LOCAL) else { return nil }
        defer { dlclose(framework) }
        guard let connectionSymbol = dlsym(framework, "CGSMainConnectionID"),
              let listSymbol = dlsym(framework, "CGSGetProcessMenuBarWindowList") else { return nil }

        let connection = unsafeBitCast(connectionSymbol, to: Connection.self)()
        guard connection != 0 else { return nil }
        let read = unsafeBitCast(listSymbol, to: MenuBarList.self)
        var ids = [UInt32](repeating: 0, count: 512)
        var count: Int32 = 0
        let status = ids.withUnsafeMutableBufferPointer {
            read(connection, 0, Int32($0.count), $0.baseAddress, &count)
        }
        guard status == 0, count > 0, Int(count) < ids.count else { return nil }
        let result = Set(ids.prefix(Int(count)))
        return result.count == Int(count) && !result.contains(0) ? result : nil
    }
}
#endif
