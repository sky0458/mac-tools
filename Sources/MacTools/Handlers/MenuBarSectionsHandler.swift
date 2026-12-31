#if os(macOS)
import AppKit
import CoreGraphics
import Darwin
import MacToolsCore

@MainActor
final class MenuBarSectionsHandler {
    struct Feedback {
        let text: String
        let succeeded: Bool
    }

    enum Destination: Int, CaseIterable {
        case visible
        case hidden
        case alwaysHidden

        var name: String {
            switch self {
            case .visible: "可见区"
            case .hidden: "隐藏区"
            case .alwaysHidden: "始终隐藏区"
            }
        }
    }

    weak var entrance: NSStatusItem?
    var onStateChanged: ((Bool) -> Void)?
    var hasDividers: Bool { alwaysDivider != nil }

    private let reader = MenuBarPlacementReader()
    private let accessibility = AccessibilityAdapter()
    private let preferences = MenuBarPreferences(repository: SettingsFile.repository())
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

    func move(_ selection: MenuBarTextItem, to destination: Destination) async -> Feedback {
        guard !changing, exposure == .all, let layout, enabled, MenuBarMoveTransport.canPost else {
            return failure("请先确认三区并显示全部项目，同时检查辅助功能权限。")
        }
        guard inputAvailable, !selection.isKnownLocked,
              let application = NSRunningApplication(processIdentifier: selection.pid),
              let launched = application.launchDate, let bundle = selection.bundleID,
              application.bundleIdentifier == bundle, !bundle.hasPrefix("com.apple."),
              let before = reader.read(), layout.verifies(.all, visible: before.visible, membership: before.membership),
              let original = before.visible.first(where: { $0.id == selection.id && $0.pid == selection.pid }),
              let boundary = ownPosition(anchor(for: destination), in: before),
              let relocation = MenuBarRelocation(target: original, boundary: boundary,
                                                  visible: before.visible, membership: before.membership)
        else { return failure("无法核实选中项目、分隔线或输入状态。未发送事件。") }
        if relocation.alreadyInPlace { return success("选中项目已经在\(destination.name)的目标位置。") }

        let transaction = generation
        changing = true
        collapseTask?.cancel()
        collapseTask = nil
        defer { changing = false }
        let down = await MenuBarMoveTransport.send(
            .leftMouseDown, to: original.pid, windowID: original.id, point: CGPoint(x: 20_000, y: 20_000)
        ) { self.generation == transaction }
        guard down.emitted else { return failure("系统未建立移动通道，可继续手动拖动。") }
        guard down.acknowledged, transaction == generation, MenuBarMoveTransport.canPost,
              sameApplication(pid: original.pid, bundle: bundle, launched: launched),
              let intermediate = reader.read(), intermediate.membership == before.membership,
              let newBoundary = ownPosition(anchor(for: destination), in: intermediate), newBoundary.id == boundary.id,
              let newRect = reader.bounds(of: newBoundary) else {
            await balanceDown(for: original, bundle: bundle, launched: launched, transaction: transaction)
            if transaction == generation { restore() }
            return failure("移动通道或目标已变化。已停止重排，请检查项目当前位置。")
        }
        let up = await MenuBarMoveTransport.send(
            .leftMouseUp, to: original.pid, windowID: newBoundary.id,
            point: CGPoint(x: newRect.minX, y: newRect.midY)
        ) { self.generation == transaction }
        if !up.emitted {
            await balanceDown(for: original, bundle: bundle, launched: launched, transaction: transaction)
        }
        for _ in 0..<2 {
            try? await Task.sleep(for: .milliseconds(150))
            guard transaction == generation, enabled, sameApplication(pid: original.pid, bundle: bundle, launched: launched)
            else { break }
            if up.emitted, let after = reader.read(),
               relocation.verifies(visible: after.visible, membership: after.membership),
               let always = ownPosition(alwaysDivider, in: after),
               let hidden = ownPosition(hiddenDivider, in: after),
               let entrance = ownPosition(entrance, in: after),
               let updated = MenuBarSectionLayout(always: always, hidden: hidden, entrance: entrance,
                                                   visible: after.visible, membership: after.membership,
                                                   manageable: manageableWindows(in: after)) {
                self.layout = updated
                updateCollapseTimer()
                return success("已读回：选中项目移到\(destination.name)。")
            }
        }
        if transaction == generation { restore() }
        return failure("未能核验移动。已停止并移除分隔线，请检查项目当前位置。")
    }

    private func anchor(for destination: Destination) -> NSStatusItem? {
        switch destination {
        case .visible: entrance
        case .hidden: hiddenDivider
        case .alwaysHidden: alwaysDivider
        }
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

    func refreshCollapsePreference() { updateCollapseTimer() }

    private func updateCollapseTimer() {
        collapseTask?.cancel()
        collapseTask = nil
        guard layout != nil, exposure != .collapsed, !inventoryKey, !inStatusMenu,
              !NSWorkspace.shared.isVoiceOverEnabled, let saved = try? preferences.load(),
              let delay = MenuBarPreferences.collapseDelay(for: saved) else { return }
        collapseTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                return
            }
            guard let self else { return }
            collapseTask = nil
            _ = await change(to: .collapsed)
        }
    }

    private var enabled: Bool {
        accessibility.granted && (try? preferences.load().menuBarEnabled) == true
    }

    private var inputAvailable: Bool {
        let flags: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
        return CGEventSource.flagsState(.combinedSessionState).intersection(flags).isEmpty
            && !CGEventSource.buttonState(.hidSystemState, button: .left)
            && !CGEventSource.buttonState(.hidSystemState, button: .right)
    }

    private func sameApplication(pid: Int32, bundle: String, launched: Date) -> Bool {
        let application = NSRunningApplication(processIdentifier: pid)
        return application?.bundleIdentifier == bundle && application?.launchDate == launched
    }

    private func balanceDown(for original: MenuBarPosition, bundle: String, launched: Date, transaction: Int) async {
        guard transaction == generation, MenuBarMoveTransport.canPost,
              sameApplication(pid: original.pid, bundle: bundle, launched: launched),
              let snapshot = reader.read(), snapshot.membership.contains(original.id),
              let bounds = reader.bounds(of: original) else { return }
        _ = await MenuBarMoveTransport.send(
            .leftMouseUp, to: original.pid, windowID: original.id, point: CGPoint(x: bounds.midX, y: bounds.midY)
        ) { self.generation == transaction }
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
