import Foundation

/// Stages and verifies a selected PA Notes workspace before creating a managed copy.
public actor NotesWorkspaceImportStore {
    public enum Failure: Error, Equatable {
        case missingIndex, incompatibleVersion(Int), invalidIndex, noUsableNotes, sourceChanged, invalidPreview, duplicateWorkspace
        case conflictingAssets, mergeLimit, activeWorkspace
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
        public let hasLegacyWorkspaceIdentity: Bool
    }

    public struct Receipt: Sendable {
        public let id: UUID
        public let directory: URL
        public let name: String
        public let reusedExisting: Bool
    }

    public struct RecentCopy: Sendable {
        public let id: UUID
        public let name: String
        public let date: Date
    }

    public func recentCopy() throws -> RecentCopy? {
        guard let repository else { throw BoundedFileReader.Failure.unavailable }
        for copy in try repository.recentlyCreated() {
            guard let bytes = try? repository.readIndex(at: repository.directory(for: copy.id)),
                  let workspace = try? Self.workspace(from: bytes), workspace.id == copy.id else { continue }
            return RecentCopy(id: workspace.id, name: workspace.name, date: copy.date)
        }
        return nil
    }

    /// Rolls back an import by placing the complete managed copy in the local recovery area.
    public func undoCopy(_ id: UUID) throws -> URL {
        guard let repository else { throw BoundedFileReader.Failure.unavailable }
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        let preferences = NotesWorkspacePreferenceRepository(file: repository.base.appendingPathComponent("notes-prefs.json"))
        let selectionLease = try preferences.lease()
        defer { withExtendedLifetime(selectionLease) {} }
        guard try preferences.read()?.id != id else { throw Failure.activeWorkspace }
        guard let bytes = try repository.readIndex(at: repository.directory(for: id)),
              try Self.workspace(from: bytes).id == id else { throw Failure.invalidPreview }
        return try repository.archive(id)
    }

    public struct MergePreview: Sendable {
        public let token: UUID
        public let noteCount: Int
        public let addedNotes: Int
        public let addedGroups: Int
        public let duplicateNotes: Int
        public let addedImages: Int
    }

    public struct RecoveryPreview: Sendable {
        public let differentDrafts: Int
        public let identicalDrafts: Int
        public let skippedFiles: Int
    }

    private struct Staged: Sendable {
        let preview: Preview
        let directory: URL
        let workspace: NotesWorkspace
    }

    private struct StagedMerge: Sendable {
        let preview: MergePreview
        let stage: URL
        let workspace: NotesWorkspace
        let original: URL
        let originalIndex: Data
    }

    private struct StagedRecovery: Sendable {
        let stage: URL
        let notes: Set<UUID>
    }

    private struct StagedAssets {
        var copied: Set<String> = []
        var skipped = 0
        var bytes = 0
        var reachedCapacity = false
    }

    private struct IndexVersion: Decodable { let version: Int }
    private let repository: NotesImportRepository?
    private let validateImage: @Sendable (Data) -> Bool
    private var pending: Staged?
    private var pendingMerge: StagedMerge?
    private var pendingRecovery: StagedRecovery?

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
                              recoveryCount: recovery.copied, hasDuplicate: repository.duplicate(for: retained.id) != nil,
                              hasLegacyWorkspaceIdentity: true)
        pending = Staged(preview: preview, directory: stage, workspace: retained)
        completed = true
        return preview
    }

    public func inspectMarkdownDirectory(_ source: URL, fingerprint: @Sendable (Data) -> String) throws -> Preview {
        guard let repository, source.isFileURL else { throw BoundedFileReader.Failure.unavailable }
        return try inspectMarkdown(repository.markdownFiles(in: source), fingerprint: fingerprint)
    }

    /// Prepares individually selected Markdown files without changing their bytes or following image references.
    public func inspectMarkdown(_ files: [URL], fingerprint: @Sendable (Data) -> String) throws -> Preview {
        guard let repository else { throw BoundedFileReader.Failure.unavailable }
        discard()
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        let stage = try repository.stage()
        var completed = false
        defer { if !completed { repository.discard(stage) } }

        var metadata: [String: NotesWorkspace.Metadata] = [:]
        var contentIdentities: [String] = []
        var skipped = max(0, files.count - NotesWorkspace.maximumNotes)
        var images: Set<String> = []
        var unsafeImages = 0
        for file in files.prefix(NotesWorkspace.maximumNotes) {
            try Task.checkCancellation()
            guard file.isFileURL, file.pathExtension.lowercased() == "md",
                  let bytes = try? BoundedFileReader.read(file, limit: NotesWorkspace.maximumTextBytes),
                  let text = try? NotesWorkspace.text(from: bytes) else { skipped += 1; continue }
            let name = file.deletingPathExtension().lastPathComponent.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let title = String(String.UnicodeScalarView(name.unicodeScalars.prefix(80)))
            var identity = Data("\(name.utf8.count):\(name)".utf8)
            identity.append(bytes)
            let digest = fingerprint(identity)
            let id = try Self.markdownIdentifier(digest)
            let key = NotesWorkspace.key(id)
            guard metadata[key] == nil else { skipped += 1; continue }
            try repository.write(bytes, named: "\(key).md", in: .bodies, to: stage)
            metadata[key] = NotesWorkspace.Metadata(title: title)
            contentIdentities.append(digest)
            let references = try Self.scanImages(in: text)
            images.formUnion(references.names)
            unsafeImages += references.unsafe
        }
        guard !metadata.isEmpty else { throw Failure.noUsableNotes }
        let fingerprintInput = Data(("mac-tools-markdown-v1:" + contentIdentities.sorted().joined()).utf8)
        let id = try Self.markdownIdentifier(fingerprint(fingerprintInput))
        let workspace = try NotesWorkspace(importedMarkdown: metadata, id: id, name: "Markdown 导入")
        try repository.writeIndex(JSONEncoder().encode(workspace), to: stage)
        let preview = Preview(token: UUID(), name: workspace.name, groupCount: 0, noteCount: workspace.notes.count,
                              trashCount: 0, openCount: 0, skippedNotes: skipped, assetCount: 0, missingImages: images.count,
                              skippedFiles: unsafeImages, recoveryCount: 0, hasDuplicate: repository.duplicate(for: id) != nil,
                              hasLegacyWorkspaceIdentity: false)
        pending = Staged(preview: preview, directory: stage, workspace: workspace)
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
            return Receipt(id: pending.workspace.id, directory: existing, name: pending.workspace.name, reusedExisting: true)
        }
        try installRecovery(keeping: Set(workspace.entries.map(\.id)), to: pending.directory, in: repository)
        try repository.writeIndex(JSONEncoder().encode(workspace), to: pending.directory)
        guard let index = try repository.readIndex(at: pending.directory), try Self.workspace(from: index) == workspace
        else { throw BoundedFileReader.Failure.verificationFailed }
        try Task.checkCancellation()
        let directory = try repository.commit(pending.directory, workspace: workspace.id)
        self.pending = nil
        discardMerge()
        discardRecovery()
        return Receipt(id: workspace.id, directory: directory, name: workspace.name, reusedExisting: false)
    }

    /// Previews recovery files from the old app's explicitly selected Recovery directory.
    public func inspectRecovery(_ token: UUID, from directory: URL) throws -> RecoveryPreview {
        guard let repository, let pending, pending.preview.token == token, pending.preview.hasLegacyWorkspaceIdentity,
              directory.isFileURL else { throw Failure.invalidPreview }
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        let candidates = try repository.markdownFiles(in: directory)
        let lookup = Dictionary(grouping: candidates.prefix(1_024)) { $0.lastPathComponent.lowercased() }
        let stage = try repository.stage()
        var completed = false
        defer { if !completed { repository.discard(stage) } }
        var matching: Set<UUID> = []
        var identical = 0
        let workspace = pending.workspace
        for note in workspace.entries {
            try Task.checkCancellation()
            let key = NotesWorkspace.key(note.id)
            let legacy = "\(NotesWorkspace.key(workspace.id))-\(key).md"
            guard let choices = lookup[legacy], choices.count == 1, let file = choices.first,
                  let draft = try? BoundedFileReader.read(file, limit: NotesWorkspace.maximumTextBytes),
                  (try? NotesWorkspace.text(from: draft)) != nil else { continue }
            if try repository.read("\(key).md", in: .bodies, at: pending.directory, limit: NotesWorkspace.maximumTextBytes) == draft {
                identical += 1
            } else {
                try repository.write(draft, named: "\(key).imported.md", in: .recovery, to: stage)
                matching.insert(note.id)
            }
        }
        discardRecovery()
        discardMerge()
        pendingRecovery = StagedRecovery(stage: stage, notes: matching)
        completed = true
        return RecoveryPreview(differentDrafts: matching.count, identicalDrafts: identical,
                               skippedFiles: max(0, candidates.count - matching.count - identical))
    }

    /// Creates a separate merged copy, keeping existing content for matching note identifiers.
    public func previewMerge(_ token: UUID) throws -> MergePreview {
        guard let repository, let pending, pending.preview.token == token,
              let existing = repository.duplicate(for: pending.workspace.id),
              let existingIndex = try repository.readIndex(at: existing) else { throw Failure.invalidPreview }
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        let current = try Self.workspace(from: existingIndex)
        let incoming = pending.workspace
        guard let combined = try? current.mergingImported(incoming) else { throw Failure.mergeLimit }
        let newNotes = Set(incoming.entries.map(\.id)).subtracting(current.entries.map(\.id))
        let newContent = try incoming.importedCopy(keeping: newNotes)
        discardMerge()
        let stage = try repository.stage()
        var completed = false
        defer { if !completed { repository.discard(stage) } }

        let baseline = try stageBodies(current, from: existing, to: stage, in: repository)
        let additions = try stageBodies(newContent, from: pending.directory, to: stage, in: repository)
        guard baseline.included.count == current.notes.count, additions.included == newNotes else { throw Failure.sourceChanged }
        let localImages = try stageAssets(from: existing, to: stage, in: repository)
        let mergedImages = try stageAssets(from: pending.directory, to: stage, in: repository, keeping: localImages)
        guard !mergedImages.reachedCapacity else { throw Failure.mergeLimit }
        _ = try stageRecovery(workspace: current, from: existing, to: stage, in: repository)
        _ = try stageRecovery(workspace: newContent, from: pending.directory, to: stage, in: repository, includeIndex: false)
        try installRecovery(keeping: newNotes, to: stage, in: repository)
        guard try repository.readIndex(at: existing) == existingIndex else { throw Failure.sourceChanged }
        try repository.writeIndex(JSONEncoder().encode(combined), to: stage)
        let result = MergePreview(token: UUID(), noteCount: combined.notes.count, addedNotes: newNotes.count,
                                  addedGroups: combined.groups.count - current.groups.count,
                                  duplicateNotes: incoming.notes.count - newNotes.count,
                                  addedImages: mergedImages.copied.count - localImages.copied.count)
        pendingMerge = StagedMerge(preview: result, stage: stage, workspace: combined, original: existing, originalIndex: existingIndex)
        completed = true
        return result
    }

    public func applyMerge(_ token: UUID) throws -> Receipt {
        guard let repository, let pendingMerge, pendingMerge.preview.token == token else { throw Failure.invalidPreview }
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        guard try repository.readIndex(at: pendingMerge.original) == pendingMerge.originalIndex else { throw Failure.sourceChanged }
        guard let index = try repository.readIndex(at: pendingMerge.stage), try Self.workspace(from: index) == pendingMerge.workspace
        else { throw BoundedFileReader.Failure.verificationFailed }
        try Task.checkCancellation()
        let directory = try repository.commit(pendingMerge.stage, workspace: pendingMerge.workspace.id)
        self.pendingMerge = nil
        discard()
        return Receipt(id: pendingMerge.workspace.id, directory: directory, name: pendingMerge.workspace.name, reusedExisting: false)
    }

    public func discard() {
        if let pending { repository?.discard(pending.directory) }
        pending = nil
        discardMerge()
        discardRecovery()
    }

    private func discardMerge() {
        if let pendingMerge { repository?.discard(pendingMerge.stage) }
        pendingMerge = nil
    }

    private func discardRecovery() {
        if let pendingRecovery { repository?.discard(pendingRecovery.stage) }
        pendingRecovery = nil
    }

    private func installRecovery(keeping notes: Set<UUID>, to stage: URL, in repository: NotesImportRepository) throws {
        guard let pendingRecovery else { return }
        for note in pendingRecovery.notes.intersection(notes) {
            try Task.checkCancellation()
            let name = "\(NotesWorkspace.key(note)).imported.md"
            guard let bytes = try repository.read(name, in: .recovery, at: pendingRecovery.stage, limit: NotesWorkspace.maximumTextBytes)
            else { throw BoundedFileReader.Failure.verificationFailed }
            try repository.write(bytes, named: name, in: .recovery, to: stage)
        }
    }

    private static func workspace(from data: Data) throws -> NotesWorkspace {
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(IndexVersion.self, from: data) else { throw Failure.invalidIndex }
        guard header.version == 1 else { throw Failure.incompatibleVersion(header.version) }
        guard let index = try? decoder.decode(NotesWorkspace.self, from: data), (try? index.validate()) != nil
        else { throw Failure.invalidIndex }
        return index
    }

    private static func markdownIdentifier(_ digest: String) throws -> UUID {
        guard digest.utf8.count == 64, digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw Failure.invalidPreview
        }
        let characters = Array(digest.prefix(32))
        let text = "\(String(characters[0..<8]))-\(String(characters[8..<12]))-5\(String(characters[13..<16]))-8\(String(characters[17..<20]))-\(String(characters[20..<32]))"
        guard let id = UUID(uuidString: text) else { throw Failure.invalidPreview }
        return id
    }

    private static func scanImages(in text: String) throws -> (names: Set<String>, unsafe: Int) {
        guard text.contains("![") else { return ([], 0) }
        var names: Set<String> = []
        var unsafe = 0
        for block in try NoteMarkdown.project(text) {
            for span in block.spans {
                if case .image(let image) = span.style {
                    if let image { names.insert(image.fileName) }
                    else { unsafe += 1 }
                }
            }
        }
        return (names, unsafe)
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
            let references = try Self.scanImages(in: text)
            images.formUnion(references.names)
            unsafeReferences += references.unsafe
        }
        return (included, images, unsafeReferences)
    }

    private func stageAssets(from source: URL, to stage: URL, in repository: NotesImportRepository,
                             keeping existing: StagedAssets = StagedAssets()) throws -> StagedAssets {
        let names = try groupedFiles(.assets, at: source, in: repository)
        var result = existing
        let existingNames = Dictionary(uniqueKeysWithValues: existing.copied.map { ($0.precomposedStringWithCanonicalMapping.lowercased(), $0) })
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._"))
        for key in names.keys.sorted() {
            try Task.checkCancellation()
            guard let matches = names[key], matches.count == 1, let name = matches.first,
                  let encoded = name.addingPercentEncoding(withAllowedCharacters: allowed),
                  NoteAssetReference(markdownPath: "../assets/\(encoded)")?.fileName == name,
                  let bytes = try? repository.read(name, in: .assets, at: source, limit: NotesWorkspace.maximumAssetBytes),
                  validateImage(bytes) else { result.skipped += 1; continue }
            if let existingName = existingNames[key] {
                guard name == existingName,
                      try repository.read(existingName, in: .assets, at: stage, limit: NotesWorkspace.maximumAssetBytes) == bytes
                else { throw Failure.conflictingAssets }
                continue
            }
            guard result.copied.count < 512, bytes.count <= 128 * 1024 * 1024 - result.bytes else {
                result.skipped += 1
                result.reachedCapacity = true
                continue
            }
            try repository.write(bytes, named: name, in: .assets, to: stage)
            result.bytes += bytes.count
            result.copied.insert(name)
        }
        return result
    }

    private func stageRecovery(workspace: NotesWorkspace, from source: URL, to stage: URL, in repository: NotesImportRepository,
                               includeIndex: Bool = true)
        throws -> (copied: Int, skipped: Int) {
        let names = try groupedFiles(.recovery, at: source, in: repository)
        var copied = 0
        var skipped = 0
        let retained = Set(workspace.notes.keys.flatMap { ["\($0).previous.md", "\($0).imported.md"] })
        for key in names.keys.sorted() where (includeIndex && key == "workspace.json") || retained.contains(key) {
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
