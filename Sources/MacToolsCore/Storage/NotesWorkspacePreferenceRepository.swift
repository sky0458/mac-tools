import Foundation

struct NotesWorkspacePreferenceRepository: Sendable {
    struct Document: Codable {
        let version: Int
        let workspace: NotesWorkspaces.Reference?
    }

    let file: URL

    func read() throws -> NotesWorkspaces.Reference? {
        do {
            let document = try JSONDecoder().decode(Document.self, from: Data(contentsOf: file))
            guard document.version == 1 else { throw NotesWorkspace.Failure.invalidWorkspace }
            return document.workspace
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    func save(_ preference: NotesWorkspaces.Reference?) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        try JSONEncoder().encode(Document(version: 1, workspace: preference)).write(to: file, options: .atomic)
    }
}
