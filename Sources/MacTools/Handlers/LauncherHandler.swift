#if os(macOS)
import MacToolsCore

@MainActor
final class LauncherHandler {
    private let catalog: LauncherCatalog
    private let system = LauncherApplicationOpening()

    init() {
        catalog = LauncherCatalog(items: [
            LauncherItem(id: "com.apple.finder", name: "访达", aliases: ["Finder"],
                         target: .application(bundleIdentifier: "com.apple.finder")),
            LauncherItem(id: "com.apple.systempreferences", name: "系统设置", aliases: ["System Settings"],
                         target: .application(bundleIdentifier: "com.apple.systempreferences")),
            LauncherItem(id: "com.apple.calculator", name: "计算器", aliases: ["Calculator"],
                         target: .application(bundleIdentifier: "com.apple.calculator")),
        ])
    }

    func search(_ query: String) -> [LauncherItem] { catalog.search(query) }

    func open(_ item: LauncherItem) -> Bool { system.open(item.target) }
}
#endif
