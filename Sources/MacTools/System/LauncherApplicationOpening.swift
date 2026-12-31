#if os(macOS)
import AppKit
import MacToolsCore

@MainActor
struct LauncherApplicationOpening {
    func open(_ target: LauncherItem.Target) -> Bool {
        switch target {
        case .application(let identifier):
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else { return false }
            return NSWorkspace.shared.open(url)
        }
    }
}
#endif
