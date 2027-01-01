import Foundation

public struct LauncherLibraryRepository: Sendable {
    public enum Failure: Error {
        case unavailable
    }

    private let file: URL

    public init(file: URL) { self.file = file }

    private var directory: URL { file.deletingLastPathComponent() }
    private var snapshots: URL { directory.appendingPathComponent("Snapshots", isDirectory: true) }
    private static let maximumSnapshotBytes = 64 * 1024 * 1024

    func lease() throws -> ExclusiveFileLease {
        try ExclusiveFileLease(directory: directory, scope: .launcher)
    }

    public func read() throws -> LauncherLibrary? {
        try readLibraryBytes().map(decodeLibrary)
    }

    func readLibraryBytes() throws -> Data? {
        do {
            return try Data(contentsOf: file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    func decodeLibrary(_ bytes: Data) throws -> LauncherLibrary {
        try JSONDecoder().decode(LauncherLibrary.self, from: bytes)
    }

    public func save(_ library: LauncherLibrary) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        try JSONEncoder().encode(library).write(to: file, options: .atomic)
    }

    func snapshotIDs() throws -> [String] {
        do {
            try verifyDirectory(snapshots)
            let entries = try FileManager.default.contentsOfDirectory(
                at: snapshots, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            )
            return entries.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent }
                .filter(Self.isSnapshotID)
        } catch let error as CocoaError where Self.isMissing(error) {
            return []
        }
    }

    func readSnapshot(id: String) throws -> LauncherSnapshotDocument? {
        let source = try snapshotFile(id: id)
        do {
            try verifyDirectory(snapshots)
            let attributes = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
                  let size = attributes.fileSize, size <= Self.maximumSnapshotBytes else { throw Failure.unavailable }
            return try JSONDecoder().decode(LauncherSnapshotDocument.self, from: Data(contentsOf: source))
        } catch let error as CocoaError where Self.isMissing(error) {
            return nil
        }
    }

    func saveSnapshot(_ snapshot: LauncherSnapshotDocument, id: String) throws {
        try createDirectory(snapshots)
        let bytes = try JSONEncoder().encode(snapshot)
        guard bytes.count <= Self.maximumSnapshotBytes else { throw Failure.unavailable }
        try bytes.write(to: snapshotFile(id: id), options: [.atomic])
        guard try readSnapshot(id: id) == snapshot else { throw Failure.unavailable }
    }

    func removeSnapshot(id: String) throws {
        try FileManager.default.removeItem(at: snapshotFile(id: id))
    }

    func archiveDamagedLibrary(_ bytes: Data) throws {
        let recovery = directory.appendingPathComponent("Recovery", isDirectory: true)
        try createDirectory(recovery)
        let archive = recovery.appendingPathComponent("library-\(UUID().uuidString).json")
        try bytes.write(to: archive, options: [.atomic])
        guard try Data(contentsOf: archive) == bytes else { throw Failure.unavailable }
    }

    func saveIcons(_ images: [LauncherCustomIcon]) throws {
        guard !images.isEmpty else { return }
        let folder = directory.appendingPathComponent("Icons", isDirectory: true)
        try createDirectory(folder)
        var pending: [String: Data] = [:]
        for image in images {
            if let earlier = pending[image.id], earlier != image.bytes { throw LauncherCustomIcon.Failure.conflictingImage }
            pending[image.id] = image.bytes
        }
        let stored = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".png") })
        let names = Set(pending.keys.map { "\($0).png" })
        guard stored.union(names).count <= LauncherCustomIcon.maximumStored else { throw LauncherCustomIcon.Failure.directoryLimit }
        for (id, bytes) in pending {
            try Task.checkCancellation()
            let name = "\(id).png"
            let file = folder.appendingPathComponent(name)
            if let existing = try BoundedFileReader.read(file, limit: LauncherCustomIcon.maximumBytes) {
                guard existing == bytes else { throw LauncherCustomIcon.Failure.conflictingImage }
            } else {
                try bytes.write(to: file, options: .atomic)
                guard try BoundedFileReader.read(file, limit: LauncherCustomIcon.maximumBytes) == bytes else {
                    throw LauncherCustomIcon.Failure.conflictingImage
                }
            }
        }
    }

    private func snapshotFile(id: String) throws -> URL {
        guard Self.isSnapshotID(id) else { throw Failure.unavailable }
        return snapshots.appendingPathComponent(id, isDirectory: false).appendingPathExtension("json")
    }

    private func createDirectory(_ location: URL) throws {
        try FileManager.default.createDirectory(
            at: location, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        try verifyDirectory(location)
    }

    private func verifyDirectory(_ location: URL) throws {
        let attributes = try location.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard attributes.isDirectory == true, attributes.isSymbolicLink != true else { throw Failure.unavailable }
    }

    private static func isSnapshotID(_ value: String) -> Bool {
        value.utf8.count <= 80
            && (value.hasPrefix("daily-") || value.hasPrefix("manual-") || value.hasPrefix("restore-") || value.hasPrefix("import-"))
            && value.utf8.allSatisfy { $0 == 45 || (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }
    }

    private static func isMissing(_ error: CocoaError) -> Bool {
        error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile
    }
}
