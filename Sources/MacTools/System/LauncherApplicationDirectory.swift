#if os(macOS)
import Darwin
import Dispatch
import Foundation
import MacToolsCore

enum LauncherApplicationDirectory {
    private static var roots: [URL] {
        [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices/Applications", isDirectory: true),
        ]
    }

    static var watchedDirectories: [URL] {
        roots.flatMap { [$0, $0.appendingPathComponent("Utilities", isDirectory: true)] }
    }

    static func scan() throws -> [LauncherItem] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        var applications: [LauncherItem] = []
        var seen = Set<String>()
        for root in roots {
            guard let paths = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in paths {
                try Task.checkCancellation()
                if paths.level >= 3 { paths.skipDescendants() }
                guard url.pathExtension.lowercased() == "app",
                      let attributes = try? url.resourceValues(forKeys: Set(keys)),
                      attributes.isDirectory == true, attributes.isSymbolicLink != true,
                      let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier,
                      !identifier.isEmpty, seen.insert(identifier.lowercased()).inserted else { continue }
                let name = FileManager.default.displayName(atPath: url.path)
                applications.append(LauncherItem(id: "installed:\(identifier)", name: name, aliases: [identifier],
                                                 target: .application(bundleIdentifier: identifier, location: url)))
                if applications.count == 1024 { return sorted(applications) }
            }
        }
        return sorted(applications)
    }

    private static func sorted(_ applications: [LauncherItem]) -> [LauncherItem] {
        applications.sorted { first, second in
            let order = first.name.localizedStandardCompare(second.name)
            return order == .orderedSame ? first.id < second.id : order == .orderedAscending
        }
    }
}

@MainActor
final class LauncherApplicationDirectoryMonitor {
    private var sources: [any DispatchSourceFileSystemObject] = []

    func start(changed: @escaping @MainActor @Sendable () -> Void) {
        stop()
        for directory in LauncherApplicationDirectory.watchedDirectories {
            let descriptor = open(directory.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: [.write, .rename, .delete, .revoke], queue: .global(qos: .utility)
            )
            source.setEventHandler { Task { @MainActor in changed() } }
            source.setCancelHandler { _ = close(descriptor) }
            sources.append(source)
            source.resume()
        }
    }

    func stop() {
        for source in sources { source.cancel() }
        sources.removeAll()
    }
}
#endif
