#if os(macOS)
import MacToolsCore

@MainActor
final class MenuBarInventoryHandler {
    private let system = MenuBarInventoryAdapter()
    private var candidates: [MenuBarTextItem] = []
    private(set) var available = false

    func reload() async {
        let inventory = await system.inventory()
        available = inventory != nil
        candidates = inventory ?? []
    }

    func items(matching query: String) -> [MenuBarTextItem] {
        MenuBarTextList.visibleItems(candidates, matching: query)
    }
}
#endif
