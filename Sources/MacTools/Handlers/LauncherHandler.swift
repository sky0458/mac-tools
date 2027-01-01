#if os(macOS)
import Combine
import Foundation
import MacToolsCore

@MainActor
final class LauncherHandler: ObservableObject {
    enum OpenResult {
        case opened
        case unavailable
        case scriptNeedsReview
        case actionNeedsReview
        case confirmationRequired
        case automationUnavailable
    }

    private enum Failure: Error { case unrecognizedTarget, unreadableScript }

    private struct Update: Sendable {
        let library: LauncherLibrary
        var notice: String? = nil
        var repairedItem: String? = nil
        var restoredSnapshot = false
    }

    @Published private(set) var library: LauncherLibrary?
    @Published private(set) var working = false
    @Published private(set) var problem: String?
    @Published private(set) var notice: String?
    @Published private(set) var unavailableItems: Set<String> = []
    @Published private(set) var activeShortcuts: [String: Shortcut] = [:]
    @Published private(set) var shortcutProblems: [String: String] = [:]
    @Published private(set) var enabled = true
    @Published private(set) var changingAvailability = false
    @Published private(set) var availabilityProblem: String?
    var onCatalogChange: (() -> Void)?
    var onSearchIndexChange: (() -> Void)?

    private let store: LauncherLibraryStore
    private let preferences: ModulePreferences
    private let shortcuts: GlobalShortcutAdapter
    private let system = LauncherTargetSystem()
    private var shortcutAction: ((LauncherItem) -> Void)?
    private var shortcutItems: [String: LauncherItem] = [:]
    private var knownShortcutIDs: Set<String> = []
    private var shortcutStartup: Task<Void, Never>?
    private var searchVisible = false
    private var searchLibrary: LauncherLibrary?
    private var searchIndex: LauncherSearchIndex?
    private var searchWork: Task<Void, Never>?
    private var directoryMonitor: LauncherApplicationDirectoryMonitor?
    private var directoryWork: Task<Void, Never>?
    private var directoryItems: [LauncherItem] = []
    private var pendingOpens: [String: Int] = [:]
    private var usageTimer: Task<Void, Never>?
    private var catalogWork: Task<Void, Never>?
    private var openingDestinations = 0

    var indexing: Bool { searchWork != nil }
    var searchGroups: [LauncherGroup] { searchLibrary?.groups ?? library?.groups ?? [] }

    init(store: LauncherLibraryStore, preferences: ModulePreferences, shortcuts: GlobalShortcutAdapter) {
        self.store = store
        self.preferences = preferences
        self.shortcuts = shortcuts
    }

    func loadAvailability() {
        do {
            enabled = try preferences.launcherEnabled()
        } catch {
            enabled = false
            availabilityProblem = localized("无法读取启动器设置。")
        }
    }

    func changeAvailability(to enabled: Bool) async -> Bool {
        guard !changingAvailability else { return false }
        guard enabled != self.enabled else { return true }
        availabilityProblem = nil
        guard openingDestinations == 0 else {
            availabilityProblem = localized("正在打开项目，请稍后再关闭启动器。")
            return false
        }
        changingAvailability = true
        defer { changingAvailability = false }
        if !enabled {
            await finishWrites()?.value
            guard pendingOpens.isEmpty else {
                availabilityProblem = localized("无法保存启动记录，请重试。")
                return false
            }
        }
        do {
            try preferences.setLauncherEnabled(enabled)
            self.enabled = enabled
            if !enabled { await store.releaseCachedLibrary() }
            return true
        } catch {
            availabilityProblem = localized("无法保存启动器开关。")
            return false
        }
    }

    func startShortcuts(perform: @escaping (LauncherItem) -> Void) {
        guard enabled, shortcutAction == nil else { return }
        shortcutAction = perform
        shortcutStartup = Task { [weak self, store] in
            let saved = try? await store.shortcutsForStartup()
            guard let self, !Task.isCancelled else { return }
            self.shortcutStartup = nil
            guard !self.working else { return }
            self.synchronizeShortcuts(self.library?.shortcutItems ?? saved ?? [])
        }
    }

    func stopShortcuts() {
        shortcutStartup?.cancel()
        shortcutStartup = nil
        usageTimer?.cancel()
        usageTimer = nil
        shortcutAction = nil
        for id in knownShortcutIDs { shortcuts.stop(.launcherItem(id)) }
        knownShortcutIDs.removeAll()
        shortcutItems.removeAll()
        activeShortcuts.removeAll()
        shortcutProblems.removeAll()
    }

    func releasePresentation() {
        setSearchVisible(false)
        onCatalogChange = nil
        onSearchIndexChange = nil
        unavailableItems.removeAll()
        library = nil
        problem = nil
        notice = nil
    }

    func setShortcut(_ shortcut: Shortcut?, for item: LauncherItem) {
        guard !working, !changingAvailability, shortcutAction != nil,
              let current = library?.item(id: item.id) else { return }
        shortcutProblems[item.id] = nil
        let candidate: GlobalShortcutAdapter.Registration?
        do {
            if let shortcut {
                guard shortcut.isValid else {
                    shortcutProblems[item.id] = localized("请使用带修饰键的组合。")
                    return
                }
                if activeShortcuts[item.id]?.usesSameKeys(as: shortcut) == true {
                    candidate = nil
                } else {
                    try prepareShortcut(for: current)
                    candidate = try shortcuts.register(shortcut)
                }
            } else {
                candidate = nil
            }
        } catch {
            if activeShortcuts[item.id] == nil { stopShortcut(id: item.id) }
            shortcutProblems[item.id] = shortcutMessage(error)
            return
        }

        // Keep the old registration until the library has committed the new binding.
        run(finish: { [weak self, shortcuts] saved in
            guard let self, saved, self.shortcutAction != nil else {
                if let candidate { shortcuts.discard(candidate) }
                if let self {
                    if self.activeShortcuts[item.id] == nil { self.stopShortcut(id: item.id) }
                    if !saved { self.shortcutProblems[item.id] = self.problem ?? localized("无法保存快捷键。") }
                }
                return
            }
            if let candidate {
                shortcuts.activate(candidate, for: .launcherItem(item.id))
                self.activeShortcuts[item.id] = candidate.shortcut
            }
        }) { store in
            Update(library: try await store.edit(.setShortcut(item: item.id, shortcut: shortcut)))
        }
    }

    func loadIfNeeded() {
        if enabled, library == nil { reload() }
    }

    func reload() {
        run { Update(library: try await $0.load()) }
    }

    func edit(_ edit: LauncherLibrary.Edit) {
        run { Update(library: try await $0.edit(edit)) }
    }

    func snapshots() async throws -> LauncherSnapshotListing {
        try await store.snapshots()
    }

    func createSnapshot() async throws -> LauncherSnapshotListing {
        try await store.createSnapshot()
    }

    func previewSnapshot(_ id: String) async throws -> LauncherRestorePreview {
        try await store.previewRestore(id: id)
    }

    func restoreSnapshot(_ preview: LauncherRestorePreview, finish: @escaping (Bool) -> Void) {
        run(finish: finish) { store in
            let saved = try await store.restore(preview)
            return Update(library: saved, notice: localized("已恢复启动器快照。"), restoredSnapshot: true)
        }
    }

    func previewRolanImport(
        _ groups: [LauncherGroup], batch: String, preferences: RolanMigrationPreview.Preferences? = nil,
        icons: [String: LauncherCustomIcon] = [:]
    ) async throws -> LauncherRolanImportProposal {
        try await store.previewRolanImport(groups: groups, batchID: batch, preferences: preferences, icons: icons)
    }

    func mergeRolanImport(_ proposal: LauncherRolanImportProposal, finish: @escaping (Bool) -> Void) -> Bool {
        run(finish: finish) { store in
            let notice = if proposal.addedItems > 0 || proposal.addedGroups > 0 { localized("已导入 Rolan 项目。") }
            else if proposal.addedIcons > 0 { localized("已导入 Rolan 图标。") }
            else { localized("已应用 Rolan 设置。") }
            return Update(library: try await store.mergeRolanImport(proposal), notice: notice)
        } != nil
    }

    func snapshotMessage(_ error: any Error) -> String {
        switch error {
        case LauncherLibrary.Failure.snapshotPreviewExpired:
            return localized("项目库或快照已变更，请重新预览。")
        case LauncherLibrary.Failure.invalidSnapshot:
            return localized("无法验证所选快照，请刷新列表。")
        case LauncherLibrary.Failure.libraryChanged:
            return localized("项目库已在另一处更新，请刷新后重试。")
        default:
            return localized("无法读取或验证备份，请检查启动器备份目录。")
        }
    }

    @discardableResult
    func addTargets(_ urls: [URL], group: String) -> Bool {
        guard !working, !urls.isEmpty else { return false }
        let system = self.system
        run { store in
            let items: [LauncherItem] = await Task.detached(priority: .userInitiated) {
                var seen = Set<URL>()
                return urls.compactMap { url -> LauncherItem? in
                    guard seen.insert(url).inserted else { return nil }
                    return system.item(for: url) ?? system.scriptItem(for: url)
                }
            }.value
            guard !items.isEmpty else { throw Failure.unrecognizedTarget }
            let library = try await store.edit(.addItems(items, group: group))
            let skipped = urls.count - items.count
            let notice = skipped > 0 ? localized("已添加 %@ 项，跳过 %@ 项。", items.count.formatted(), skipped.formatted()) : nil
            return Update(library: library, notice: notice)
        }
        return true
    }

    func addWebsite(_ address: String, group: String) {
        guard let website = LauncherItem.Target.websiteAddress(address) else {
            problem = localized("请输入有效的 HTTP 或 HTTPS 地址。")
            onCatalogChange?()
            return
        }
        addTargets([website], group: group)
    }

    func rebind(_ item: LauncherItem, to url: URL) {
        let system = self.system
        run { store in
            let candidate = await Task.detached(priority: .userInitiated) {
                item.target.kind == .script ? system.scriptItem(for: url) : system.item(for: url)
            }.value
            guard let candidate else { throw Failure.unrecognizedTarget }
            let library = try await store.edit(.rebindItem(id: item.id, target: candidate.target))
            return Update(library: library, notice: localized("已更新「%@」的位置。", item.name), repairedItem: item.id)
        }
    }

    func addScript(_ url: URL, group: String) {
        let system = self.system
        run { store in
            let item = await Task.detached(priority: .userInitiated) { system.scriptItem(for: url) }.value
            guard let item else { throw Failure.unreadableScript }
            return Update(library: try await store.edit(.addItems([item], group: group)))
        }
    }

    func reviewScript(_ item: LauncherItem) {
        guard case .script(let script) = item.target else { return }
        let system = self.system
        run { store in
            let digest = await Task.detached(priority: .userInitiated) { system.digest(for: script) }.value
            guard let digest else { throw Failure.unreadableScript }
            let library = try await store.edit(.reviewScript(id: item.id, reference: script.reference, digest: digest))
            return Update(library: library, notice: localized("已核验「%@」。", item.name), repairedItem: item.id)
        }
    }

    func addSystemAction(_ action: LauncherSystemAction, name: String, group: String) {
        let item = LauncherItem(
            id: UUID().uuidString, name: name, target: .system(action: action, reviewed: true)
        )
        edit(.addItems([item], group: group))
    }

    func reviewSystemAction(_ item: LauncherItem) {
        guard case .system(let action, _) = item.target else { return }
        edit(.reviewSystemAction(id: item.id, action: action))
    }

    func setSearchVisible(_ visible: Bool) {
        guard searchVisible != visible, !visible || enabled && !changingAvailability else { return }
        searchVisible = visible
        if visible {
            configureApplicationDirectory()
            rebuildSearchIndex()
        } else {
            searchWork?.cancel()
            searchWork = nil
            searchIndex = nil
            searchLibrary = nil
            stopApplicationDirectory()
        }
    }

    func search(_ query: String, group: String? = nil) -> [LauncherSearchResult] {
        if !indexing, let searchIndex { return searchIndex.search(query, group: group) }
        return (searchLibrary ?? library)?.directSearchResults(query, group: group) ?? []
    }

    private func setLibrary(_ value: LauncherLibrary, refreshIndex: Bool = true) {
        guard value != library else { return }
        let itemsChanged = refreshIndex && (value.groups != library?.groups || value.sort != library?.sort)
        let directoryChanged = value.includesInstalledApplications != library?.includesInstalledApplications
        library = value
        if directoryChanged { configureApplicationDirectory() }
        if itemsChanged || directoryChanged { rebuildSearchIndex() }
    }

    private func rebuildSearchIndex() {
        guard searchVisible, let library else { return }
        let snapshot = library.includingInstalledApplications(directoryItems)
        searchLibrary = snapshot
        searchWork?.cancel()
        let previous = searchIndex
        let trace = PerformanceTrace.begin("Launcher Index")
        let worker = Task.detached(priority: .userInitiated) {
            try LauncherSearchIndex(library: snapshot, reusing: previous)
        }
        searchWork = Task { [weak self] in
            defer { PerformanceTrace.end("Launcher Index", trace) }
            let next = await withTaskCancellationHandler {
                try? await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard let self, !Task.isCancelled else { return }
            self.searchWork = nil
            self.searchIndex = next
            self.onSearchIndexChange?()
        }
    }

    private func configureApplicationDirectory() {
        guard searchVisible, library?.includesInstalledApplications == true else {
            stopApplicationDirectory()
            return
        }
        if directoryMonitor == nil {
            let monitor = LauncherApplicationDirectoryMonitor()
            monitor.start { [weak self] in self?.refreshApplicationDirectory() }
            directoryMonitor = monitor
            refreshApplicationDirectory()
        }
    }

    private func stopApplicationDirectory() {
        directoryMonitor?.stop()
        directoryMonitor = nil
        directoryWork?.cancel()
        directoryWork = nil
        directoryItems.removeAll()
    }

    private func refreshApplicationDirectory() {
        guard searchVisible, library?.includesInstalledApplications == true else { return }
        directoryWork?.cancel()
        let scan = Task.detached(priority: .utility) {
            try await Task.sleep(for: .milliseconds(90))
            return try LauncherApplicationDirectory.scan()
        }
        directoryWork = Task { [weak self] in
            let applications = await withTaskCancellationHandler {
                try? await scan.value
            } onCancel: {
                scan.cancel()
            }
            guard let self, !Task.isCancelled else { return }
            self.directoryWork = nil
            self.directoryMonitor?.start { [weak self] in self?.refreshApplicationDirectory() }
            if let applications, applications != self.directoryItems {
                self.directoryItems = applications
                self.rebuildSearchIndex()
                self.onCatalogChange?()
            }
        }
    }

    func open(_ item: LauncherItem, systemConfirmed: Bool = false) async -> OpenResult {
        guard enabled, !changingAvailability else { return .unavailable }
        if item.target.requiresLocation { return .unavailable }
        if case .script(let script) = item.target, script.reviewedDigest == nil { return .scriptNeedsReview }
        if case .system(let action, let reviewed) = item.target {
            guard reviewed else { return .actionNeedsReview }
            guard action.mayRun(reviewed: reviewed, confirmed: systemConfirmed) else { return .confirmationRequired }
        }
        let system = self.system
        let resolved = await Task.detached(priority: .userInitiated) { system.resolve(item.target) }.value
        guard enabled, !changingAvailability, !Task.isCancelled else { return .unavailable }
        let shortcutLibrary: LauncherLibrary?
        if library == nil, let binding = item.shortcut, activeShortcuts[item.id]?.usesSameKeys(as: binding) == true {
            shortcutLibrary = try? await store.load()
            guard shortcutLibrary?.item(id: item.id)?.shortcut?.usesSameKeys(as: binding) == true else { return .unavailable }
        } else {
            shortcutLibrary = nil
        }
        let saved = (library ?? shortcutLibrary)?.item(id: item.id)
        let current = saved ?? searchLibrary?.item(id: item.id)
        guard enabled, !changingAvailability, !Task.isCancelled, current?.target == item.target else {
            return .unavailable
        }
        openingDestinations += 1
        defer { openingDestinations -= 1 }
        if let resolved, await system.open(resolved.destination) {
            unavailableItems.remove(item.id)
            if saved != nil {
                if let target = resolved.refreshedTarget { edit(.rebindItem(id: item.id, target: target)) }
                let pending = pendingOpens[item.id, default: 0]
                if pending < Int.max { pendingOpens[item.id] = pending + 1 }
                scheduleUsageWrite()
            }
            return .opened
        }
        unavailableItems.insert(item.id)
        if case .system(let action, _) = item.target, action.requiresAutomation {
            problem = localized("系统操作未完成，请检查自动化权限。")
            onCatalogChange?()
            return .automationUnavailable
        }
        return item.target.kind == .script && resolved == nil ? .scriptNeedsReview : .unavailable
    }

    func finishWrites() -> Task<Void, Never>? {
        usageTimer?.cancel()
        usageTimer = nil
        guard let active = catalogWork else { return writePendingUsage() }
        return Task { [weak self] in
            await active.value
            guard let self else { return }
            self.usageTimer?.cancel()
            self.usageTimer = nil
            await self.writePendingUsage()?.value
        }
    }

    private func scheduleUsageWrite() {
        guard !changingAvailability, usageTimer == nil, !pendingOpens.isEmpty, !working else { return }
        usageTimer = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(450))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.usageTimer = nil
            self.writePendingUsage()
        }
    }

    @discardableResult
    private func writePendingUsage() -> Task<Void, Never>? {
        guard !working, !pendingOpens.isEmpty else { return nil }
        let counts = pendingOpens
        pendingOpens.removeAll(keepingCapacity: true)
        return run(usageOnly: true, finish: { [weak self] saved in
            guard let self else { return }
            if !saved {
                self.pendingOpens.merge(counts) { current, failed in min(current, Int.max - failed) + failed }
            }
        }) { store in
            Update(library: try await store.edit(.recordOpens(counts)))
        }
    }

    private func synchronizeShortcuts(_ desired: [LauncherItem]) {
        guard shortcutAction != nil else { return }
        let next = Dictionary(uniqueKeysWithValues: desired.map { ($0.id, $0) })
        // A restored or externally edited binding must never leave the old keys targeting the new library.
        let changed = knownShortcutIDs.filter { id in
            guard let keys = next[id]?.shortcut else { return true }
            return activeShortcuts[id]?.usesSameKeys(as: keys) != true
        }
        for id in changed { stopShortcut(id: id) }
        shortcutItems = next
        for item in desired {
            guard let shortcut = item.shortcut else { continue }
            do {
                try prepareShortcut(for: item)
                if activeShortcuts[item.id]?.usesSameKeys(as: shortcut) != true {
                    let registration = try shortcuts.register(shortcut)
                    shortcuts.activate(registration, for: .launcherItem(item.id))
                }
                activeShortcuts[item.id] = shortcut
                shortcutProblems[item.id] = nil
            } catch {
                if activeShortcuts[item.id] == nil { stopShortcut(id: item.id) }
                shortcutProblems[item.id] = shortcutMessage(error)
            }
        }
    }

    private func prepareShortcut(for item: LauncherItem) throws {
        try shortcuts.start(.launcherItem(item.id), title: item.name) { [weak self, id = item.id] in
            guard let self, let current = self.shortcutItems[id] else { return }
            self.shortcutAction?(current)
        }
        knownShortcutIDs.insert(item.id)
    }

    private func stopShortcut(id: String) {
        shortcuts.stop(.launcherItem(id))
        knownShortcutIDs.remove(id)
        activeShortcuts[id] = nil
        shortcutProblems[id] = nil
    }

    private func shortcutMessage(_ error: any Error) -> String {
        if let conflict = error as? GlobalShortcutAdapter.Conflict {
            return localized("此快捷键已用于「%@」。", conflict.title)
        }
        if let registration = error as? GlobalShortcutAdapter.RegistrationError, registration.status == -9878 {
            return localized("此快捷键已被系统或其他应用占用。")
        }
        return localized("无法注册此快捷键。")
    }

    @discardableResult
    private func run(
        usageOnly: Bool = false,
        finish: ((Bool) -> Void)? = nil,
        _ operation: @escaping @Sendable (LauncherLibraryStore) async throws -> Update
    ) -> Task<Void, Never>? {
        guard !working, usageOnly || !changingAvailability else { return nil }
        working = true
        if !usageOnly {
            problem = nil
            notice = nil
            onCatalogChange?()
        }
        let work = Task { [weak self, store] in
            var saved = false
            do {
                let updated = try await operation(store)
                if let self, self.enabled {
                    self.setLibrary(updated.library, refreshIndex: !usageOnly || updated.library.sort == .usage)
                }
                if !usageOnly { self?.notice = updated.notice }
                if updated.restoredSnapshot {
                    self?.unavailableItems.removeAll()
                    self?.pendingOpens.removeAll()
                    self?.usageTimer?.cancel()
                    self?.usageTimer = nil
                }
                finish?(true)
                saved = true
                if let self, !usageOnly {
                    self.synchronizeShortcuts(updated.library.shortcutItems)
                    if !self.unavailableItems.isEmpty {
                        let identifiers = Set(updated.library.groups.flatMap { $0.items.map(\.id) })
                        self.unavailableItems.formIntersection(identifiers)
                        if let item = updated.repairedItem { self.unavailableItems.remove(item) }
                    }
                }
            } catch {
                if let self, !usageOnly { self.problem = self.editMessage(error) }
            }
            if !saved { finish?(false) }
            self?.working = false
            self?.catalogWork = nil
            if !usageOnly || self?.library?.sort == .usage { self?.onCatalogChange?() }
            if saved { self?.scheduleUsageWrite() }
        }
        catalogWork = work
        return work
    }

    private func editMessage(_ error: any Error) -> String {
        switch error {
        case LauncherLibrary.Failure.importPreviewExpired:
            return localized("项目库已变化，请重新核对导入预览。")
        case LauncherCustomIcon.Failure.directoryLimit:
            return localized("启动器图标数量已达到上限。")
        case LauncherCustomIcon.Failure.conflictingImage:
            return localized("本地图标副本校验失败，项目库未提交。")
        case LauncherLibrary.Failure.libraryChanged:
            return localized("项目库已在另一处更新，请刷新后重试。")
        case LauncherLibrary.Failure.invalidName:
            return localized("请填写有效名称。")
        case LauncherLibrary.Failure.incompatibleTarget:
            return localized("请为此项目选择相同类型的目标。")
        case LauncherLibrary.Failure.scriptChanged:
            return localized("脚本位置已改变，请核对后重试。")
        case LauncherLibrary.Failure.systemActionChanged:
            return localized("系统操作已变更，请核对后重试。")
        case Failure.unrecognizedTarget:
            return localized("无法识别所选目标。此入口支持应用、普通文件和文件夹。")
        case Failure.unreadableScript:
            return localized("无法读取所选脚本。请检查格式或重新定位。")
        case LauncherLibrary.Failure.shortcutTaken:
            return localized("此快捷键已保存到其他启动器项目。")
        case LauncherLibrary.Failure.snapshotPreviewExpired, LauncherLibrary.Failure.invalidSnapshot,
             LauncherLibrary.Failure.snapshotUnavailable:
            return snapshotMessage(error)
        default:
            return localized("无法读取或保存项目库。")
        }
    }
}
#endif
