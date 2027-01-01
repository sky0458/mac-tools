import Foundation

struct NotesWorkspacePreferenceRepository: Sendable {
    struct Document: Codable {
        let version: Int
        var workspace: NotesWorkspaces.Reference?
        var placements: [String: [String: NoteWindowPlacement]]?
    }

    let file: URL
    var exists: Bool { FileManager.default.fileExists(atPath: file.path) }

    func lease() throws -> ExclusiveFileLease { try ExclusiveFileLease(directory: file.deletingLastPathComponent(), scope: .notes) }

    func read() throws -> NotesWorkspaces.Reference? {
        try readDocument().workspace
    }

    func placements(in workspaceID: UUID) throws -> [UUID: NoteWindowPlacement] {
        let stored = try readDocument().placements?[NotesWorkspace.key(workspaceID)] ?? [:]
        var valid: [UUID: NoteWindowPlacement] = [:]
        for (key, placement) in stored {
            if let id = UUID(uuidString: key), placement.isValid { valid[id] = placement }
        }
        return valid
    }

    func save(_ reference: NotesWorkspaces.Reference?) throws {
        var document = try readDocument()
        document.workspace = reference
        try write(document)
    }

    func savePlacements(_ changes: [UUID: [UUID: NoteWindowPlacement]]) throws {
        let lease = try lease()
        defer { withExtendedLifetime(lease) {} }
        var document = try readDocument()
        var placements = document.placements ?? [:]
        for (workspaceID, notes) in changes {
            let key = NotesWorkspace.key(workspaceID)
            for (noteID, placement) in notes where placement.isValid {
                placements[key, default: [:]][NotesWorkspace.key(noteID)] = placement
            }
        }
        document.placements = placements
        try write(document)
    }

    private func readDocument() throws -> Document {
        do {
            let document = try JSONDecoder().decode(Document.self, from: Data(contentsOf: file))
            guard document.version == 1 else { throw NotesWorkspace.Failure.invalidWorkspace }
            return document
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return Document(version: 1, workspace: nil, placements: nil)
        }
    }

    private func write(_ document: Document) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        try JSONEncoder().encode(document).write(to: file, options: .atomic)
    }
}
