#if os(macOS)
import Combine
import Foundation
import MacToolsCore

@MainActor
final class LauncherHandler: ObservableObject {
    private enum Failure: Error { case unrecognizedTarget }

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
            let items = await Task.detached(priority: .userInitiated) {
                var seen = Set<URL>()
                return urls.compactMap { url in
                    seen.insert(url).inserted ? system.item(for: url) : nil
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
            let candidate = await Task.detached(priority: .userInitiated) { system.item(for: url) }.value
            guard let candidate else { throw Failure.unrecognizedTarget }
            let library = try await store.edit(.rebindItem(id: item.id, target: candidate.target))
            return Update(library: library, notice: "已更新「\(item.name)」的位置。", repairedItem: item.id)
        }
    }

    func search(_ query: String, group: String? = nil) -> [LauncherItem] {
        library?.search(query, group: group) ?? []
    }

    func open(_ item: LauncherItem) async -> Bool {
        let system = self.system
        let resolved = await Task.detached(priority: .userInitiated) { system.resolve(item.target) }.value
        guard !Task.isCancelled, library?.groups.contains(where: { $0.items.contains(item) }) == true else { return false }
        if let resolved, system.open(resolved.destination) {
            unavailableItems.remove(item.id)
            if let target = resolved.refreshedTarget { edit(.rebindItem(id: item.id, target: target)) }
            return true
        }
        unavailableItems.insert(item.id)
        return false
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
            } catch Failure.unrecognizedTarget {
                self?.problem = "无法识别所选目标。此入口支持应用、普通文件和文件夹。"
            } catch {
                self?.problem = "无法读取或保存项目库。"
            }
            self?.working = false
            self?.onCatalogChange?()
        }
    }
}
#endif
