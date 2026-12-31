#if os(macOS)
import Combine
import Foundation
import MacToolsCore

@MainActor
final class LauncherHandler: ObservableObject {
    @Published private(set) var library: LauncherLibrary?
    @Published private(set) var working = false
    @Published private(set) var problem: String?
    var onCatalogChange: (() -> Void)?

    private let store: LauncherLibraryStore
    private let system = LauncherApplicationOpening()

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

    func addApplication(_ url: URL, group: String) {
        guard let item = system.item(for: url) else {
            problem = "无法从所选位置识别应用。"
            onCatalogChange?()
            return
        }
        edit(.addItem(item, group: group))
    }

    func search(_ query: String, group: String? = nil) -> [LauncherItem] {
        library?.search(query, group: group) ?? []
    }

    func open(_ item: LauncherItem) -> Bool {
        guard library?.groups.contains(where: { $0.items.contains(item) }) == true else { return false }
        return system.open(item.target)
    }

    private func run(_ operation: @escaping @Sendable (LauncherLibraryStore) async throws -> LauncherLibrary) {
        guard !working else { return }
        working = true
        problem = nil
        onCatalogChange?()
        Task { [weak self, store] in
            do {
                self?.library = try await operation(store)
            } catch LauncherLibrary.Failure.libraryChanged {
                self?.problem = "项目库已在另一处更新，请刷新后重试。"
            } catch LauncherLibrary.Failure.invalidName {
                self?.problem = "请填写有效名称。"
            } catch {
                self?.problem = "无法读取或保存项目库。"
            }
            self?.working = false
            self?.onCatalogChange?()
        }
    }
}
#endif
