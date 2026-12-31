import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Stores the portable workspace and keeps application recovery drafts outside it.
public struct NotesWorkspaceRepository: Sendable {
    public enum Failure: Error, Equatable {
        case unavailable, unsafeFile, sizeLimit, verificationFailed
    }

    private let root: URL
    private let recoveryRoot: URL

    public init(root: URL, recoveryRoot: URL) {
        self.root = root
        self.recoveryRoot = recoveryRoot
    }

    private var index: URL { root.appendingPathComponent("workspace.json", isDirectory: false) }
    private var bodies: URL { root.appendingPathComponent("notes", isDirectory: true) }
    private var history: URL { root.appendingPathComponent(".recovery", isDirectory: true) }

    func lease(createRoot: Bool = false) throws -> ExclusiveFileLease {
        try ExclusiveFileLease(directory: root, scope: .notes, createDirectoryIfMissing: createRoot)
    }

    func prepareWorkspace() throws {
        for directory in [bodies, history, root.appendingPathComponent("assets", isDirectory: true)] {
            try prepare(directory)
        }
    }

    func verifyWorkspaceFolders() throws {
        for directory in [bodies, history, root.appendingPathComponent("assets", isDirectory: true)] {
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
        return try read(index, limit: NotesWorkspace.maximumIndexBytes)
    }

    func saveIndex(_ workspace: NotesWorkspace, replacing expected: Data?) throws {
        let limit = NotesWorkspace.maximumIndexBytes
        guard try read(index, limit: limit) == expected else { throw NotesWorkspace.Failure.workspaceChanged }
        let bytes = try JSONEncoder().encode(workspace)
        if let expected {
            try verifyDirectory(history)
            try write(expected, to: history.appendingPathComponent("workspace.json"), limit: limit)
        }
        guard try read(index, limit: limit) == expected else { throw NotesWorkspace.Failure.workspaceChanged }
        try write(bytes, to: index, limit: limit)
    }

    func readNote(_ id: UUID) throws -> Data? {
        try verifyDirectory(bodies)
        return try read(bodyURL(id), limit: NotesWorkspace.maximumTextBytes)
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

    func retainDraft(_ bytes: Data, workspace: UUID, note: UUID) throws -> URL {
        try prepare(recoveryRoot)
        let destination = recoveryRoot.appendingPathComponent("\(draftPrefix(workspace, note))\(UUID().uuidString).md")
        try write(bytes, to: destination, limit: NotesWorkspace.maximumTextBytes)
        return destination
    }

    func latestDraft(workspace: UUID, note: UUID) throws -> URL? {
        try verifyDirectory(recoveryRoot)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
        let prefix = draftPrefix(workspace, note)
        let files = try FileManager.default.contentsOfDirectory(at: recoveryRoot, includingPropertiesForKeys: Array(keys))
        return files.compactMap { candidate -> (url: URL, modified: Date)? in
            guard candidate.pathExtension == "md", candidate.lastPathComponent.hasPrefix(prefix),
                  let values = try? candidate.resourceValues(forKeys: keys), values.isRegularFile == true,
                  values.isSymbolicLink != true, let modified = values.contentModificationDate else { return nil }
            return (candidate, modified)
        }.max { $0.modified < $1.modified }?.url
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
        _ = try copyFolder(root.appendingPathComponent("assets"), into: stage, kind: .assets,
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
                let suffix = ".previous.md"
                return name == "workspace.json" || (name.hasSuffix(suffix) && UUID(uuidString: String(name.dropLast(suffix.count))) != nil)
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
                  let bytes = try read(source, limit: limit) else { throw Failure.unsafeFile }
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

    private func read(_ file: URL, limit: Int) throws -> Data? {
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            if errno == ENOENT { return nil }
            throw Failure.unsafeFile
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0, metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            throw Failure.unsafeFile
        }
        guard metadata.st_size >= 0, metadata.st_size <= Int64(limit) else { throw Failure.sizeLimit }
        let bytes = try handle.read(upToCount: limit + 1) ?? Data()
        guard bytes.count <= limit else { throw Failure.sizeLimit }
        return bytes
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
        guard try read(destination, limit: limit) == bytes else { throw Failure.verificationFailed }
    }
}
