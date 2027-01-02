import Foundation

/// Serializes editor commits and creates a recovery draft when the original cannot be replaced.
public actor NotesWorkspaceStore {
    public struct Creation: Sendable {
        public let workspace: NotesWorkspace
        public let document: NoteDocument
    }

    public struct RememberedPapers: Sendable {
        public let documents: [NoteDocument]
        public let unavailableCount: Int
        public let deferredCount: Int
    }

    public enum SaveResult: Sendable {
        public enum Issue: Sendable, Equatable {
            case externalChange, unavailable, tooLarge
        }

        case saved(NoteDocument)
        case needsAttention(Issue, recovery: URL?)
    }

    private let repository: NotesWorkspaceRepository?

    public init(repository: NotesWorkspaceRepository?) { self.repository = repository }

    /// Opens the default workspace, initializing an empty index on demand.
    public func load(createIfMissing: Bool = true) throws -> NotesWorkspace {
        guard let repository else { throw NotesWorkspaceRepository.Failure.unavailable }
        if !createIfMissing {
            guard let loaded = try repository.readIndex() else { throw NotesWorkspace.Failure.missingIndex }
            try loaded.workspace.validate()
            try repository.verifyWorkspaceFolders()
            return loaded.workspace
        }
        let lease = try repository.lease(createRoot: true)
        defer { withExtendedLifetime(lease) {} }
        if let loaded = try repository.readIndex() {
            try loaded.workspace.validate()
            try repository.verifyWorkspaceFolders()
            return loaded.workspace
        }
        return try initialize(named: "便签", using: repository)
    }

    public func initialize(named name: String) throws -> NotesWorkspace {
        guard let repository else { throw NotesWorkspaceRepository.Failure.unavailable }
        try repository.verifyEmptyWorkspace()
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        return try initialize(named: name, using: repository)
    }

    private func initialize(named name: String, using repository: NotesWorkspaceRepository) throws -> NotesWorkspace {
        let normalized = try NotesWorkspace.normalizedName(name, maximum: 80)
        try repository.verifyEmptyWorkspace()
        let workspace = NotesWorkspace(name: normalized)
        try repository.prepareWorkspace()
        try repository.saveIndex(workspace, replacing: nil)
        return workspace
    }

    public func create(in workspaceID: UUID, group: UUID? = nil) throws -> Creation {
        guard let repository else { throw NotesWorkspaceRepository.Failure.unavailable }
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        guard let loaded = try repository.readIndex(), loaded.workspace.id == workspaceID else {
            throw NotesWorkspace.Failure.workspaceChanged
        }
        var next = loaded.workspace
        try next.validate()
        let id = UUID()
        if let group, loaded.workspace.groups[NotesWorkspace.key(group)] == nil {
            throw NotesWorkspace.Failure.unknownGroup
        }
        let metadata = NotesWorkspace.Metadata(title: "便签 \(next.notes.count + 1)", group: group, pinned: true)
        try next.add(metadata, for: id)
        try repository.createNote(id)
        try repository.saveIndex(next, replacing: loaded.bytes)
        return Creation(workspace: next, document: try NoteDocument(
            workspaceID: workspaceID, id: id, metadata: metadata, contents: Data(), recovery: nil
        ))
    }

    /// Applies a management edit to the same catalog that was presented to the user.
    public func edit(_ edit: NotesWorkspace.Edit, in expected: NotesWorkspace) throws -> NotesWorkspace {
        guard let repository else { throw NotesWorkspaceRepository.Failure.unavailable }
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        guard let loaded = try repository.readIndex(), loaded.workspace == expected else {
            throw NotesWorkspace.Failure.workspaceChanged
        }
        var next = loaded.workspace
        try next.apply(edit)
        try next.validate()
        if next != loaded.workspace { try repository.saveIndex(next, replacing: loaded.bytes) }
        return next
    }

    /// Copies the current portable workspace into a newly named folder.
    public func backup(_ workspaceID: UUID, to parent: URL, at date: Date = .now) throws -> URL {
        guard let repository else { throw NotesWorkspaceRepository.Failure.unavailable }
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        guard let loaded = try repository.readIndex(), loaded.workspace.id == workspaceID else {
            throw NotesWorkspace.Failure.workspaceChanged
        }
        try loaded.workspace.validate()
        let required = Set(loaded.workspace.notes.keys.map { "\($0).md" })
        return try repository.backup(to: parent, index: loaded.bytes, requiredNotes: required, at: date)
    }

    public func open(_ id: UUID, in workspaceID: UUID) throws -> NoteDocument {
        guard let repository else { throw NotesWorkspaceRepository.Failure.unavailable }
        guard let loaded = try repository.readIndex(), loaded.workspace.id == workspaceID else {
            throw NotesWorkspace.Failure.workspaceChanged
        }
        try loaded.workspace.validate()
        guard let metadata = loaded.workspace.metadata(for: id), !metadata.trashed,
              let contents = try repository.readNote(id) else { throw NotesWorkspace.Failure.unknownNote }
        let recovery = try? repository.latestDraft(workspace: workspaceID, note: id)
        return try NoteDocument(workspaceID: workspaceID, id: id, metadata: metadata, contents: contents, recovery: recovery)
    }

    /// Loads the saved open set in one lookup and respects the current session's remaining window capacity.
    public func rememberedPapers(in workspaceID: UUID, excluding opened: Set<UUID>, limit: Int) throws -> RememberedPapers {
        guard let repository else { throw NotesWorkspaceRepository.Failure.unavailable }
        guard let loaded = try repository.readIndex(), loaded.workspace.id == workspaceID else {
            throw NotesWorkspace.Failure.workspaceChanged
        }
        try loaded.workspace.validate()
        let candidates = loaded.workspace.entries.filter { $0.metadata.open && !$0.metadata.trashed && !opened.contains($0.id) }
        let selected = candidates.prefix(min(NotesWorkspace.maximumVisible, max(0, limit)))
        let recovery = (try? repository.latestDrafts(workspace: workspaceID, notes: Set(selected.map(\.id)))) ?? [:]
        var documents: [NoteDocument] = []
        for entry in selected {
            try Task.checkCancellation()
            if let bytes = try? repository.readNote(entry.id),
               let document = try? NoteDocument(workspaceID: workspaceID, id: entry.id, metadata: entry.metadata,
                                                contents: bytes, recovery: recovery[entry.id]) {
                documents.append(document)
            }
        }
        return RememberedPapers(documents: documents, unavailableCount: selected.count - documents.count,
                                deferredCount: candidates.count - selected.count)
    }

    /// Reads the current disk body and its matching recovery draft side by side.
    public func recoveryComparison(for document: NoteDocument) throws -> (stored: String, draft: String, location: URL)? {
        guard let repository else { throw NotesWorkspaceRepository.Failure.unavailable }
        let current = try open(document.id, in: document.workspaceID)
        guard let location = current.recovery, let bytes = try repository.readDraft(at: location) else { return nil }
        return (current.text, try NotesWorkspace.text(from: bytes), location)
    }

    public func save(_ document: NoteDocument, text: String) -> SaveResult {
        guard text.utf8.count <= NotesWorkspace.maximumTextBytes else {
            return .needsAttention(.tooLarge, recovery: nil)
        }
        let bytes = Data(text.utf8)
        guard let repository else { return .needsAttention(.unavailable, recovery: nil) }
        let workspaceID = document.workspaceID
        let id = document.id
        do {
            let lease = try repository.lease()
            defer { withExtendedLifetime(lease) {} }
            guard let loaded = try repository.readIndex(), loaded.workspace.id == workspaceID,
                  let metadata = loaded.workspace.metadata(for: id), !metadata.trashed,
                  let current = try repository.readNote(id) else {
                return .needsAttention(.externalChange, recovery: try? repository.retainDraft(bytes, workspace: workspaceID, note: id))
            }
            try loaded.workspace.validate()
            if current != bytes {
                guard current == document.contents, try repository.readIndexBytes() == loaded.bytes,
                      try repository.saveNote(bytes, id: id, replacing: current) else {
                    return .needsAttention(.externalChange, recovery: try? repository.retainDraft(bytes, workspace: workspaceID, note: id))
                }
            }
            let latest = try NoteDocument(workspaceID: workspaceID, id: id, metadata: metadata, contents: bytes,
                                          recovery: document.recovery)
            return .saved(latest)
        } catch {
            return .needsAttention(.unavailable, recovery: try? repository.retainDraft(bytes, workspace: workspaceID, note: id))
        }
    }

    /// Commits a verified attachment before the caller can refer to it from Markdown.
    public func attach(_ image: NoteImage, to document: NoteDocument) throws -> NoteAttachment {
        guard let repository else { throw NotesWorkspaceRepository.Failure.unavailable }
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        guard let loaded = try repository.readIndex(), loaded.workspace.id == document.workspaceID else {
            throw NotesWorkspace.Failure.workspaceChanged
        }
        try loaded.workspace.validate()
        guard let record = loaded.workspace.metadata(for: document.id), !record.trashed else {
            throw NotesWorkspace.Failure.unknownNote
        }
        return try repository.storeImage(image)
    }

    public func image(_ reference: NoteAssetReference, workspace id: UUID, note noteID: UUID) throws -> Data? {
        guard let repository else { throw NotesWorkspaceRepository.Failure.unavailable }
        guard let index = try repository.readIndex(), index.workspace.version == 1, index.workspace.id == id,
              let note = index.workspace.metadata(for: noteID), !note.trashed else {
            throw NotesWorkspace.Failure.workspaceChanged
        }
        return try repository.readImage(reference)
    }

    /// Writes an explicitly chosen copy of the editor's text, including oversized drafts.
    public func export(_ text: String, to destination: URL) throws {
        try NotesWorkspaceRepository.export(Data(text.utf8), to: destination)
    }
}
