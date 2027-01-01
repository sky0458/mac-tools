import Foundation

/// Selects a portable workspace by identity before saving the choice for the next launch.
public actor NotesWorkspaces {
    public struct Reference: Codable, Equatable, Sendable {
        public let id: UUID
        public let directory: URL
        public let bookmark: Data?
    }

    public struct Opened: Sendable {
        public let workspace: NotesWorkspace
        public let store: NotesWorkspaceStore
        public let reference: Reference?
    }

    public enum Destination: Sendable {
        case builtIn
        case existing(URL, bookmark: Data?)
        case create(URL, name: String, bookmark: Data?)
        case relocate(URL, expected: UUID, bookmark: Data?)
    }

    private let base: URL?
    private var choosing = false

    public init(base: URL?) { self.base = base }

    public func preferred() throws -> Reference? {
        guard let base else { throw NotesWorkspaceRepository.Failure.unavailable }
        return try preferences(at: base).read()
    }

    public func placements(in workspaceID: UUID) throws -> [UUID: NoteWindowPlacement] {
        guard let base else { throw NotesWorkspaceRepository.Failure.unavailable }
        return try preferences(at: base).placements(in: workspaceID)
    }

    public func savePlacements(_ changes: [UUID: [UUID: NoteWindowPlacement]]) throws {
        guard let base else { throw NotesWorkspaceRepository.Failure.unavailable }
        try preferences(at: base).savePlacements(changes)
    }

    public func choose(_ destination: Destination) async throws -> Opened {
        guard let base else { throw NotesWorkspaceRepository.Failure.unavailable }
        guard !choosing else { throw NotesWorkspace.Failure.workspaceChanged }
        choosing = true
        defer { choosing = false }
        let selection = preferences(at: base)
        let lease = try selection.lease()
        defer { withExtendedLifetime(lease) {} }
        let directory: URL
        let bookmark: Data?
        let name: String?
        let expected: UUID?
        switch destination {
        case .builtIn:
            directory = base.appendingPathComponent("Workspace", isDirectory: true)
            bookmark = nil
            name = nil
            expected = nil
        case .existing(let selected, let data):
            (directory, bookmark, name, expected) = (selected, data, nil, nil)
        case .create(let selected, let title, let data):
            (directory, bookmark, name, expected) = (selected, data, title, nil)
        case .relocate(let selected, let id, let data):
            (directory, bookmark, name, expected) = (selected, data, nil, id)
        }
        guard directory.isFileURL else { throw NotesWorkspaceRepository.Failure.unsafeFile }
        let builtIn = directory.standardizedFileURL.path == base.appendingPathComponent("Workspace").standardizedFileURL.path
        let repository = NotesWorkspaceRepository(root: directory, recoveryRoot: base.appendingPathComponent("Recovery"))
        let store = NotesWorkspaceStore(repository: repository)
        let workspace: NotesWorkspace
        if let name {
            workspace = try await store.initialize(named: name)
        } else {
            workspace = try await store.load(createIfMissing: builtIn && expected == nil)
        }
        if let expected, workspace.id != expected { throw NotesWorkspace.Failure.wrongWorkspace }
        let reference = builtIn ? nil : Reference(id: workspace.id, directory: directory, bookmark: bookmark)
        if try selection.read() != reference { try selection.save(reference) }
        return Opened(workspace: workspace, store: store, reference: reference)
    }

    private func preferences(at base: URL) -> NotesWorkspacePreferenceRepository {
        NotesWorkspacePreferenceRepository(file: base.appendingPathComponent("notes-prefs.json"))
    }
}
