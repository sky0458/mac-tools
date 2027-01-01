#if os(macOS)
import AppKit
import Darwin
import MacToolsCore

/// Temporarily collapses a user-placed item behind an app-owned divider.
@MainActor
final class MenuBarShelvingHandler {
    weak var entrance: NSStatusItem?
    private var divider: NSStatusItem?
    private var target: MenuBarTextItem?
    private var generation = 0
    private var applying = false
    private var shelved = false
    private var screenObserver: (any NSObjectProtocol)?
    private var spaceObserver: (any NSObjectProtocol)?
    private let reader = MenuBarPlacementReader()
    private let accessibility = AccessibilityAdapter()
    private let preferences = MenuBarPreferences(repository: SettingsFile.repository())

    var onShelvingChanged: ((Bool) -> Void)?

    func prepare(_ item: MenuBarTextItem) -> String {
        guard divider == nil else { return localized("先恢复或取消上一次收纳。") }
        guard enabledByUser else { return localized("请在设置中启用菜单栏管理。") }
        guard accessibility.granted else { return localized("请先在设置中授权辅助功能。") }
        guard !item.isKnownLocked, item.pid != getpid(), !isSystemItem(item.bundleID) else {
            return localized("系统项目和本应用的入口不能收纳。")
        }
        guard let snapshot = reader.read(on: item.displayID), verifiedTarget(item, in: snapshot) != nil,
              let entranceID = windowID(entrance),
              snapshot.visible.contains(where: { $0.id == entranceID && $0.pid == getpid() }) else {
            return localized("无法在同一显示器核实选中项目与恢复入口。")
        }
        let marker = NSStatusBar.system.statusItem(withLength: 20)
        marker.button?.title = "│"
        marker.button?.toolTip = localized("将已选项目移到此分隔线左侧")
        marker.button?.setAccessibilityLabel(localized("收纳分隔线"))
        target = item
        divider = marker
        observeEnvironment()
        return localized("按住 ⌘ 将选中项目拖到分隔线左侧，再点「确认收纳」。")
    }

    func shelve() async -> String {
        guard !applying else { return localized("正在核对上一次收纳。") }
        if shelved { return localized("选中项目已收纳，可恢复显示。") }
        guard let divider, let target, enabledByUser, accessibility.granted else {
            restore()
            return localized("授权或目标已变化，已移除分隔线。")
        }
        guard let snapshot = reader.read(on: target.displayID), let item = verifiedTarget(target, in: snapshot),
              let dividerID = windowID(divider), let entranceID = windowID(entrance),
              let separator = snapshot.visible.first(where: { $0.id == dividerID && $0.pid == getpid() }),
              let recovery = snapshot.visible.first(where: { $0.id == entranceID && $0.pid == getpid() }),
              let plan = SingleItemShelving(target: item, divider: separator, entrance: recovery,
                                            visible: snapshot.visible, membership: snapshot.membership) else {
            return localized("无法确认分隔线左侧只有选中项目。未执行收纳。")
        }
        applying = true
        defer { applying = false }
        let transaction = generation
        divider.length = 10_000
        // Wait for the WindowServer to publish new geometry, with one bounded retry.
        for _ in 0..<2 {
            try? await Task.sleep(for: .milliseconds(150))
            guard transaction == generation, !Task.isCancelled, accessibility.granted else {
                if transaction == generation { restore() }
                return localized("环境或权限已变化，收纳已取消。")
            }
            if let snapshot = reader.read(on: target.displayID), plan.isShelved(visible: snapshot.visible, membership: snapshot.membership) {
                shelved = true
                onShelvingChanged?(true)
                return localized("已核验选中项目收纳；可使用「恢复显示」。")
            }
        }
        restore()
        return localized("读回未能验证单项收纳，已恢复显示。")
    }

    func restoreChecked() async -> String {
        let item = target
        restore()
        guard let item else { return localized("没有本应用创建的收纳分隔线。") }
        for _ in 0..<2 {
            try? await Task.sleep(for: .milliseconds(150))
            if let snapshot = reader.read(on: item.displayID), verifiedTarget(item, in: snapshot) != nil {
                return localized("已核验选中项目重新显示。")
            }
        }
        return localized("已移除收纳分隔线，但暂未读回原项目。")
    }

    func recheckPermission() {
        if divider != nil && (!accessibility.granted || !enabledByUser) { restore() }
    }

    func restore() {
        generation += 1
        if let divider {
            divider.length = 20
            NSStatusBar.system.removeStatusItem(divider)
        }
        divider = nil
        target = nil
        if shelved {
            shelved = false
            onShelvingChanged?(false)
        }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        screenObserver = nil
        spaceObserver = nil
    }

    private var enabledByUser: Bool {
        (try? preferences.load().menuBarEnabled) == true
    }

    private func verifiedTarget(_ item: MenuBarTextItem, in snapshot: MenuBarPlacementReader.Snapshot) -> MenuBarPosition? {
        guard item.displayID == snapshot.displayID, let application = NSRunningApplication(processIdentifier: item.pid),
              let started = item.ownerStartedAt, application.launchDate == started,
              let bundle = item.bundleID, bundle == application.bundleIdentifier, !isSystemItem(bundle)
        else { return nil }
        return snapshot.visible.first { $0.id == item.id && $0.pid == item.pid }
    }

    private func isSystemItem(_ bundle: String?) -> Bool {
        bundle.map { $0.hasPrefix("com.apple.") } ?? true
    }

    private func windowID(_ item: NSStatusItem?) -> UInt32? {
        guard let number = item?.button?.window?.windowNumber, number > 0 else { return nil }
        return UInt32(exactly: number)
    }

    private func observeEnvironment() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restore() }
        }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restore() }
        }
    }
}
#endif
