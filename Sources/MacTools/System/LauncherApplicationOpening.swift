#if os(macOS)
import AppKit
import MacToolsCore

@MainActor
struct LauncherApplicationOpening {
    func open(_ target: LauncherItem.Target) -> Bool {
        switch target {
        case .application(let identifier, let location):
            if let location, location.isFileURL, Bundle(url: location)?.bundleIdentifier == identifier,
               NSWorkspace.shared.open(location) { return true }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else { return false }
            return NSWorkspace.shared.open(url)
        }
    }

    func item(for application: URL) -> LauncherItem? {
        guard application.isFileURL, let bundle = Bundle(url: application),
              let identifier = bundle.bundleIdentifier else { return nil }
        let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? application.deletingPathExtension().lastPathComponent
        return LauncherItem(
            id: UUID().uuidString, name: name,
            target: .application(bundleIdentifier: identifier, location: application)
        )
    }
}
#endif
