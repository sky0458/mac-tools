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
            try validateDirectory()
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
        try validateDirectory()
        guard try load() == nil else { throw Failure.occupied }
        let data = try JSONEncoder().encode(record)
        guard data.count <= 1_048_576 else { throw Failure.unsafeRecord }
        try data.write(to: file, options: .atomic)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.synchronize()
    }

    public func finish(_ record: LocalKeyboardMappingRecord) throws {
        guard let stored = try load(), stored.matches(record) else { throw Failure.recordChanged }
        try FileManager.default.removeItem(at: file)
    }

    private func validateDirectory() throws {
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        guard values.isDirectory == true, values.isSymbolicLink != true,
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw Failure.unsafeDirectory
        }
    }

    private static func isMissing(_ error: CocoaError) -> Bool {
        error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
    }
}
