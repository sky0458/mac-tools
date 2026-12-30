#if os(macOS)
import AppKit
import Darwin
import MacToolsCore

@MainActor
final class MenuBarSectionsHandler {
    struct Feedback {
        let text: String
        let succeeded: Bool
    }

    weak var entrance: NSStatusItem?
    var onStateChanged: ((Bool) -> Void)?
    var hasDividers: Bool { alwaysDivider != nil }

    private let reader = MenuBarPlacementReader()
    private let accessibility = AccessibilityAdapter()
    private var alwaysDivider: NSStatusItem?
    private var hiddenDivider: NSStatusItem?
    private var layout: MenuBarSectionLayout?
    private var exposure: MenuBarExposure = .all
    private var returnFromAlways: MenuBarExposure = .collapsed
    private var generation = 0
    private var changing = false
    private var inventoryKey = false
    private var inStatusMenu = false
    private var collapseTask: Task<Void, Never>?
    private var screenObserver: (any NSObjectProtocol)?
    private var spaceObserver: (any NSObjectProtocol)?

    func prepare() -> Feedback {
        guard enabled else { return failure("请先启用菜单栏管理并授权辅助功能。") }
        guard let snapshot = reader.read(), let entrance = ownPosition(self.entrance, in: snapshot) else {
            return failure("无法在当前单屏菜单栏核实主入口。")
        }
        guard entrance.pid == getpid() else { return failure("主入口未核验。") }
        restore()
        alwaysDivider = makeDivider("A", label: "始终隐藏分隔线")
        hiddenDivider = makeDivider("H", label: "隐藏分隔线")
        observeEnvironment()
        return success("按住 ⌘ 调整分隔线。自左至右为 A、H、主入口。将项目放入三区，再确认分区。")
    }

    func confirm() async -> Feedback {
        guard !changing else { return failure("正在核对上一次操作。") }
        guard enabled, layout == nil, let snapshot = reader.read(),
              let always = ownPosition(alwaysDivider, in: snapshot),
              let hidden = ownPosition(hiddenDivider, in: snapshot),
              let entrance = ownPosition(self.entrance, in: snapshot),
              let verified = MenuBarSectionLayout(
                always: always, hidden: hidden, entrance: entrance, visible: snapshot.visible,
                membership: snapshot.membership, manageable: manageableWindows(in: snapshot)
              ) else { return failure("无法核实三区。请确认分隔线顺序和需要收起的项目。") }

        layout = verified
        exposure = .all
        returnFromAlways = .collapsed
        return await change(to: .collapsed)
    }

    func toggleHidden() async -> Feedback {
        if exposure == .all {
            returnFromAlways = returnFromAlways == .regular ? .collapsed : .regular
            return await change(to: returnFromAlways)
        }
        return await change(to: exposure == .regular ? .collapsed : .regular)
    }

    func toggleAlwaysHidden() async -> Feedback {
        if exposure == .all { return await change(to: returnFromAlways) }
        returnFromAlways = exposure
        return await change(to: .all)
    }

    func setInventoryKey(_ key: Bool) { inventoryKey = key; updateCollapseTimer() }
    func setStatusMenuOpen(_ open: Bool) { inStatusMenu = open; updateCollapseTimer() }

    func recheckPermission() {
        if hasDividers && !enabled { restore() }
    }

    func restore() {
        generation += 1
        collapseTask?.cancel()
        collapseTask = nil
        for divider in [alwaysDivider, hiddenDivider].compactMap({ $0 }) {
            divider.length = 20
            NSStatusBar.system.removeStatusItem(divider)
        }
        alwaysDivider = nil
        hiddenDivider = nil
        if layout != nil { onStateChanged?(false) }
        layout = nil
        exposure = .all
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        screenObserver = nil
        spaceObserver = nil
    }

    private func change(to next: MenuBarExposure) async -> Feedback {
        guard !changing else { return failure("正在核对上一次操作。") }
        guard let layout else { return failure("先在菜单栏项目窗口配置并确认三区。") }
        guard enabled, let always = alwaysDivider, let hidden = hiddenDivider,
              let before = reader.read(),
              layout.verifies(exposure, visible: before.visible, membership: before.membership) else {
            restore()
            return failure("权限或项目布局已变化，已恢复显示。")
        }
        collapseTask?.cancel()
        collapseTask = nil
        changing = true
        defer { changing = false }
        let transaction = generation
        switch next {
        case .collapsed:
            hidden.length = 10_000
            always.length = 20
        case .regular:
            always.length = 10_000
            hidden.length = 20
        case .all:
            always.length = 20
            hidden.length = 20
        }
        for _ in 0..<2 {
            try? await Task.sleep(for: .milliseconds(150))
            guard transaction == generation, enabled, !Task.isCancelled else {
                if transaction == generation { restore() }
                return failure("环境已变化，分区操作已取消。")
            }
            if let after = reader.read(),
               layout.verifies(next, visible: after.visible, membership: after.membership) {
                exposure = next
                onStateChanged?(true)
                updateCollapseTimer()
                return success("已核验：可见 \(layout.visibleCount)，隐藏 \(layout.hiddenCount)，始终隐藏 \(layout.alwaysHiddenCount)。")
            }
        }
        restore()
        return failure("读回不能确认三区，已恢复显示。")
    }

    private func updateCollapseTimer() {
        collapseTask?.cancel()
        collapseTask = nil
        guard layout != nil, exposure != .collapsed, !inventoryKey, !inStatusMenu,
              !NSWorkspace.shared.isVoiceOverEnabled else { return }
        let delay = (try? SettingsFile.repository()?.read())?.menuBarCollapseDelay
        collapseTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(min(max(delay ?? 5, 2), 30)))
            } catch {
                return
            }
            guard let self else { return }
            collapseTask = nil
            _ = await change(to: .collapsed)
        }
    }

    private var enabled: Bool {
        accessibility.granted && (try? SettingsFile.repository()?.read().menuBarEnabled) == true
    }

    private func manageableWindows(in snapshot: MenuBarPlacementReader.Snapshot) -> Set<UInt32> {
        Set(snapshot.visible.compactMap { item in
            guard item.pid != getpid(),
                  let bundle = NSRunningApplication(processIdentifier: item.pid)?.bundleIdentifier,
                  !bundle.hasPrefix("com.apple.") else { return nil }
            return item.id
        })
    }

    private func ownPosition(_ item: NSStatusItem?, in snapshot: MenuBarPlacementReader.Snapshot) -> MenuBarPosition? {
        guard let number = item?.button?.window?.windowNumber,
              let id = UInt32(exactly: number), id != 0 else { return nil }
        return snapshot.visible.first { $0.id == id && $0.pid == getpid() }
    }

    private func makeDivider(_ title: String, label: String) -> NSStatusItem {
        let divider = NSStatusBar.system.statusItem(withLength: 20)
        divider.button?.title = title
        divider.button?.setAccessibilityLabel(label)
        return divider
    }

    private func observeEnvironment() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.restore() } }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.restore() } }
    }

    private func failure(_ text: String) -> Feedback { Feedback(text: text, succeeded: false) }
    private func success(_ text: String) -> Feedback { Feedback(text: text, succeeded: true) }
}
#endif
