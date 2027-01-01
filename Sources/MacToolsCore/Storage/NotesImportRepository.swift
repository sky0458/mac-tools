import Foundation

struct NotesImportRepository: Sendable {
    enum Folder: String, CaseIterable { case bodies = "notes", assets, recovery = ".recovery" }

    let base: URL
    private var imports: URL { base.appendingPathComponent("Imported Workspaces", isDirectory: true) }

    func lease() throws -> ExclusiveFileLease { try ExclusiveFileLease(directory: imports, scope: .notes) }

    func stage() throws -> URL {
        let stage = imports.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            for subfolder in Folder.allCases {
                try FileManager.default.createDirectory(at: folder(subfolder, in: stage), withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
            }
        } catch {
            discard(stage)
            throw error
        }
        return stage
    }

    func discard(_ stage: URL) { try? FileManager.default.removeItem(at: stage) }

    func directory(for workspace: UUID) -> URL {
        imports.appendingPathComponent(NotesWorkspace.key(workspace), isDirectory: true)
    }

    func duplicate(for workspace: UUID) -> URL? {
        var candidates = [directory(for: workspace), base.appendingPathComponent("Workspace", isDirectory: true)]
        let preferences = NotesWorkspacePreferenceRepository(file: base.appendingPathComponent("notes-prefs.json"))
        if let existing = try? preferences.read(), existing.id == workspace { candidates.append(existing.directory) }
        return candidates.first { candidate in
            guard let bytes = try? readIndex(at: candidate), let header = try? JSONDecoder().decode(NotesWorkspace.self, from: bytes)
            else { return false }
            return header.id == workspace
        }
    }

    func readIndex(at root: URL) throws -> Data? {
        try verifyDirectory(root)
        return try BoundedFileReader.read(root.appendingPathComponent("workspace.json"), limit: NotesWorkspace.maximumIndexBytes)
    }

    func files(_ section: Folder, at root: URL) throws -> [String] {
        let location = folder(section, in: root)
        do {
            try verifyDirectory(location)
            return try FileManager.default.contentsOfDirectory(atPath: location.path).sorted()
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return []
        }
    }

    func markdownFiles(in root: URL) throws -> [URL] {
        try verifyDirectory(root)
        let entries = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                                   options: [.skipsHiddenFiles])
        return entries.filter { $0.pathExtension.lowercased() == "md" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func read(_ name: String, in section: Folder, at root: URL, limit: Int) throws -> Data? {
        let location = folder(section, in: root)
        try verifyDirectory(location)
        return try BoundedFileReader.read(location.appendingPathComponent(name), limit: limit)
    }

    func write(_ bytes: Data, named name: String, in section: Folder, to stage: URL) throws {
        try writeVerified(bytes, to: folder(section, in: stage).appendingPathComponent(name))
    }

    func writeIndex(_ bytes: Data, to stage: URL) throws {
        try writeVerified(bytes, to: stage.appendingPathComponent("workspace.json"))
    }

    func commit(_ stage: URL, workspace: UUID) throws -> URL {
        let destination = directory(for: workspace)
        try FileManager.default.moveItem(at: stage, to: destination)
        return destination
    }

    private func folder(_ section: Folder, in root: URL) -> URL {
        root.appendingPathComponent(section.rawValue, isDirectory: true)
    }

    private func writeVerified(_ bytes: Data, to file: URL) throws {
        if let available = try? file.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           available < bytes.count { throw CocoaError(.fileWriteOutOfSpace) }
        try bytes.write(to: file, options: .atomic)
        guard try BoundedFileReader.read(file, limit: bytes.count) == bytes else { throw BoundedFileReader.Failure.verificationFailed }
    }

    private func verifyDirectory(_ location: URL) throws {
        let attributes = try location.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard attributes.isDirectory == true, attributes.isSymbolicLink != true else { throw BoundedFileReader.Failure.unsafeFile }
    }
}
