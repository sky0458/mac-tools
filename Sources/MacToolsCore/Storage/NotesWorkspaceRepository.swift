import Foundation

/// Stores the portable workspace and keeps application recovery drafts outside it.
public struct NotesWorkspaceRepository: Sendable {
    public typealias Failure = BoundedFileReader.Failure

    private let root: URL
    private let recoveryRoot: URL

    public init(root: URL, recoveryRoot: URL) {
        self.root = root
        self.recoveryRoot = recoveryRoot
    }

    private var index: URL { root.appendingPathComponent("workspace.json", isDirectory: false) }
    private var bodies: URL { root.appendingPathComponent("notes", isDirectory: true) }
    private var assets: URL { root.appendingPathComponent("assets", isDirectory: true) }
    private var history: URL { root.appendingPathComponent(".recovery", isDirectory: true) }

    var hasIndex: Bool { FileManager.default.fileExists(atPath: index.path) }

    func lease(createRoot: Bool = false) throws -> ExclusiveFileLease {
        try ExclusiveFileLease(directory: root, scope: .notes, createDirectoryIfMissing: createRoot)
    }

    func prepareWorkspace() throws {
        for directory in [bodies, history, assets] {
            try prepare(directory)
        }
    }

    func verifyWorkspaceFolders() throws {
        for directory in [bodies, history, assets] {
            try verifyDirectory(directory)
        }
    }

    func verifyEmptyWorkspace() throws {
        let entries = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        for entry in entries {
            switch entry.lastPathComponent {
            case ".DS_Store", ExclusiveFileLease.Scope.notes.rawValue:
                continue
            case "notes", "assets", ".recovery":
                try verifyDirectory(entry)
                guard try FileManager.default.contentsOfDirectory(atPath: entry.path).isEmpty else {
                    throw NotesWorkspace.Failure.directoryNotEmpty
                }
            default:
                throw NotesWorkspace.Failure.directoryNotEmpty
            }
        }
    }

    func readIndex() throws -> (workspace: NotesWorkspace, bytes: Data)? {
        guard let bytes = try readIndexBytes() else { return nil }
        return (try JSONDecoder().decode(NotesWorkspace.self, from: bytes), bytes)
    }

    func readIndexBytes() throws -> Data? {
        try verifyDirectory(root)
        return try BoundedFileReader.read(index, limit: NotesWorkspace.maximumIndexBytes)
    }

    func saveIndex(_ workspace: NotesWorkspace, replacing expected: Data?) throws {
        let limit = NotesWorkspace.maximumIndexBytes
        guard try BoundedFileReader.read(index, limit: limit) == expected else { throw NotesWorkspace.Failure.workspaceChanged }
        let bytes = try JSONEncoder().encode(workspace)
        if let expected {
            try verifyDirectory(history)
            try write(expected, to: history.appendingPathComponent("workspace.json"), limit: limit)
        }
        guard try BoundedFileReader.read(index, limit: limit) == expected else { throw NotesWorkspace.Failure.workspaceChanged }
        try write(bytes, to: index, limit: limit)
    }

    func readNote(_ id: UUID) throws -> Data? {
        try verifyDirectory(bodies)
        return try BoundedFileReader.read(bodyURL(id), limit: NotesWorkspace.maximumTextBytes)
    }

    func createNote(_ id: UUID) throws {
        try verifyDirectory(bodies)
        try Data().write(to: bodyURL(id), options: .withoutOverwriting)
    }

    func saveNote(_ bytes: Data, id: UUID, replacing expected: Data) throws -> Bool {
        guard try readNote(id) == expected else { return false }
        try verifyDirectory(history)
        let previous = history.appendingPathComponent("\(NotesWorkspace.key(id)).previous.md")
        try write(expected, to: previous, limit: NotesWorkspace.maximumTextBytes)
        guard try readNote(id) == expected else { return false }
        try write(bytes, to: bodyURL(id), limit: NotesWorkspace.maximumTextBytes)
        return true
    }

    func storeImage(_ image: NoteImage) throws -> NoteAttachment {
        try verifyDirectory(assets)
        let name = "\(image.contentID).\(image.format.rawValue)"
        let destination = assets.appendingPathComponent(name)
        let limit = NotesWorkspace.maximumAssetBytes
        if let existing = try BoundedFileReader.read(destination, limit: limit) {
            guard existing == image.bytes else { throw NoteImage.Failure.assetConflict }
        } else {
            let temporary = assets.appendingPathComponent(".asset-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: temporary) }
            try write(image.bytes, to: temporary, limit: limit)
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
        return NoteAttachment(fileName: name)
    }

    func readImage(_ reference: NoteAssetReference) throws -> Data? {
        try verifyDirectory(assets)
        return try BoundedFileReader.read(assets.appendingPathComponent(reference.fileName), limit: NotesWorkspace.maximumAssetBytes)
    }

    func retainDraft(_ bytes: Data, workspace: UUID, note: UUID) throws -> URL {
        try prepare(recoveryRoot)
        let destination = recoveryRoot.appendingPathComponent("\(draftPrefix(workspace, note))\(UUID().uuidString).md")
        try write(bytes, to: destination, limit: NotesWorkspace.maximumTextBytes)
        return destination
    }

    func latestDraft(workspace: UUID, note: UUID) throws -> URL? {
        try latestDrafts(workspace: workspace, notes: [note])[note]
    }

    func latestDrafts(workspace: UUID, notes: Set<UUID>) throws -> [UUID: URL] {
        guard !notes.isEmpty else { return [:] }
        let local: [UUID: URL]
        do {
            try verifyDirectory(recoveryRoot)
            local = try latestLocalDrafts(workspace: workspace, notes: notes)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            local = [:]
        }
        let unresolved = notes.subtracting(local.keys)
        guard !unresolved.isEmpty, (try? verifyDirectory(history)) != nil else { return local }
        var result = local
        for note in unresolved {
            let imported = history.appendingPathComponent("\(NotesWorkspace.key(note)).imported.md")
            if (try? readDraft(at: imported)) != nil { result[note] = imported }
        }
        return result
    }

    func readDraft(at location: URL) throws -> Data? {
        try BoundedFileReader.read(location, limit: NotesWorkspace.maximumTextBytes)
    }

    private func latestLocalDrafts(workspace: UUID, notes: Set<UUID>) throws -> [UUID: URL] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
        let prefix = "\(NotesWorkspace.key(workspace))-"
        let files = try FileManager.default.contentsOfDirectory(at: recoveryRoot, includingPropertiesForKeys: Array(keys))
        var newest: [UUID: (url: URL, date: Date)] = [:]
        for candidate in files where candidate.pathExtension == "md" && candidate.lastPathComponent.hasPrefix(prefix) {
            let remaining = candidate.lastPathComponent.dropFirst(prefix.count)
            guard let id = UUID(uuidString: String(remaining.prefix(36))), notes.contains(id), remaining.dropFirst(36).first == "-",
                  let values = try? candidate.resourceValues(forKeys: keys), values.isRegularFile == true,
                  values.isSymbolicLink != true, let modified = values.contentModificationDate else { continue }
            if newest[id].map({ $0.date >= modified }) != true { newest[id] = (candidate, modified) }
        }
        return newest.mapValues { $0.url }
    }

    func backup(to parent: URL, index bytes: Data, requiredNotes: Set<String>, at date: Date) throws -> URL {
        guard parent.isFileURL else { throw NotesWorkspace.Failure.backupDestination }
        let sourcePath = root.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()
        let destinationPath = parent.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()
        guard destinationPath != sourcePath, !destinationPath.hasPrefix(sourcePath + "/") else {
            throw NotesWorkspace.Failure.backupDestination
        }
        try verifyDirectory(parent)
        let token = UUID().uuidString
        let timestamp = ISO8601DateFormatter().string(from: date).replacingOccurrences(of: ":", with: "-")
        let stage = parent.appendingPathComponent(".mac-tools-notes-\(token)", isDirectory: true)
        let final = parent.appendingPathComponent("MacTools-Notes-\(timestamp)-\(token.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(
            at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        var committed = false
        defer { if !committed { try? FileManager.default.removeItem(at: stage) } }

        let copied = try copyFolder(bodies, into: stage, kind: .notes, limit: NotesWorkspace.maximumTextBytes)
        guard requiredNotes.isSubset(of: copied) else { throw NotesWorkspace.Failure.unknownNote }
        _ = try copyFolder(assets, into: stage, kind: .assets,
                           limit: NotesWorkspace.maximumAssetBytes)
        _ = try copyFolder(history, into: stage, kind: .history, limit: NotesWorkspace.maximumIndexBytes)
        try write(bytes, to: stage.appendingPathComponent("workspace.json"), limit: NotesWorkspace.maximumIndexBytes)
        guard try readIndexBytes() == bytes else { throw NotesWorkspace.Failure.workspaceChanged }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: stage, to: final)
        committed = true
        return final
    }

    private enum BackupFolder {
        case notes, assets, history

        func includes(_ url: URL) -> Bool {
            let name = url.lastPathComponent
            switch self {
            case .notes:
                return url.pathExtension == "md" && UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil
            case .assets:
                return ["png", "jpg", "jpeg"].contains(url.pathExtension.lowercased())
            case .history:
                return name == "workspace.json" || [".previous.md", ".imported.md"].contains { suffix in
                    name.hasSuffix(suffix) && UUID(uuidString: String(name.dropLast(suffix.count))) != nil
                }
            }
        }

        var directoryName: String {
            switch self {
            case .notes: "notes"
            case .assets: "assets"
            case .history: ".recovery"
            }
        }
    }

    private func copyFolder(_ directory: URL, into stage: URL, kind: BackupFolder, limit: Int) throws -> Set<String> {
        try verifyDirectory(directory)
        let destination = stage.appendingPathComponent(kind.directoryName, isDirectory: true)
        try prepare(destination)
        let sources = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                 options: [.skipsHiddenFiles])
        var names = Set<String>()
        var foldedNames = Set<String>()
        for source in sources where kind.includes(source) {
            try Task.checkCancellation()
            let name = source.lastPathComponent
            guard name.utf8.count <= 240, !name.contains(":"), !name.hasSuffix(" "),
                  foldedNames.insert(name.precomposedStringWithCanonicalMapping.lowercased()).inserted,
                  let bytes = try BoundedFileReader.read(source, limit: limit) else { throw Failure.unsafeFile }
            try write(bytes, to: destination.appendingPathComponent(name), limit: limit)
            names.insert(name)
        }
        return names
    }

    static func export(_ bytes: Data, to destination: URL) throws {
        try bytes.write(to: destination, options: .atomic)
    }

    private func bodyURL(_ id: UUID) -> URL { bodies.appendingPathComponent("\(NotesWorkspace.key(id)).md") }

    private func draftPrefix(_ workspace: UUID, _ note: UUID) -> String {
        "\(NotesWorkspace.key(workspace))-\(NotesWorkspace.key(note))-"
    }

    private func prepare(_ directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        try verifyDirectory(directory)
    }

    private func verifyDirectory(_ directory: URL) throws {
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw Failure.unsafeFile }
    }

    private func write(_ bytes: Data, to destination: URL, limit: Int) throws {
        guard bytes.count <= limit else { throw Failure.sizeLimit }
        do {
            let values = try destination.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { throw Failure.unsafeFile }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            // Atomic writes create a new ordinary file here.
        }
        try bytes.write(to: destination, options: .atomic)
        guard try BoundedFileReader.read(destination, limit: limit) == bytes else { throw Failure.verificationFailed }
    }
}
