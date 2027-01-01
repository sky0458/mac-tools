#if os(macOS)
import AppKit
import MacToolsCore

@MainActor
final class MenuBarInventoryHandler {
    private let system = MenuBarInventoryAdapter()
    private let placement = MenuBarPlacementReader()
    private let accessibility = AccessibilityAdapter()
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

    func open(_ selected: MenuBarTextItem) async -> String {
        guard accessibility.granted else { return localized("请先授予辅助功能权限，或从菜单栏打开项目。") }
        guard let current = await system.inventory(),
              let matching = current.first(where: { selected.matchesVisibleActivation($0) }),
              let application = NSRunningApplication(processIdentifier: matching.pid),
              application.launchDate == matching.ownerStartedAt, application.bundleIdentifier == matching.bundleID,
              let point = placement.activationPoint(for: matching) else {
            return localized("项目已移走或无法确认，请先刷新列表。")
        }
        return MenuBarItemActivation.press(at: point, ownedBy: matching.pid)
            ? localized("已向选中项目发送打开请求。") : localized("此项目未响应辅助功能打开，可在菜单栏直接打开。")
    }
}
#endif
