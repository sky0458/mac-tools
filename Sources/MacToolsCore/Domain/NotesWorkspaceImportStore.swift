import Foundation

/// Stages and verifies a selected PA Notes workspace before creating a managed copy.
public actor NotesWorkspaceImportStore {
    public enum Failure: Error, Equatable {
        case missingIndex, incompatibleVersion(Int), invalidIndex, noUsableNotes, sourceChanged, invalidPreview, duplicateWorkspace
    }

    public enum Destination: Sendable { case importWorkspace, keepExisting, copy }

    public struct Preview: Sendable {
        public let token: UUID
        public let name: String
        public let groupCount: Int
        public let noteCount: Int
        public let trashCount: Int
        public let openCount: Int
        public let skippedNotes: Int
        public let assetCount: Int
        public let missingImages: Int
        public let skippedFiles: Int
        public let recoveryCount: Int
        public let hasDuplicate: Bool
    }

    public struct Receipt: Sendable {
        public let directory: URL
        public let name: String
        public let reusedExisting: Bool
    }

    private struct Staged: Sendable {
        let preview: Preview
        let directory: URL
        let workspace: NotesWorkspace
    }

    private struct IndexVersion: Decodable { let version: Int }
    private let repository: NotesImportRepository?
    private let validateImage: @Sendable (Data) -> Bool
    private var pending: Staged?

    public init(base: URL?, validateImage: @escaping @Sendable (Data) -> Bool) {
        repository = base.map { NotesImportRepository(base: $0) }
        self.validateImage = validateImage
    }

    /// Preserves source bytes in a verified temporary directory for the confirmation step.
    public func inspect(_ source: URL) throws -> Preview {
        guard let repository else { throw BoundedFileReader.Failure.unavailable }
        guard source.isFileURL else { throw BoundedFileReader.Failure.unsafeFile }
        discard()
        guard let bytes = try repository.readIndex(at: source) else { throw Failure.missingIndex }
        let workspace = try Self.workspace(from: bytes)
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        let stage = try repository.stage()
        var completed = false
        defer { if !completed { repository.discard(stage) } }

        let bodies = try stageBodies(workspace, from: source, to: stage, in: repository)
        if !workspace.notes.isEmpty, bodies.included.isEmpty { throw Failure.noUsableNotes }
        let retained = try workspace.importedCopy(keeping: bodies.included)
        let assets = try stageAssets(from: source, to: stage, in: repository)
        let recovery = try stageRecovery(workspace: retained, from: source, to: stage, in: repository)
        guard try repository.readIndex(at: source) == bytes else { throw Failure.sourceChanged }
        try repository.writeIndex(JSONEncoder().encode(retained), to: stage)
        let preview = Preview(token: UUID(), name: retained.name, groupCount: retained.groups.count,
                              noteCount: retained.notes.count, trashCount: retained.notes.values.filter(\.trashed).count,
                              openCount: retained.notes.values.filter(\.open).count,
                              skippedNotes: workspace.notes.count - retained.notes.count, assetCount: assets.copied.count,
                              missingImages: bodies.images.subtracting(assets.copied).count,
                              skippedFiles: assets.skipped + recovery.skipped + bodies.unsafeImageReferences,
                              recoveryCount: recovery.copied, hasDuplicate: repository.duplicate(for: retained.id) != nil)
        pending = Staged(preview: preview, directory: stage, workspace: retained)
        completed = true
        return preview
    }

    public func apply(_ token: UUID, destination: Destination) throws -> Receipt {
        guard let repository, let pending, pending.preview.token == token else { throw Failure.invalidPreview }
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        let workspace: NotesWorkspace
        switch destination {
        case .importWorkspace:
            guard repository.duplicate(for: pending.workspace.id) == nil else { throw Failure.duplicateWorkspace }
            workspace = pending.workspace
        case .copy:
            workspace = try pending.workspace.importedCopy(id: UUID(), keeping: Set(pending.workspace.entries.map(\.id)))
        case .keepExisting:
            guard let existing = repository.duplicate(for: pending.workspace.id) else { throw Failure.invalidPreview }
            discard()
            return Receipt(directory: existing, name: pending.workspace.name, reusedExisting: true)
        }
        try repository.writeIndex(JSONEncoder().encode(workspace), to: pending.directory)
        guard let index = try repository.readIndex(at: pending.directory), try Self.workspace(from: index) == workspace
        else { throw BoundedFileReader.Failure.verificationFailed }
        try Task.checkCancellation()
        let directory = try repository.commit(pending.directory, workspace: workspace.id)
        self.pending = nil
        return Receipt(directory: directory, name: workspace.name, reusedExisting: false)
    }

    public func discard() {
        if let pending { repository?.discard(pending.directory) }
        pending = nil
    }

    private static func workspace(from data: Data) throws -> NotesWorkspace {
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(IndexVersion.self, from: data) else { throw Failure.invalidIndex }
        guard header.version == 1 else { throw Failure.incompatibleVersion(header.version) }
        guard let index = try? decoder.decode(NotesWorkspace.self, from: data), (try? index.validate()) != nil
        else { throw Failure.invalidIndex }
        return index
    }

    private func stageBodies(_ workspace: NotesWorkspace, from source: URL, to stage: URL, in repository: NotesImportRepository)
        throws -> (included: Set<UUID>, images: Set<String>, unsafeImageReferences: Int) {
        let filenames = try groupedFiles(.bodies, at: source, in: repository)
        var included: Set<UUID> = []
        var images: Set<String> = []
        var unsafeReferences = 0
        for entry in workspace.entries {
            try Task.checkCancellation()
            let canonical = "\(NotesWorkspace.key(entry.id)).md"
            guard let matches = filenames[canonical], matches.count == 1, let name = matches.first,
                  let bytes = try? repository.read(name, in: .bodies, at: source, limit: NotesWorkspace.maximumTextBytes),
                  let text = try? NotesWorkspace.text(from: bytes) else { continue }
            try repository.write(bytes, named: canonical, in: .bodies, to: stage)
            included.insert(entry.id)
            for block in try NoteMarkdown.project(text) {
                for span in block.spans {
                    if case .image(let image) = span.style {
                        if let image { images.insert(image.fileName) }
                        else { unsafeReferences += 1 }
                    }
                }
            }
        }
        return (included, images, unsafeReferences)
    }

    private func stageAssets(from source: URL, to stage: URL, in repository: NotesImportRepository)
        throws -> (copied: Set<String>, skipped: Int) {
        let names = try groupedFiles(.assets, at: source, in: repository)
        var copied: Set<String> = []
        var skipped = 0
        var remainingBytes = 128 * 1024 * 1024
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._"))
        for key in names.keys.sorted() {
            try Task.checkCancellation()
            guard let matches = names[key], matches.count == 1, let name = matches.first,
                  let encoded = name.addingPercentEncoding(withAllowedCharacters: allowed),
                  NoteAssetReference(markdownPath: "../assets/\(encoded)")?.fileName == name,
                  copied.count < 512, remainingBytes > 0,
                  let bytes = try? repository.read(name, in: .assets, at: source,
                                                  limit: min(remainingBytes, NotesWorkspace.maximumAssetBytes)),
                  validateImage(bytes) else { skipped += 1; continue }
            try repository.write(bytes, named: name, in: .assets, to: stage)
            remainingBytes -= bytes.count
            copied.insert(name)
        }
        return (copied, skipped)
    }

    private func stageRecovery(workspace: NotesWorkspace, from source: URL, to stage: URL, in repository: NotesImportRepository)
        throws -> (copied: Int, skipped: Int) {
        let names = try groupedFiles(.recovery, at: source, in: repository)
        var copied = 0
        var skipped = 0
        let retained = Set(workspace.notes.keys.map { "\($0).previous.md" })
        for key in names.keys.sorted() where key == "workspace.json" || retained.contains(key) {
            try Task.checkCancellation()
            let limit = key == "workspace.json" ? NotesWorkspace.maximumIndexBytes : NotesWorkspace.maximumTextBytes
            guard let matches = names[key], matches.count == 1, let name = matches.first,
                  let bytes = try? repository.read(name, in: .recovery, at: source, limit: limit) else { skipped += 1; continue }
            if key == "workspace.json" {
                guard let previous = try? Self.workspace(from: bytes), previous.id == workspace.id else { skipped += 1; continue }
            } else if (try? NotesWorkspace.text(from: bytes)) == nil {
                skipped += 1
                continue
            }
            try repository.write(bytes, named: key, in: .recovery, to: stage)
            copied += 1
        }
        return (copied, skipped)
    }

    private func groupedFiles(_ folder: NotesImportRepository.Folder, at source: URL, in repository: NotesImportRepository)
        throws -> [String: [String]] {
        Dictionary(grouping: try repository.files(folder, at: source).prefix(1_024)) {
            $0.precomposedStringWithCanonicalMapping.lowercased()
        }
    }
}
