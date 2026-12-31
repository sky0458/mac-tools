#if os(macOS)
import AppKit
import MacToolsCore
import UniformTypeIdentifiers

struct LauncherTargetSystem: Sendable {
    enum Destination: Sendable {
        case application(identifier: String, location: URL?)
        case url(URL)
    }

    func resolve(_ target: LauncherItem.Target) -> Destination? {
        switch target {
        case .application(let identifier, let location):
            let verified = location.flatMap {
                $0.isFileURL && Bundle(url: $0)?.bundleIdentifier == identifier ? $0 : nil
            }
            return .application(identifier: identifier, location: verified)
        case .file(let reference):
            guard let url = resolve(reference), let values = try? localValues(url), isOrdinaryFile(values, url: url) else {
                return nil
            }
            return .url(url)
        case .folder(let reference):
            guard let url = resolve(reference), let values = try? localValues(url),
                  values.isDirectory == true, values.isPackage != true else { return nil }
            return .url(url)
        case .website(let url):
            return .url(url)
        }
    }

    @MainActor
    func open(_ destination: Destination) -> Bool {
        switch destination {
        case .application(let identifier, let location):
            if let location, NSWorkspace.shared.open(location) { return true }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else { return false }
            return NSWorkspace.shared.open(url)
        case .url(let url):
            return NSWorkspace.shared.open(url)
        }
    }

    func item(for url: URL) -> LauncherItem? {
        guard url.isFileURL, let values = try? localValues(url) else { return nil }
        let target: LauncherItem.Target
        let name: String
        if values.isApplication == true {
            guard let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier else { return nil }
            name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? url.deletingPathExtension().lastPathComponent
            target = .application(bundleIdentifier: identifier, location: url)
        } else {
            let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            let reference = LauncherFileReference(location: url, bookmark: bookmark)
            name = values.localizedName ?? url.lastPathComponent
            if values.isDirectory == true, values.isPackage != true { target = .folder(reference) }
            else if isOrdinaryFile(values, url: url) { target = .file(reference) }
            else { return nil }
        }
        return LauncherItem(id: UUID().uuidString, name: name, aliases: [url.path], target: target)
    }

    private func resolve(_ reference: LauncherFileReference) -> URL? {
        guard let bookmark = reference.bookmark else { return reference.location }
        var stale = false
        let resolved = try? URL(
            resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
            relativeTo: nil, bookmarkDataIsStale: &stale
        )
        return resolved.flatMap { $0.isFileURL ? $0 : nil }
    }

    private func localValues(_ url: URL) throws -> URLResourceValues {
        try url.resourceValues(forKeys: [
            .isApplicationKey, .isDirectoryKey, .isPackageKey, .isRegularFileKey,
            .isExecutableKey, .contentTypeKey, .localizedNameKey,
        ])
    }

    private func isOrdinaryFile(_ values: URLResourceValues, url: URL) -> Bool {
        let packageDocument = values.isPackage == true && values.isApplication != true
        guard packageDocument || (values.isRegularFile == true && values.isExecutable != true),
              !Self.scriptSuffixes.contains(url.pathExtension.lowercased()) else { return false }
        if let script = UTType("public.script"), values.contentType?.conforms(to: script) == true { return false }
        return true
    }

    private static let scriptSuffixes: Set<String> = ["sh", "bash", "zsh", "command", "scpt", "applescript", "py", "rb"]
}
#endif
