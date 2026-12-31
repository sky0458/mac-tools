#if os(macOS)
import Combine
import Foundation
import MacToolsCore

@MainActor
final class LauncherHandler: ObservableObject {
    private enum Failure: Error { case unrecognizedTarget }

    @Published private(set) var library: LauncherLibrary?
    @Published private(set) var working = false
    @Published private(set) var problem: String?
    @Published private(set) var unavailableItems: Set<String> = []
    var onCatalogChange: (() -> Void)?

    private let store: LauncherLibraryStore
    private let system = LauncherTargetSystem()

    init(store: LauncherLibraryStore) { self.store = store }

    func loadIfNeeded() {
        if library == nil { reload() }
    }

    func reload() {
        run { try await $0.load() }
    }

    func edit(_ edit: LauncherLibrary.Edit) {
        run { try await $0.edit(edit) }
    }

    func addLocalTarget(_ url: URL, group: String) {
        let system = self.system
        run { store in
            let item = await Task.detached(priority: .userInitiated) { system.item(for: url) }.value
            guard let item else { throw Failure.unrecognizedTarget }
            return try await store.edit(.addItem(item, group: group))
        }
    }

    func addWebsite(_ address: String, group: String) {
        guard let website = LauncherItem.Target.websiteAddress(address), let host = website.host else {
            problem = "请输入有效的 HTTP 或 HTTPS 地址。"
            onCatalogChange?()
            return
        }
        let item = LauncherItem(id: UUID().uuidString, name: host, aliases: [website.absoluteString], target: .website(website))
        edit(.addItem(item, group: group))
    }

    func search(_ query: String, group: String? = nil) -> [LauncherItem] {
        library?.search(query, group: group) ?? []
    }

    func open(_ item: LauncherItem) async -> Bool {
        let system = self.system
        let destination = await Task.detached(priority: .userInitiated) { system.resolve(item.target) }.value
        guard !Task.isCancelled, library?.groups.contains(where: { $0.items.contains(item) }) == true else { return false }
        if let destination, system.open(destination) {
            unavailableItems.remove(item.id)
            return true
        }
        unavailableItems.insert(item.id)
        return false
    }

    private func run(_ operation: @escaping @Sendable (LauncherLibraryStore) async throws -> LauncherLibrary) {
        guard !working else { return }
        working = true
        problem = nil
        onCatalogChange?()
        Task { [weak self, store] in
            do {
                let updated = try await operation(store)
                self?.library = updated
                if let self, !self.unavailableItems.isEmpty {
                    let identifiers = Set(updated.groups.flatMap { $0.items.map(\.id) })
                    self.unavailableItems.formIntersection(identifiers)
                }
            } catch LauncherLibrary.Failure.libraryChanged {
                self?.problem = "项目库已在另一处更新，请刷新后重试。"
            } catch LauncherLibrary.Failure.invalidName {
                self?.problem = "请填写有效名称。"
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
