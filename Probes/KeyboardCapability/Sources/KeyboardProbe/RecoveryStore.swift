#if os(macOS)
import Darwin
import Foundation
import KeyboardMappingRules

/// Keeps one write-ahead record and excludes another running probe until it is closed.
final class RecoveryStore {
    private let file: URL
    private let descriptor: Int32

    init() throws {
        let directory = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appendingPathComponent("MacToolsKeyboardProbe", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        let info = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard info.isDirectory == true, info.isSymbolicLink != true else {
            throw ProbeError.message("The recovery directory is not a private directory.")
        }
        file = directory.appendingPathComponent("recovery.json")
        let lockPath = directory.appendingPathComponent("probe.lock").path
        let fd = open(lockPath, O_CREAT | O_RDWR | O_NOFOLLOW, mode_t(0o600))
        guard fd >= 0 else { throw ProbeError.message("Cannot open the probe lock.") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw ProbeError.message("Another keyboard probe holds the recovery lock.")
        }
        descriptor = fd
    }

    deinit { close(descriptor) }

    func load() throws -> MappingTransaction? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw ProbeError.message("The recovery record is not a regular file.")
        }
        return try JSONDecoder().decode(MappingTransaction.self, from: Data(contentsOf: file))
    }

    func save(_ value: MappingTransaction) throws {
        guard try load() == nil else { throw ProbeError.message("Recover the pending mapping first.") }
        try JSONEncoder().encode(value).write(to: file, options: .atomic)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.synchronize()
    }

    func clear() throws { try FileManager.default.removeItem(at: file) }
}
#endif
