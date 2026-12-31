import Foundation

public struct LauncherLibraryRepository: Sendable {
    public enum Failure: Error {
        case unavailable
    }

    private let file: URL

    public init(file: URL) { self.file = file }

    func lease() throws -> ExclusiveFileLease {
        try ExclusiveFileLease(directory: file.deletingLastPathComponent(), scope: .launcher)
    }

    public func read() throws -> LauncherLibrary? {
        do {
            return try JSONDecoder().decode(LauncherLibrary.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    public func save(_ library: LauncherLibrary) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        try JSONEncoder().encode(library).write(to: file, options: .atomic)
    }
}
