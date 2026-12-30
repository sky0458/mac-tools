#if os(macOS)
import AppKit
import CoreGraphics
import Darwin
import ProbeRules

@MainActor
struct MenuBarReader {
    struct Reading {
        let windowListAvailable: Bool
        let candidateCount: Int
        let candidatesContainBothFixtures: Bool
        let screenCount: Int
        let fixtureDisplayHasNotch: Bool?
        let fixtures: FixturePair?
    }

    private struct Window {
        let id: UInt32
        let owner: Int32
        let layer: Int32
        let frame: CGRect

        init?(_ info: [String: Any]) {
            guard let id = info[kCGWindowNumber as String] as? NSNumber,
                  let owner = info[kCGWindowOwnerPID as String] as? NSNumber,
                  let layer = info[kCGWindowLayer as String] as? NSNumber,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  !frame.isEmpty else { return nil }
            self.id = id.uint32Value
            self.owner = owner.int32Value
            self.layer = layer.int32Value
            self.frame = frame
        }
    }

    func read(movingID: UInt32?, anchorID: UInt32?) -> Reading {
        let screens = NSScreen.screens
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else {
            return Reading(
                windowListAvailable: false, candidateCount: 0, candidatesContainBothFixtures: false,
                screenCount: screens.count, fixtureDisplayHasNotch: nil, fixtures: nil
            )
        }
        let windows = list.compactMap(Window.init)
        let statusLevel = CGWindowLevelForKey(.statusWindow)
        let candidateCount = windows.filter { $0.layer == statusLevel }.count
        guard let movingID, let anchorID, movingID != anchorID,
              let moving = windows.first(where: { $0.id == movingID && $0.owner == getpid() }),
              let anchor = windows.first(where: { $0.id == anchorID && $0.owner == getpid() }),
              (moving.frame.minY...moving.frame.maxY).contains(anchor.frame.midY),
              (anchor.frame.minY...anchor.frame.maxY).contains(moving.frame.midY),
              moving.frame.intersection(anchor.frame).isEmpty, moving.frame.midX != anchor.frame.midX else {
            return Reading(
                windowListAvailable: true, candidateCount: candidateCount, candidatesContainBothFixtures: false,
                screenCount: screens.count, fixtureDisplayHasNotch: nil, fixtures: nil
            )
        }

        let matchingScreens = screens.compactMap { screen -> (UInt32, Bool)? in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { return nil }
            let id = number.uint32Value
            let display = CGDisplayBounds(id)
            guard display.contains(moving.frame), display.contains(anchor.frame) else { return nil }
            return (id, screen.safeAreaInsets.top > 0)
        }
        let screen = matchingScreens.count == 1 ? matchingScreens.first : nil
        let pair = screen.map {
            FixturePair(movingID: moving.id, anchorID: anchor.id, displayID: $0.0,
                        movingIsLeft: moving.frame.midX < anchor.frame.midX)
        }
        return Reading(
            windowListAvailable: true, candidateCount: candidateCount,
            candidatesContainBothFixtures: moving.layer == statusLevel && anchor.layer == statusLevel,
            screenCount: screens.count, fixtureDisplayHasNotch: screen?.1, fixtures: pair
        )
    }

    /// This optional, read-only probe detects whether the reference system interface still enumerates the fixtures.
    func readPrivateInventory(movingID: UInt32?, anchorID: UInt32?) -> String {
        typealias Connection = @convention(c) () -> Int32
        typealias MenuBarList = @convention(c) (
            Int32, Int32, Int32, UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<Int32>?
        ) -> Int32

        guard let framework = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
                                     RTLD_LAZY | RTLD_LOCAL) else {
            return "CGS：无法加载 SkyLight。"
        }
        defer { dlclose(framework) }
        guard let connectionSymbol = dlsym(framework, "CGSMainConnectionID"),
              let listSymbol = dlsym(framework, "CGSGetProcessMenuBarWindowList") else {
            return "CGS：缺少读取符号。"
        }
        let connection = unsafeBitCast(connectionSymbol, to: Connection.self)()
        guard connection != 0 else { return "CGS：窗口服务器连接不可用。" }
        let list = unsafeBitCast(listSymbol, to: MenuBarList.self)
        var windows = [UInt32](repeating: 0, count: 512)
        var count: Int32 = 0
        let status = windows.withUnsafeMutableBufferPointer { buffer in
            list(connection, 0, Int32(buffer.count), buffer.baseAddress, &count)
        }
        guard status == 0, count >= 0, Int(count) <= windows.count else {
            return "CGS：读取失败或结果超出缓冲范围（错误码 \(status)）。"
        }
        let ids = windows.prefix(Int(count))
        let fixturesFound = Set([movingID, anchorID].compactMap { $0 }).filter { ids.contains($0) }.count
        let limit = Int(count) == windows.count ? "（已达采样上限）" : ""
        return "CGS：\(count) 项\(limit)，命中本样机 \(fixturesFound)/2。"
    }
}
#endif
