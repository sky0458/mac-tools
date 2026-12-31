import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Holds a nonblocking exclusive lock in a private application data directory.
public final class ExclusiveFileLease: Sendable {
    public enum Failure: Error, Equatable {
        case unavailable
        case occupied
    }

    private let descriptor: Int32

    public enum Scope: String {
        case keyboard = "mapping.lock"
        case launcher = "library.lock"
        case notes = "workspace.lock"
        case settings = "settings.lock"
    }

    public init(directory: URL, scope: Scope, createDirectoryIfMissing: Bool = true) throws {
        if createDirectoryIfMissing {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
        }
        let attributes = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        let permissions = try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? Int
        let prohibitedPermissions = scope == .notes || scope == .settings ? 0o022 : 0o077
        guard attributes.isDirectory == true, attributes.isSymbolicLink != true,
              let permissions, permissions & prohibitedPermissions == 0 else { throw Failure.unavailable }

        let path = directory.appendingPathComponent(scope.rawValue).path
        let descriptor = open(path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard descriptor >= 0 else { throw Failure.unavailable }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0, metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            close(descriptor)
            throw Failure.unavailable
        }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let failure: Failure = errno == EWOULDBLOCK ? .occupied : .unavailable
            close(descriptor)
            throw failure
        }
        self.descriptor = descriptor
    }

    deinit { close(descriptor) }
}
