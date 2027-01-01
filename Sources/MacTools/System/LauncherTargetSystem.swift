#if os(macOS)
import AppKit
import CryptoKit
import MacToolsCore
import UniformTypeIdentifiers

struct LauncherTargetSystem: Sendable {
    enum Destination: Sendable {
        case application(identifier: String, location: URL?)
        case url(URL)
        case script(interpreter: URL, location: URL)
        case system(LauncherSystemAction)
    }

    struct Resolution: Sendable {
        let destination: Destination
        var refreshedTarget: LauncherItem.Target? = nil
    }

    func resolve(_ target: LauncherItem.Target) -> Resolution? {
        switch target {
        case .application(let identifier, let location):
            let verified = location.flatMap {
                $0.isFileURL && Bundle(url: $0)?.bundleIdentifier == identifier ? $0 : nil
            }
            return Resolution(destination: .application(identifier: identifier, location: verified))
        case .file(let reference):
            guard let (url, stale) = resolve(reference), let values = try? localValues(url),
                  isOrdinaryFile(values, url: url) else {
                return nil
            }
            let refreshed = refresh(reference, at: url, stale: stale).map(LauncherItem.Target.file)
            return Resolution(destination: .url(url), refreshedTarget: refreshed)
        case .folder(let reference):
            guard let (url, stale) = resolve(reference), let values = try? localValues(url),
                  values.isDirectory == true, values.isPackage != true else { return nil }
            let refreshed = refresh(reference, at: url, stale: stale).map(LauncherItem.Target.folder)
            return Resolution(destination: .url(url), refreshedTarget: refreshed)
        case .website(let url):
            return Resolution(destination: .url(url))
        case .script(let script):
            guard let (url, _) = resolve(script.reference),
                  let language = LauncherScript.Language(pathExtension: url.pathExtension),
                  language == LauncherScript.Language(pathExtension: script.reference.location.pathExtension),
                  let digest = digest(of: url), script.hasReviewed(digest) else { return nil }
            let interpreter = URL(fileURLWithPath: Self.interpreter(for: language))
            return Resolution(destination: .script(interpreter: interpreter, location: url))
        case .system(let action, let reviewed):
            guard reviewed else { return nil }
            return Resolution(destination: .system(action))
        case .needsLocation:
            return nil
        }
    }

    @MainActor
    func open(_ destination: Destination) async -> Bool {
        switch destination {
        case .application(let identifier, let location):
            if let location, NSWorkspace.shared.open(location) { return true }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else { return false }
            return NSWorkspace.shared.open(url)
        case .url(let url):
            return NSWorkspace.shared.open(url)
        case .script(let interpreter, let location):
            return await Self.startScript(interpreter: interpreter, at: location)
        case .system(let action):
            return await LauncherSystemOperations.run(action)
        }
    }

    @MainActor
    func iconLocation(for target: LauncherItem.Target) -> URL? {
        switch target {
        case .application(let identifier, let location):
            return location ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier)
        case .file(let reference), .folder(let reference):
            return reference.location
        case .website, .script, .system, .needsLocation:
            return nil
        }
    }

    func prepareRolanImport(_ preview: RolanMigrationPreview, batch: String) throws -> [LauncherGroup] {
        let prefix = Self.rolanPrefix(format: preview.format, batch: batch)
        return try preview.groups.map { group in
            let items = try group.items.map { item in
                try Task.checkCancellation()
                return LauncherItem(id: prefix + item.id, name: item.name, target: importedTarget(item.target),
                                    shortcut: item.shortcut, usageCount: item.usageCount)
            }
            return LauncherGroup(id: prefix + group.id, name: group.name, items: items, emoji: group.emoji)
        }
    }

    static func rolanPrefix(format: RolanMigrationPreview.Format, batch: String) -> String {
        format == .csv ? "rolan-csv-\(batch)-" : "rolan-"
    }

    private func importedTarget(_ target: RolanMigrationPreview.Target) -> LauncherItem.Target {
        switch target {
        case .website(let url):
            return .website(url)
        case .system(let action):
            return .system(action: action, reviewed: false)
        case .local(let type, let path, let bookmark, _):
            let kind: LauncherItem.Target.Kind = switch type {
            case .application: .application
            case .file: .file
            case .folder: .folder
            case .script: .script
            }
            let url: URL?
            if let bookmark {
                var stale = false
                let resolved = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                        relativeTo: nil, bookmarkDataIsStale: &stale)
                url = resolved.flatMap { RolanMigrationPreview.localFileURL($0.absoluteString) }
            } else {
                url = path.flatMap(RolanMigrationPreview.localFileURL)
            }
            if let url {
                let resolved = type == .script ? scriptItem(for: url) : item(for: url)
                if let resolved, resolved.target.kind == kind { return resolved.target }
            }
            return .needsLocation(kind: kind, original: path)
        }
    }

    func item(for url: URL) -> LauncherItem? {
        if !url.isFileURL {
            guard let website = LauncherItem.Target.websiteAddress(url.absoluteString), let host = website.host else {
                return nil
            }
            return LauncherItem(id: UUID().uuidString, name: host, aliases: [website.absoluteString],
                                target: .website(website))
        }
        guard let values = try? localValues(url) else { return nil }
        let target: LauncherItem.Target
        let name: String
        if values.isApplication == true {
            guard let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier else { return nil }
            name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? url.deletingPathExtension().lastPathComponent
            target = .application(bundleIdentifier: identifier, location: url)
        } else {
            let reference = LauncherFileReference(location: url, bookmark: bookmark(for: url))
            name = values.localizedName ?? url.lastPathComponent
            if values.isDirectory == true, values.isPackage != true { target = .folder(reference) }
            else if isOrdinaryFile(values, url: url) { target = .file(reference) }
            else { return nil }
        }
        return LauncherItem(id: UUID().uuidString, name: name, aliases: [url.path], target: target)
    }

    func scriptItem(for url: URL) -> LauncherItem? {
        guard url.isFileURL, LauncherScript.Language(pathExtension: url.pathExtension) != nil,
              let values = try? localValues(url), values.isRegularFile == true else { return nil }
        let reference = LauncherFileReference(location: url, bookmark: bookmark(for: url))
        return LauncherItem(
            id: UUID().uuidString, name: values.localizedName ?? url.lastPathComponent, aliases: [url.path],
            target: .script(LauncherScript(reference: reference))
        )
    }

    func digest(for script: LauncherScript) -> String? {
        guard let (url, _) = resolve(script.reference),
              let language = LauncherScript.Language(pathExtension: url.pathExtension),
              language == LauncherScript.Language(pathExtension: script.reference.location.pathExtension) else {
            return nil
        }
        return digest(of: url)
    }

    private func digest(of url: URL) -> String? {
        guard (try? localValues(url).isRegularFile) == true,
              let input = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? input.close() }
        var digest = SHA256()
        do {
            while let bytes = try input.read(upToCount: 64 * 1024), !bytes.isEmpty {
                digest.update(data: bytes)
            }
            return digest.finalize().map { String(format: "%02x", $0) }.joined()
        } catch {
            return nil
        }
    }

    private static func interpreter(for language: LauncherScript.Language) -> String {
        switch language {
        case .shell: "/bin/sh"
        case .zsh: "/bin/zsh"
        case .bash: "/bin/bash"
        case .appleScript: "/usr/bin/osascript"
        case .python: "/usr/bin/python3"
        case .ruby: "/usr/bin/ruby"
        }
    }

    @concurrent
    private static func startScript(interpreter: URL, at url: URL) async -> Bool {
        guard !Task.isCancelled, FileManager.default.isExecutableFile(atPath: interpreter.path) else { return false }
        let process = Process()
        process.executableURL = interpreter
        process.arguments = [url.path]
        process.currentDirectoryURL = url.deletingLastPathComponent()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            return true
        } catch {
            return false
        }
    }

    private func resolve(_ reference: LauncherFileReference) -> (url: URL, stale: Bool)? {
        guard let bookmark = reference.bookmark else { return (reference.location, true) }
        var stale = false
        let resolved = try? URL(
            resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
            relativeTo: nil, bookmarkDataIsStale: &stale
        )
        guard let resolved, resolved.isFileURL else { return nil }
        return (resolved, stale)
    }

    private func refresh(_ reference: LauncherFileReference, at url: URL, stale: Bool) -> LauncherFileReference? {
        guard stale || url.standardizedFileURL != reference.location.standardizedFileURL else { return nil }
        guard let bookmark = bookmark(for: url) else { return nil }
        return LauncherFileReference(location: url, bookmark: bookmark)
    }

    private func bookmark(for url: URL) -> Data? {
        try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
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
