import Foundation

/// Stores one write-ahead record in a private directory. Callers serialize the full transaction across processes.
public struct LocalKeyboardRecoveryRepository: LocalKeyboardMappingJournal {
    public enum Failure: Error, Equatable {
        case unsafeDirectory
        case unsafeRecord
        case occupied
        case recordChanged
    }

    private let directory: URL
    private var file: URL { directory.appendingPathComponent("recovery.json") }

    public init(directory: URL) {
        self.directory = directory
    }

    public func load() throws -> LocalKeyboardMappingRecord? {
        do {
            try validateDirectory(directory)
        } catch let error as CocoaError where Self.isMissing(error) {
            return nil
        }
        do {
            let attributes = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
                  let size = attributes.fileSize, (1...1_048_576).contains(size) else { throw Failure.unsafeRecord }
            return try JSONDecoder().decode(LocalKeyboardMappingRecord.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where Self.isMissing(error) {
            return nil
        }
    }

    public func begin(_ record: LocalKeyboardMappingRecord) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        try validateDirectory(directory)
        guard try load() == nil else { throw Failure.occupied }
        let data = try JSONEncoder().encode(record)
        guard data.count <= 1_048_576 else { throw Failure.unsafeRecord }
        try data.write(to: file, options: .atomic)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.synchronize()
    }

    public func finish(_ record: LocalKeyboardMappingRecord) throws {
        try verifyCurrent(record)
        try FileManager.default.removeItem(at: file)
    }

    public func archive(_ record: LocalKeyboardMappingRecord) throws {
        try verifyCurrent(record)
        let archive = directory.appendingPathComponent("Archive", isDirectory: true)
        try FileManager.default.createDirectory(
            at: archive, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        try validateDirectory(archive)
        let destination = archive.appendingPathComponent("\(UUID().uuidString).json")
        try FileManager.default.moveItem(at: file, to: destination)
    }

    private func verifyCurrent(_ record: LocalKeyboardMappingRecord) throws {
        guard let stored = try load(), stored.matches(record) else { throw Failure.recordChanged }
    }

    private func validateDirectory(_ path: URL) throws {
        let values = try path.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        let attributes = try FileManager.default.attributesOfItem(atPath: path.path)
        guard values.isDirectory == true, values.isSymbolicLink != true,
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw Failure.unsafeDirectory
        }
    }

    private static func isMissing(_ error: CocoaError) -> Bool {
        error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
    }
}
