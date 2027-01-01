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

    typealias Destination = MenuBarSectionLayout.Section

    private enum MoveTarget {
        case section(Destination)
        case adjacent(MenuBarRelocation.Edge)
        case beside(MenuBarTextItem, MenuBarRelocation.Edge)
        case undo(CompletedMove)
    }

    private struct CompletedMove {
        let id = UUID()
        let selection: MenuBarTextItem
        let relocation: MenuBarRelocation
        let launched: Date
    }

    weak var entrance: NSStatusItem?
    var onStateChanged: ((Bool) -> Void)?
    var hasDividers: Bool { alwaysDivider != nil }
    var canReorder: Bool { layout != nil && exposure == .all && !changing }

    private let reader = MenuBarPlacementReader()
    private let accessibility = AccessibilityAdapter()
    private let preferences = MenuBarPreferences(repository: SettingsFile.repository())
    private var alwaysDivider: NSStatusItem?
    private var hiddenDivider: NSStatusItem?
    private var layout: MenuBarSectionLayout?
    private var displayID: UInt32?
    private var exposure: MenuBarExposure = .all
    private var returnFromAlways: MenuBarExposure = .collapsed
    private var generation = 0
    private var changing = false
    private var inventoryKey = false
    private var inStatusMenu = false
    private var collapseTask: Task<Void, Never>?
    private var screenObserver: (any NSObjectProtocol)?
    private var spaceObserver: (any NSObjectProtocol)?
    private var undoMoves: [CompletedMove] = []

    func prepare() -> Feedback {
        guard enabled else { return failure(localized("请先启用菜单栏管理并授权辅助功能。")) }
        guard let display = MenuBarDisplays.identifier(for: self.entrance?.button?.window?.screen),
              let snapshot = reader.read(on: display), let entrance = ownPosition(self.entrance, in: snapshot) else {
            return failure(localized("无法在当前显示器的菜单栏核实主入口。"))
        }
        guard entrance.pid == getpid() else { return failure(localized("主入口未核验。")) }
        restore()
        displayID = display
        alwaysDivider = makeDivider("A", label: localized("始终隐藏分隔线"))
        hiddenDivider = makeDivider("H", label: localized("隐藏分隔线"))
        observeEnvironment()
        return success(localized("按住 ⌘ 调整分隔线。自左至右为 A、H、主入口。将项目放入三区，再确认分区。"))
    }

    func confirm() async -> Feedback {
        guard !changing else { return failure(localized("正在核对上一次操作。")) }
        guard enabled, layout == nil, let snapshot = readLayout(),
              let verified = captureLayout(in: snapshot) else { return failure(localized("无法核实三区。请确认分隔线顺序和需要收起的项目。")) }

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
        await move(selection, target: .section(destination))
    }

    func reorder(_ selection: MenuBarTextItem, direction: MenuBarRelocation.Edge) async -> Feedback {
        await move(selection, target: .adjacent(direction))
    }

    func reorder(_ selection: MenuBarTextItem, beside boundary: MenuBarTextItem, edge: MenuBarRelocation.Edge) async -> Feedback {
        await move(selection, target: .beside(boundary, edge))
    }

    func undoLastMove() async -> Feedback {
        guard !changing, let last = undoMoves.last else { return failure(localized("当前会话没有可撤销的移动。")) }
        let previousExposure = exposure
        if previousExposure != .all {
            let revealed = await change(to: .all)
            guard revealed.succeeded else { return revealed }
        }
        guard undoMoves.last?.id == last.id else { return failure(localized("菜单栏已变化，请重新核对移动记录。")) }
        let outcome = await move(last.selection, target: .undo(last))
        if previousExposure != .all && layout != nil {
            let restored = await change(to: previousExposure)
            if !restored.succeeded { return restored }
        }
        return outcome
    }

    func canReorder(_ item: MenuBarTextItem, beside boundary: MenuBarTextItem) -> Bool {
        guard canReorder, item.id != boundary.id, !item.isKnownLocked, item.displayID == displayID,
              boundary.displayID == item.displayID, let section = layout?.section(of: item.id) else { return false }
        return layout?.section(of: boundary.id) == section
    }

    func section(of item: UInt32) -> Destination? { layout?.section(of: item) }

    func orderedItems(_ items: [MenuBarTextItem]) -> [MenuBarTextItem] {
        guard let layout else { return items }
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let known = Set(layout.orderedItems)
        return layout.orderedItems.compactMap { byID[$0] } + items.filter { !known.contains($0.id) }
    }

    private func move(_ selection: MenuBarTextItem, target: MoveTarget) async -> Feedback {
        guard !changing, exposure == .all, let layout, enabled, MenuBarMoveTransport.canPost else {
            return failure(localized("请先确认三区并显示全部项目，同时检查辅助功能权限。"))
        }
        guard inputAvailable, !selection.isKnownLocked,
              let application = NSRunningApplication(processIdentifier: selection.pid),
              let launched = application.launchDate, let bundle = selection.bundleID,
              selection.ownerStartedAt == launched, application.bundleIdentifier == bundle, !bundle.hasPrefix("com.apple."),
              let before = readLayout(), selection.displayID == before.displayID,
              layout.verifies(.all, visible: before.visible, membership: before.membership),
              let original = before.visible.first(where: { $0.id == selection.id && $0.pid == selection.pid }),
              let live = captureLayout(in: before), let section = live.section(of: original.id)
        else { return failure(localized("无法核实选中项目、分隔线或输入状态。未发送事件。")) }
        let boundary: MenuBarPosition
        let edge: MenuBarRelocation.Edge
        let message: String
        let sameOwnerIsVerified: Bool
        let originalMove: MenuBarRelocation?
        switch target {
        case .section(let destination):
            guard let anchor = ownPosition(self.anchor(for: destination), in: before) else { return failure(localized("无法核实目标分区。")) }
            boundary = anchor
            edge = .before
            message = localized("已读回：选中项目移到%@。", destination.name)
            sameOwnerIsVerified = false
            originalMove = nil
        case .adjacent(let direction):
            let controls = Set(before.visible.filter { $0.pid == getpid() }.map(\.id))
            guard let id = live.adjacent(to: original.id, edge: direction, ignoring: controls),
                  let anchor = before.visible.first(where: { $0.id == id }) else {
                let edge = direction == .before ? localized("开头") : localized("末尾")
                return success(localized("选中项目已到%@的%@。", section.name, edge))
            }
            boundary = anchor
            edge = direction
            message = localized("已读回：%@的项目顺序已更新。", section.name)
            sameOwnerIsVerified = true
            originalMove = nil
        case .beside(let requested, let direction):
            guard original.id != requested.id, requested.displayID == before.displayID, live.section(of: requested.id) == section,
                  let anchor = before.visible.first(where: { $0.id == requested.id && $0.pid == requested.pid }) else {
                return failure(localized("拖动的两个项目需要在同一区内。"))
            }
            boundary = anchor
            edge = direction
            message = localized("已读回：%@的项目顺序已更新。", section.name)
            sameOwnerIsVerified = true
            originalMove = nil
        case .undo(let prior):
            guard launched == prior.launched,
                  let reversal = prior.relocation.reversal(visible: before.visible, membership: before.membership) else {
                return failure(localized("菜单栏顺序已变化，无法核实撤销位置。"))
            }
            boundary = reversal.boundary
            edge = reversal.edge
            message = localized("已读回：恢复了移动前的项目顺序。")
            sameOwnerIsVerified = true
            originalMove = prior.relocation
        }
        guard let relocation = MenuBarRelocation(target: original, boundary: boundary, visible: before.visible,
                                                  membership: before.membership, edge: edge, allowSameOwner: sameOwnerIsVerified) else {
            return failure(localized("无法核实移动位置。未发送事件。"))
        }
        if relocation.alreadyInPlace { return success(localized("选中项目已在目标位置。")) }

        let transaction = generation
        changing = true
        collapseTask?.cancel()
        collapseTask = nil
        defer { changing = false }
        let down = await MenuBarMoveTransport.send(
            .leftMouseDown, to: original.pid, windowID: original.id, point: CGPoint(x: 20_000, y: 20_000)
        ) { self.generation == transaction }
        guard down.emitted else { return failure(localized("系统未建立移动通道，可继续手动拖动。")) }
        guard down.acknowledged, transaction == generation, MenuBarMoveTransport.canPost,
              sameApplication(pid: original.pid, bundle: bundle, launched: launched),
              let intermediate = readLayout(), intermediate.membership == before.membership,
              let newBoundary = intermediate.visible.first(where: { $0.id == boundary.id && $0.pid == boundary.pid }),
              let newRect = reader.bounds(of: newBoundary) else {
            await balanceDown(for: original, bundle: bundle, launched: launched)
            if transaction == generation { restore() }
            return failure(localized("移动通道或目标已变化。已停止重排，请检查项目当前位置。"))
        }
        let up = await MenuBarMoveTransport.send(
            .leftMouseUp, to: original.pid, windowID: newBoundary.id,
            point: CGPoint(x: edge == .before ? newRect.minX : newRect.maxX, y: newRect.midY)
        ) { self.generation == transaction }
        if !up.emitted {
            await balanceDown(for: original, bundle: bundle, launched: launched)
        }
        for _ in 0..<2 {
            try? await Task.sleep(for: .milliseconds(150))
            guard transaction == generation, enabled, sameApplication(pid: original.pid, bundle: bundle, launched: launched)
            else { break }
            if up.emitted, let after = readLayout(),
               relocation.verifies(visible: after.visible, membership: after.membership),
               originalMove?.verifiesRestoration(visible: after.visible, membership: after.membership) != false,
               let updated = captureLayout(in: after) {
                self.layout = updated
                if originalMove != nil { _ = undoMoves.popLast() }
                else {
                    undoMoves.append(CompletedMove(selection: selection, relocation: relocation, launched: launched))
                    if undoMoves.count > 12 { undoMoves.removeFirst() }
                }
                updateCollapseTimer()
                return success(message)
            }
        }
        if transaction == generation { restore() }
        return failure(localized("未能核验移动。已停止并移除分隔线，请检查项目当前位置。"))
    }

    private func readLayout() -> MenuBarPlacementReader.Snapshot? {
        guard let displayID, MenuBarDisplays.identifier(for: entrance?.button?.window?.screen) == displayID else { return nil }
        return reader.read(on: displayID)
    }

    private func captureLayout(in snapshot: MenuBarPlacementReader.Snapshot) -> MenuBarSectionLayout? {
        guard let always = ownPosition(alwaysDivider, in: snapshot), let hidden = ownPosition(hiddenDivider, in: snapshot),
              let entrance = ownPosition(entrance, in: snapshot) else { return nil }
        return MenuBarSectionLayout(always: always, hidden: hidden, entrance: entrance, visible: snapshot.visible,
                                    membership: snapshot.membership, manageable: manageableWindows(in: snapshot))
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
        if hasDividers && (!enabled || MenuBarDisplays.identifier(for: entrance?.button?.window?.screen) != displayID) { restore() }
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
        displayID = nil
        undoMoves.removeAll()
        exposure = .all
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        screenObserver = nil
        spaceObserver = nil
    }

    private func change(to next: MenuBarExposure) async -> Feedback {
        guard !changing else { return failure(localized("正在核对上一次操作。")) }
        guard let layout else { return failure(localized("先在菜单栏项目窗口配置并确认三区。")) }
        guard enabled, let always = alwaysDivider, let hidden = hiddenDivider,
              let before = readLayout(),
              layout.verifies(exposure, visible: before.visible, membership: before.membership) else {
            restore()
            return failure(localized("权限或项目布局已变化，已恢复显示。"))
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
                return failure(localized("环境已变化，分区操作已取消。"))
            }
            if let after = readLayout(),
               layout.verifies(next, visible: after.visible, membership: after.membership) {
                exposure = next
                onStateChanged?(true)
                updateCollapseTimer()
                return success(localized("已核验：可见 %@，隐藏 %@，始终隐藏 %@。", layout.visibleCount.formatted(),
                                         layout.hiddenCount.formatted(), layout.alwaysHiddenCount.formatted()))
            }
        }
        restore()
        return failure(localized("读回不能确认三区，已恢复显示。"))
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

    private func balanceDown(for original: MenuBarPosition, bundle: String, launched: Date) async {
        guard MenuBarMoveTransport.canPost,
              sameApplication(pid: original.pid, bundle: bundle, launched: launched),
              reader.contains(original.id),
              let bounds = reader.bounds(of: original) else { return }
        _ = await MenuBarMoveTransport.send(
            .leftMouseUp, to: original.pid, windowID: original.id, point: CGPoint(x: bounds.midX, y: bounds.midY)
        ) { self.sameApplication(pid: original.pid, bundle: bundle, launched: launched) }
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

extension MenuBarSectionLayout.Section {
    var name: String {
        switch self {
        case .visible: localized("可见区")
        case .hidden: localized("隐藏区")
        case .alwaysHidden: localized("始终隐藏区")
        }
    }
}
#endif
