import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Reads bounded regular files without resolving symbolic links.
public enum NotesFileReader {
    public static func read(_ file: URL, limit: Int) throws -> Data? {
        guard file.isFileURL, limit >= 0, limit < Int.max else { throw NotesWorkspaceRepository.Failure.unsafeFile }
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            if errno == ENOENT { return nil }
            throw NotesWorkspaceRepository.Failure.unsafeFile
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0, metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            throw NotesWorkspaceRepository.Failure.unsafeFile
        }
        guard metadata.st_size >= 0, metadata.st_size <= Int64(limit) else { throw NotesWorkspaceRepository.Failure.sizeLimit }
        let bytes = try handle.read(upToCount: limit + 1) ?? Data()
        guard bytes.count <= limit else { throw NotesWorkspaceRepository.Failure.sizeLimit }
        return bytes
    }
}
