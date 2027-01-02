#if os(macOS)
import AppKit
import CoreGraphics
import Darwin
import MacToolsCore
import os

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

    private struct NativeBar {
        let display: MenuBarDisplay
        let controls: [CGRect]
    }

    weak var entrance: NSStatusItem?
    var onStateChanged: ((Bool) -> Void)?
    var onLayoutChanged: (() -> Void)?
    var usesNativeLayout: Bool { MenuBarAccessibilityInventory.usesAgent }
    var hasDividers: Bool { alwaysDivider != nil }
    var canReorder: Bool { layout != nil && exposure == .all && !changing }
    var inventoryWhileRestricted: [MenuBarTextItem]? {
        usesNativeLayout && exposure != .all && nativeLayout != nil ? nativeInventory : nil
    }

    private let reader = MenuBarPlacementReader()
    private let accessibility = AccessibilityAdapter()
    private let preferences = MenuBarPreferences(repository: SettingsFile.repository())
    private let dragMonitor = MenuBarDragMonitor()
    private let interactionMonitor = MenuBarInteractionMonitor()
    private let nativeVisibility = MenuBarNativeVisibility()
    private static let nativeLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "MacTools", category: "Menu Bar Visibility")
    private let visibilityButton = MenuBarVisibilityButton()
    private var dividerLength: CGFloat { usesNativeLayout ? NSStatusItem.squareLength : MenuBarVisibilityButton.length }
    private var alwaysDivider: NSStatusItem?
    private var hiddenDivider: NSStatusItem?
    private var layout: MenuBarSectionLayout?
    private var nativeLayout: MenuBarNativeLayout?
    private var nativeObservation: MenuBarNativeLayout?
    private var nativeInventory: [MenuBarTextItem] = []
    private var nativeBoundaryFrames: [CGRect] = []
    private var pendingNativeDrag: MenuBarNativeLayout.Drag?
    private var displayID: UInt32?
    private var exposure: MenuBarExposure = .all
    private var returnFromAlways: MenuBarExposure = .collapsed
    private var generation = 0
    private var changing = false
    private var inventoryKey = false
    private var inStatusMenu = false
    private var autoCollapseDelay: Duration?
    private var collapseTask: Task<Void, Never>?
    private var dragRead: Task<Void, Never>?
    private var screenObserver: (any NSObjectProtocol)?
    private var spaceObserver: (any NSObjectProtocol)?
    private var launchObserver: (any NSObjectProtocol)?
    private var nativeReadbackTask: Task<Void, Never>?
    private var resumeLayoutTask: Task<Void, Never>?
    private var undoMoves: [CompletedMove] = []

    private var arrangementInstructions: String {
        let instructions = localized("眼睛标记左侧始终隐藏，标记和箭头之间可收起，箭头右侧常显。按 ⌘ 可移动项目、箭头或标记。")
        return usesNativeLayout ? instructions : instructions + "\n" + localized("将箭头和眼睛标记放在 MacTools 左侧。")
    }

    private func prepare() -> Feedback {
        guard enabled else { return failure(localized("请先启用菜单栏管理并授权辅助功能。")) }
        guard let display = MenuBarDisplays.identifier(for: entrance?.button?.window?.screen) else {
            return failure(localized("无法在当前显示器的菜单栏核实主入口。"))
        }
        if usesNativeLayout {
            guard let frame = MenuBarDisplays.quartzFrame(of: entrance),
                  MenuBarDisplay.containing(frame, among: MenuBarDisplays.current())?.id == display else {
                return failure(localized("无法在当前显示器的菜单栏核实主入口。"))
            }
        } else {
            guard let snapshot = reader.read(on: display), ownPosition(entrance, in: snapshot) != nil else {
                return failure(localized("无法在当前显示器的菜单栏核实主入口。"))
            }
        }
        restore()
        displayID = display
        hiddenDivider = makeDivider("H")
        alwaysDivider = makeDivider("A")
        updateDividerArtwork()
        dragMonitor.start { [weak self] point in self?.readAfterDrag(from: point) }
        observeEnvironment()
        onLayoutChanged?()
        readAfterDrag()
        return success(arrangementInstructions)
    }

    private func confirm() async -> Feedback {
        guard !changing else { return failure(localized("正在核对上一次操作。")) }
        if usesNativeLayout {
            guard hasDividers else { return failure(localized("请先整理菜单栏。")) }
            returnFromAlways = .collapsed
            return await changeNative(to: .collapsed, confirming: true)
        }
        guard enabled, layout == nil, let snapshot = readLayout(),
              let verified = captureLayout(in: snapshot) else { return failure(localized("将箭头和眼睛标记放在 MacTools 左侧。")) }

        layout = verified
        exposure = .all
        returnFromAlways = .collapsed
        return await change(to: .collapsed)
    }

    func toggleHidden() async -> Feedback {
        guard hasDividers else { return prepare() }
        if layout == nil && nativeLayout == nil { return await confirm() }
        return await change(to: exposure.ordinaryToggleTarget)
    }

    func toggleAlwaysHidden() async -> Feedback {
        guard hasDividers else { return prepare() }
        guard layout != nil || nativeLayout != nil else { return success(arrangementInstructions) }
        if exposure == .all { return await change(to: returnFromAlways) }
        returnFromAlways = exposure
        return await change(to: .all)
    }

    func showForDragging() async -> Feedback {
        guard hasDividers else { return prepare() }
        if exposure != .all {
            returnFromAlways = exposure
            let result = await change(to: .all)
            guard result.succeeded else { return result }
        }
        return success(arrangementInstructions)
    }

    func move(_ selection: MenuBarTextItem, to destination: Destination) async -> Feedback {
        if usesNativeLayout { return await assignNativeSection(destination, to: selection) }
        return await move(selection, target: .section(destination))
    }

    private func assignNativeSection(_ destination: Destination, to selection: MenuBarTextItem) async -> Feedback {
        guard enabled, !changing, !selection.isKnownLocked, let bundle = selection.bundleID else {
            return failure(localized("此菜单栏项目暂不可调整分区。"))
        }
        if !hasDividers {
            let setup = prepare()
            guard setup.succeeded else { return setup }
        }
        if nativeLayout == nil {
            dragRead?.cancel()
            let result = await readNativeLayout(transaction: generation)
            guard result.succeeded else { return result }
        }
        guard let layout = nativeLayout, nativeObservation?.section(for: bundle) != nil, !changing else {
            return failure(localized("此菜单栏项目暂不可调整分区。"))
        }
        let updated = layout.assigning(destination, to: bundle)
        do {
            try preferences.change(.nativeSections(updated.sections))
        } catch {
            return failure(localized("无法保存菜单栏分区。"))
        }
        dragRead?.cancel()
        pendingNativeDrag = nil
        nativeLayout = updated
        onLayoutChanged?()
        if exposure != .all { return await changeNative(to: exposure) }
        return success(localized("已保存菜单栏分区。"))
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

    func section(of item: MenuBarTextItem) -> Destination? {
        usesNativeLayout ? nativeLayout?.section(for: item.bundleID) : layout?.section(of: item.id)
    }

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
        else { return failure(localized("无法核实选中项目、分区标记或输入状态。未发送事件。")) }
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
        stopAutoCollapse()
        defer {
            changing = false
            if generation == transaction { updateCollapseTimer() }
        }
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
                return success(message)
            }
        }
        if transaction == generation { restore() }
        return failure(localized("未能核验移动。已恢复显示，请检查项目当前位置。"))
    }

    private func readLayout() -> MenuBarPlacementReader.Snapshot? {
        guard let displayID, MenuBarDisplays.identifier(for: entrance?.button?.window?.screen) == displayID else { return nil }
        return reader.read(on: displayID)
    }

    private func captureLayout(in snapshot: MenuBarPlacementReader.Snapshot) -> MenuBarSectionLayout? {
        guard let first = ownPosition(alwaysDivider, in: snapshot), let second = ownPosition(hiddenDivider, in: snapshot),
              let entrance = ownPosition(entrance, in: snapshot),
              let arrangement = MenuBarSectionLayout(firstDivider: first, secondDivider: second, entrance: entrance,
                visible: snapshot.visible, membership: snapshot.membership, manageable: manageableWindows(in: snapshot)) else { return nil }
        if arrangement.leftDividerID != first.id { exchangeDividers() }
        return arrangement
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
    func setVisibilityAction(_ action: @escaping (Bool) -> Void) { visibilityButton.onToggle = action }

    func recheckPermission() {
        guard hasDividers else { return }
        if !enabled { restore() }
        else if !usesNativeLayout, MenuBarDisplays.identifier(for: entrance?.button?.window?.screen) != displayID { restore() }
    }

    func resumeSavedLayout() {
        guard usesNativeLayout, !hasDividers, resumeLayoutTask == nil,
              let saved = try? preferences.load(), saved.nativeMenuBarSections?.isEmpty == false else { return }
        resumeLayoutTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            guard let self else { return }
            resumeLayoutTask = nil
            guard !hasDividers, prepare().succeeded else { return }
            _ = await changeNative(to: .collapsed, confirming: true)
        }
    }

    func restore() {
        generation += 1
        resumeLayoutTask?.cancel()
        resumeLayoutTask = nil
        stopAutoCollapse()
        dragRead?.cancel()
        dragRead = nil
        dragMonitor.stop()
        nativeReadbackTask?.cancel()
        nativeReadbackTask = nil
        nativeVisibility.restore()
        visibilityButton.detach()
        for divider in [alwaysDivider, hiddenDivider].compactMap({ $0 }) {
            divider.length = dividerLength
            NSStatusBar.system.removeStatusItem(divider)
        }
        alwaysDivider = nil
        hiddenDivider = nil
        let configured = layout != nil || nativeLayout != nil
        layout = nil
        nativeLayout = nil
        nativeObservation = nil
        nativeInventory = []
        nativeBoundaryFrames = []
        pendingNativeDrag = nil
        displayID = nil
        undoMoves.removeAll()
        exposure = .all
        returnFromAlways = .collapsed
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        if let launchObserver { NSWorkspace.shared.notificationCenter.removeObserver(launchObserver) }
        screenObserver = nil
        spaceObserver = nil
        launchObserver = nil
        if configured { onStateChanged?(false) }
        onLayoutChanged?()
    }

    private func change(to next: MenuBarExposure, automatically: Bool = false) async -> Feedback {
        guard !changing else { return failure(localized("正在核对上一次操作。")) }
        if usesNativeLayout { return await changeNative(to: next, automatically: automatically) }
        guard layout != nil else { return failure(localized("请先整理菜单栏。")) }
        guard enabled, let before = readLayout() else {
            restore()
            return failure(localized("权限或项目布局已变化，已恢复显示。"))
        }
        // Native ⌘-drag can change either boundary or any item while all are exposed.
        if exposure == .all {
            guard let updated = captureLayout(in: before) else {
                return failure(localized("将箭头和眼睛标记放在 MacTools 左侧。"))
            }
            acceptExposedLayout(updated)
        }
        guard let layout, let always = alwaysDivider, let hidden = hiddenDivider,
              layout.verifies(exposure, visible: before.visible, membership: before.membership) else {
            restore()
            return failure(localized("权限或项目布局已变化，已恢复显示。"))
        }
        stopAutoCollapse()
        changing = true
        defer { changing = false }
        let transaction = generation
        switch next {
        case .collapsed:
            hidden.length = 10_000
            always.length = dividerLength
        case .regular:
            always.length = 10_000
            hidden.length = dividerLength
        case .all:
            always.length = dividerLength
            hidden.length = dividerLength
        }
        for _ in 0..<2 {
            try? await Task.sleep(for: .milliseconds(150))
            guard transaction == generation, enabled, !Task.isCancelled else {
                if transaction == generation { restore() }
                return failure(localized("环境已变化，分区操作已取消。"))
            }
            if let after = readLayout(),
               layout.verifies(next, visible: after.visible, membership: after.membership) {
                setExposure(next)
                onStateChanged?(true)
                onLayoutChanged?()
                updateCollapseTimer()
                return success(localized("已核验：可见 %@，隐藏 %@，始终隐藏 %@。", layout.visibleCount.formatted(),
                                         layout.hiddenCount.formatted(), layout.alwaysHiddenCount.formatted()))
            }
        }
        restore()
        return failure(localized("读回不能确认三区，已恢复显示。"))
    }

    private func acceptExposedLayout(_ latest: MenuBarSectionLayout) {
        if layout != latest { undoMoves.removeAll() }
        layout = latest
    }

    private func readAfterDrag(from point: CGPoint? = nil) {
        guard !changing, exposure == .all else { return }
        if usesNativeLayout, let point { recordNativeDrag(from: point) }
        stopAutoCollapse()
        dragRead?.cancel()
        let transaction = generation
        dragRead = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let self, generation == transaction, !changing, exposure == .all else { return }
            if usesNativeLayout {
                await readNativeLayout(transaction: transaction)
            } else if layout != nil, let snapshot = readLayout(), let latest = captureLayout(in: snapshot) {
                acceptExposedLayout(latest)
            } else if let first = MenuBarDisplays.quartzFrame(of: alwaysDivider),
                      let second = MenuBarDisplays.quartzFrame(of: hiddenDivider), second.maxX <= first.minX {
                exchangeDividers()
            }
            guard generation == transaction, !Task.isCancelled else { return }
            onLayoutChanged?()
            updateCollapseTimer()
        }
    }

    private func recordNativeDrag(from point: CGPoint) {
        if nativeBoundaryFrames.contains(where: { $0.contains(point) }) {
            pendingNativeDrag = .boundary
            return
        }
        guard pendingNativeDrag != .boundary,
              let item = nativeInventory.first(where: { $0.accessibilityFrame?.contains(point) == true }),
              let bundle = item.bundleID, nativeObservation?.section(for: bundle) != nil else { return }
        if case .items(var bundles) = pendingNativeDrag {
            bundles.insert(bundle)
            pendingNativeDrag = .items(bundles)
        } else {
            pendingNativeDrag = .items([bundle])
        }
    }

    private func changeNative(to next: MenuBarExposure, confirming: Bool = false, automatically: Bool = false) async -> Feedback {
        guard !changing, confirming || nativeLayout != nil else {
            return failure(localized("请先整理菜单栏。"))
        }
        guard enabled, let bundle = Bundle.main.bundleIdentifier else {
            restore()
            return failure(localized("权限或项目布局已变化，已恢复显示。"))
        }

        stopAutoCollapse()
        dragRead?.cancel()
        nativeReadbackTask?.cancel()
        nativeReadbackTask = nil
        nativeVisibility.cancelPending()
        changing = true
        defer { changing = false }
        let transaction = generation

        if next == .all {
            nativeVisibility.restore()
            setExposure(.all)
            try? await Task.sleep(for: .milliseconds(160))
            await readNativeLayout(transaction: transaction)
            guard transaction == generation, !Task.isCancelled else {
                return failure(localized("环境已变化，分区操作已取消。"))
            }
            onLayoutChanged?()
            updateCollapseTimer()
            return success(arrangementInstructions)
        }

        if exposure == .all {
            let result = await readNativeLayout(transaction: transaction)
            guard result.succeeded else { return result }
            // Reading the expanded layout yields to the system. Check for renewed interaction before hiding items.
            if automatically, let display = nativeBar()?.display,
               inventoryKey || inStatusMenu || NSWorkspace.shared.isVoiceOverEnabled
                   || MenuBarInteractionMonitor.isInteracting(on: display) {
                updateCollapseTimer()
                return success(arrangementInstructions)
            }
        }
        guard let layout = nativeLayout else { return failure(localized("请先整理菜单栏。")) }
        if layout.hiddenBundles(for: next).isEmpty {
            nativeVisibility.restore()
            return finishNativeChange(to: next, message: localized("菜单栏显隐已更新。"))
        }
        guard nativeVisibility.available else {
            return releaseNativeRestriction(message: localized("当前 macOS 未提供菜单栏收起接口。项目保持显示。"))
        }
        let installed = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        guard FileManager.default.urls(for: .applicationDirectory, in: .localDomainMask).contains(where: { directory in
            installed.hasPrefix(directory.resolvingSymlinksInPath().standardizedFileURL.path + "/")
        }) else {
            return releaseNativeRestriction(message: localized("请将 MacTools 安装到「应用程序」后再收起菜单栏。"))
        }
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let activated = await nativeVisibility.restrict(to: layout.allowedBundles(for: next, running: running, ownBundle: bundle))
        if let interruption = nativeInterruption(transaction: transaction) { return interruption }
        guard activated else {
            return releaseNativeRestriction(message: localized("macOS 未能应用菜单栏显隐，已恢复全部显示。"))
        }

        var readback = await readNativeVisibility(layout, exposure: next, bundle: bundle, transaction: transaction)
        if let interruption = nativeInterruption(transaction: transaction) { return interruption }
        if readback == .hiddenItemsVisible {
            let reapplied = await nativeVisibility.reapply()
            if let interruption = nativeInterruption(transaction: transaction) { return interruption }
            guard reapplied else {
                return releaseNativeRestriction(message: localized("macOS 未能应用菜单栏显隐，已恢复全部显示。"))
            }
            readback = await readNativeVisibility(layout, exposure: next, bundle: bundle, transaction: transaction)
            if let interruption = nativeInterruption(transaction: transaction) { return interruption }
        }
        if readback == .verified { return finishNativeChange(to: next, message: localized("菜单栏显隐已更新。")) }
        if readback == .hiddenItemsVisible {
            return releaseNativeRestriction(message: localized("macOS 未能应用菜单栏显隐，已恢复全部显示。"))
        }
        // An incomplete reflow snapshot is safe while both controls remain available.
        guard nativeBar() != nil else {
            return releaseNativeRestriction(message: localized("找不到菜单栏控制按钮，已恢复全部显示。"))
        }
        Self.nativeLog.debug("macOS accepted the visibility change. Menu bar observations are incomplete.")
        return finishNativeChange(to: next, message: localized("系统已接受显隐请求，菜单栏可能仍在更新。"))
    }

    @discardableResult
    private func readNativeLayout(transaction: Int) async -> Feedback {
        guard generation == transaction, enabled, let bundle = Bundle.main.bundleIdentifier else {
            return failure(localized("环境已变化，分区操作已取消。"))
        }
        let displays = MenuBarDisplays.current()
        let anchors = [entrance, hiddenDivider, alwaysDivider].compactMap(MenuBarDisplays.quartzFrame)
        let read = await MenuBarAccessibilityInventory().read(displays: displays, anchors: anchors, allowApplicationFallback: false)
        guard generation == transaction, enabled, !Task.isCancelled, exposure == .all else {
            return failure(localized("环境已变化，分区操作已取消。"))
        }
        guard let bar = nativeBar(), let first = MenuBarDisplays.quartzFrame(of: alwaysDivider),
              let second = MenuBarDisplays.quartzFrame(of: hiddenDivider),
              displays.contains(where: { $0.id == bar.display.id }),
              bar.display.band.contains(CGPoint(x: first.midX, y: first.midY)),
              first.maxX <= second.minX || second.maxX <= first.minX else {
            return failure(localized("请将 MacTools、箭头和眼睛标记显示在同一屏幕的菜单栏。"))
        }
        guard let read, read.items.contains(where: { $0.pid == getpid() && $0.display == bar.display.id }) else {
            return failure(localized("系统暂未返回完整的菜单栏位置。请显示菜单栏后重试。"))
        }
        guard let observed = MenuBarNativeLayout(display: bar.display.id, firstDivider: first, secondDivider: second,
            items: read.items.map { .init(bundle: $0.bundle, frame: $0.frame, display: $0.display, systemControl: $0.systemControl) },
            ownBundle: bundle) else {
            return failure(localized("系统无法确认部分菜单栏项目的归属。当前图标保持显示。"))
        }
        let resolved: MenuBarNativeLayout
        do {
            let saved = try preferences.load().nativeMenuBarSections ?? [:]
            resolved = observed.retaining(saved, previous: nativeObservation, drag: pendingNativeDrag)
            if resolved.sections != saved { try preferences.change(.nativeSections(resolved.sections)) }
        } catch {
            return failure(localized("无法保存菜单栏分区。"))
        }
        if !observed.firstDividerIsLeft { exchangeDividers() }
        displayID = bar.display.id
        nativeLayout = resolved
        nativeObservation = observed
        nativeInventory = MenuBarInventoryAdapter.textItems(from: read.items)
        nativeBoundaryFrames = [first, second]
        pendingNativeDrag = nil
        return success(arrangementInstructions)
    }

    private func nativeInterruption(transaction: Int) -> Feedback? {
        guard generation == transaction else { return failure(localized("环境已变化，分区操作已取消。")) }
        guard enabled, !Task.isCancelled else {
            return releaseNativeRestriction(message: localized("环境已变化，分区操作已取消。"))
        }
        return nil
    }

    private func finishNativeChange(to next: MenuBarExposure, message: String) -> Feedback {
        setExposure(next)
        onStateChanged?(true)
        onLayoutChanged?()
        updateCollapseTimer()
        return success(message)
    }

    private func releaseNativeRestriction(message: String) -> Feedback {
        nativeVisibility.restore()
        setExposure(.all)
        onStateChanged?(false)
        onLayoutChanged?()
        return failure(message)
    }

    private func nativeBar() -> NativeBar? {
        guard entrance?.isVisible == true, hiddenDivider?.isVisible == true,
              let anchor = MenuBarDisplays.quartzFrame(of: entrance),
              let arrow = MenuBarDisplays.quartzFrame(of: hiddenDivider) else { return nil }
        let displays = MenuBarDisplays.current()
        guard let display = MenuBarDisplay.containing(anchor, among: displays),
              MenuBarDisplay.containing(arrow, among: displays)?.id == display.id else { return nil }
        return NativeBar(display: display, controls: [anchor, arrow])
    }

    private func readNativeVisibility(_ layout: MenuBarNativeLayout, exposure: MenuBarExposure, bundle: String,
                                      transaction: Int) async -> MenuBarNativeLayout.Readback {
        var observations: [Set<String>] = []
        for delay in [140, 230] {
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return .incomplete }
            guard generation == transaction else { return .incomplete }
            guard let bar = nativeBar() else { continue }
            let read = await MenuBarAccessibilityInventory().read(displays: [bar.display], anchors: bar.controls,
                                                                  allowApplicationFallback: false)
            guard generation == transaction, !Task.isCancelled else { return .incomplete }
            guard let read, let current = nativeBar(), current.display.id == bar.display.id,
                  current.controls.allSatisfy({ frame in read.items.contains { $0.pid == getpid() && $0.frame.intersects(frame) } }) else { continue }
            let drawn = Set(read.items.compactMap(\.bundle))
            if layout.verifies(exposure, drawn: drawn, ownBundle: bundle) { return .verified }
            observations.append(drawn)
        }
        return layout.readback(exposure, observations: observations, ownBundle: bundle)
    }

    private func scheduleNativeReadback(afterLaunch: Bool = false) {
        guard !changing, exposure != .all, nativeVisibility.allowedBundles != nil else { return }
        nativeReadbackTask?.cancel()
        let transaction = generation
        nativeReadbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
            guard let self, generation == transaction, !changing, enabled,
                  let layout = nativeLayout, let bundle = Bundle.main.bundleIdentifier else { return }
            let expected = exposure
            // A newly launched app must not replace the accepted restriction on its own.
            var readback = await readNativeVisibility(layout, exposure: expected, bundle: bundle, transaction: transaction)
            if afterLaunch && readback != .hiddenItemsVisible {
                // Some apps register their menu bar icon after the launch notification settles.
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard generation == transaction, !changing, enabled else { return }
                readback = await readNativeVisibility(layout, exposure: expected, bundle: bundle, transaction: transaction)
            }
            guard readback == .hiddenItemsVisible,
                  generation == transaction, !Task.isCancelled, !changing, exposure == expected, enabled else { return }
            changing = true
            stopAutoCollapse()
            defer { changing = false }
            let reapplied = await nativeVisibility.reapply()
            if nativeInterruption(transaction: transaction) != nil { return }
            let result = reapplied ? await readNativeVisibility(layout, exposure: expected, bundle: bundle, transaction: transaction) : .hiddenItemsVisible
            if nativeInterruption(transaction: transaction) != nil { return }
            if result == .hiddenItemsVisible {
                Self.nativeLog.error("Could not restore a menu bar restriction after a system change.")
                _ = releaseNativeRestriction(message: localized("macOS 未能应用菜单栏显隐，已恢复全部显示。"))
            } else {
                updateCollapseTimer()
            }
        }
    }

    func refreshCollapsePreference() { updateCollapseTimer() }

    private func updateCollapseTimer() {
        stopAutoCollapse()
        guard layout != nil || nativeLayout != nil, exposure != .collapsed, !inventoryKey, !inStatusMenu,
              !NSWorkspace.shared.isVoiceOverEnabled, let saved = try? preferences.load(),
              let delay = MenuBarPreferences.collapseDelay(for: saved),
              let display = MenuBarDisplays.current().first(where: { $0.id == displayID }) else { return }
        autoCollapseDelay = .seconds(delay)
        interactionMonitor.start(on: display) { [weak self] in self?.scheduleCollapseAfterHover() }
        scheduleCollapseAfterHover()
    }

    private func scheduleCollapseAfterHover() {
        collapseTask?.cancel()
        collapseTask = nil
        guard let delay = autoCollapseDelay, !interactionMonitor.sampleHover() else { return }
        collapseTask = Task { [weak self] in
            var countdown = MenuBarCollapseCountdown(delay: delay)
            while !Task.isCancelled {
                guard let self else { return }
                if NSWorkspace.shared.isVoiceOverEnabled {
                    stopAutoCollapse()
                    return
                }
                if changing || interactionMonitor.sampleHover() {
                    collapseTask = nil
                    return
                }
                let wait: Duration
                let interacting = interactionMonitor.isUsingMenuOrDragging
                switch countdown.update(at: .now, interacting: interacting) {
                case .paused: wait = .milliseconds(400)
                case .wait(let remaining): wait = remaining
                case .collapse:
                    collapseTask = nil
                    stopAutoCollapse()
                    _ = await change(to: .collapsed, automatically: true)
                    return
                }
                do { try await Task.sleep(for: wait) } catch { return }
            }
        }
    }

    private func stopAutoCollapse() {
        collapseTask?.cancel()
        collapseTask = nil
        autoCollapseDelay = nil
        interactionMonitor.stop()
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

    private func makeDivider(_ identifier: String) -> NSStatusItem {
        let divider = NSStatusBar.system.statusItem(withLength: dividerLength)
        divider.autosaveName = "MacTools.Separator.\(identifier)"
        divider.isVisible = true
        return divider
    }

    private func exchangeDividers() {
        let previous = alwaysDivider
        alwaysDivider = hiddenDivider
        hiddenDivider = previous
        updateDividerArtwork()
    }

    private func updateDividerArtwork() {
        if let button = hiddenDivider?.button {
            visibilityButton.attach(to: button, expanded: exposure.shows(.hidden), alignRight: !usesNativeLayout)
        } else {
            visibilityButton.detach()
        }
        updateAlwaysHiddenDivider()
    }

    private func setExposure(_ next: MenuBarExposure) {
        exposure = next
        visibilityButton.setExpanded(next.shows(.hidden))
        updateAlwaysHiddenDivider()
    }

    private func updateAlwaysHiddenDivider() {
        guard let divider = alwaysDivider else { return }
        let shown = exposure.shows(.alwaysHidden)
        if usesNativeLayout {
            // A zero-width status item still has system padding. Hide the item itself so macOS closes the gap.
            if !shown && divider.isVisible { divider.isVisible = false }
            let length = shown ? dividerLength : 0
            if divider.length != length { divider.length = length }
            if shown && !divider.isVisible { divider.isVisible = true }
        }
        guard let button = divider.button else { return }
        let label = shown ? localized("始终隐藏区标记") : nil
        button.image = shown ? StatusItemArtwork.alwaysHiddenMarker : nil
        button.setAccessibilityLabel(label)
        button.setAccessibilityElement(shown)
        button.toolTip = label
    }

    private func observeEnvironment() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.menuBarEnvironmentChanged() } }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.menuBarEnvironmentChanged() } }
        if usesNativeLayout {
            launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.scheduleNativeReadback(afterLaunch: true) } }
        }
    }

    private func menuBarEnvironmentChanged() {
        if usesNativeLayout {
            if let bar = nativeBar() { displayID = bar.display.id }
            updateCollapseTimer()
            scheduleNativeReadback()
        } else {
            restore()
        }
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
