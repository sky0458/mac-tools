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
    }

    @Published private(set) var library: LauncherLibrary?
    @Published private(set) var working = false
    @Published private(set) var problem: String?
    @Published private(set) var notice: String?
    @Published private(set) var unavailableItems: Set<String> = []
    var onCatalogChange: (() -> Void)?

    private let store: LauncherLibraryStore
    private let system = LauncherTargetSystem()

    init(store: LauncherLibraryStore) { self.store = store }

    func loadIfNeeded() {
        if library == nil { reload() }
    }

    func reload() {
        run { Update(library: try await $0.load()) }
    }

    func edit(_ edit: LauncherLibrary.Edit) {
        run { Update(library: try await $0.edit(edit)) }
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
            let notice = skipped > 0 ? "已添加 \(items.count) 项，跳过 \(skipped) 项。" : nil
            return Update(library: library, notice: notice)
        }
        return true
    }

    func addWebsite(_ address: String, group: String) {
        guard let website = LauncherItem.Target.websiteAddress(address) else {
            problem = "请输入有效的 HTTP 或 HTTPS 地址。"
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
            return Update(library: library, notice: "已更新「\(item.name)」的位置。", repairedItem: item.id)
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
            return Update(library: library, notice: "已核验「\(item.name)」。", repairedItem: item.id)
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

    func search(_ query: String, group: String? = nil) -> [LauncherItem] {
        library?.search(query, group: group) ?? []
    }

    func open(_ item: LauncherItem, systemConfirmed: Bool = false) async -> OpenResult {
        if case .script(let script) = item.target, script.reviewedDigest == nil { return .scriptNeedsReview }
        if case .system(let action, let reviewed) = item.target {
            guard reviewed else { return .actionNeedsReview }
            guard action.mayRun(reviewed: reviewed, confirmed: systemConfirmed) else { return .confirmationRequired }
        }
        let system = self.system
        let resolved = await Task.detached(priority: .userInitiated) { system.resolve(item.target) }.value
        guard !Task.isCancelled, library?.groups.contains(where: { $0.items.contains(item) }) == true else {
            return .unavailable
        }
        if let resolved, await system.open(resolved.destination) {
            unavailableItems.remove(item.id)
            if let target = resolved.refreshedTarget { edit(.rebindItem(id: item.id, target: target)) }
            return .opened
        }
        unavailableItems.insert(item.id)
        if case .system(let action, _) = item.target, action.requiresAutomation {
            problem = "系统操作未完成，请检查自动化权限。"
            onCatalogChange?()
            return .automationUnavailable
        }
        return item.target.kind == .script && resolved == nil ? .scriptNeedsReview : .unavailable
    }

    private func run(_ operation: @escaping @Sendable (LauncherLibraryStore) async throws -> Update) {
        guard !working else { return }
        working = true
        problem = nil
        notice = nil
        onCatalogChange?()
        Task { [weak self, store] in
            do {
                let updated = try await operation(store)
                self?.library = updated.library
                self?.notice = updated.notice
                if let self, !self.unavailableItems.isEmpty {
                    let identifiers = Set(updated.library.groups.flatMap { $0.items.map(\.id) })
                    self.unavailableItems.formIntersection(identifiers)
                    if let item = updated.repairedItem { self.unavailableItems.remove(item) }
                }
            } catch LauncherLibrary.Failure.libraryChanged {
                self?.problem = "项目库已在另一处更新，请刷新后重试。"
            } catch LauncherLibrary.Failure.invalidName {
                self?.problem = "请填写有效名称。"
            } catch LauncherLibrary.Failure.incompatibleTarget {
                self?.problem = "请为此项目选择相同类型的目标。"
            } catch LauncherLibrary.Failure.scriptChanged {
                self?.problem = "脚本位置已改变，请核对后重试。"
            } catch LauncherLibrary.Failure.systemActionChanged {
                self?.problem = "系统操作已变更，请核对后重试。"
            } catch Failure.unrecognizedTarget {
                self?.problem = "无法识别所选目标。此入口支持应用、普通文件和文件夹。"
            } catch Failure.unreadableScript {
                self?.problem = "无法读取所选脚本。请检查格式或重新定位。"
            } catch {
                self?.problem = "无法读取或保存项目库。"
            }
            self?.working = false
            self?.onCatalogChange?()
        }
    }
}
#endif
