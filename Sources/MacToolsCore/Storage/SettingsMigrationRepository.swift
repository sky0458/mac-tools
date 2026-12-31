import Foundation

struct SettingsMigrationRepository<Scope: MigratableSettings>: Sendable {
    let directory: URL
    private var prefix: String { "\(Scope.migrationName)-" }

    func read(_ id: String) throws -> SettingsMigrationRecord<Scope>? {
        guard Self.validID(id) else { throw SettingsMigrationStore<Scope>.Failure.invalidBatch }
        guard try hasDirectory() else { return nil }
        guard let bytes = try BoundedFileReader.read(file(for: id), limit: 1024 * 1024) else { return nil }
        let record = try JSONDecoder().decode(SettingsMigrationRecord<Scope>.self, from: bytes)
        guard record.version == 1, record.id == id else { throw SettingsMigrationStore<Scope>.Failure.invalidBatch }
        return record
    }

    func records() throws -> [SettingsMigrationRecord<Scope>] {
        guard try hasDirectory() else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                 options: [.skipsHiddenFiles])
        return files.compactMap { url in
            let stem = url.deletingPathExtension().lastPathComponent
            guard url.pathExtension == "json", stem.hasPrefix(prefix) else { return nil }
            return try? read(String(stem.dropFirst(prefix.count)))
        }
    }

    func save(_ record: SettingsMigrationRecord<Scope>) throws {
        guard Self.validID(record.id) else { throw SettingsMigrationStore<Scope>.Failure.invalidBatch }
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        _ = try read(record.id)
        try JSONEncoder().encode(record).write(to: file(for: record.id), options: .atomic)
        guard try read(record.id) == record else { throw SettingsMigrationStore<Scope>.Failure.invalidBatch }
    }

    static func validID(_ id: String) -> Bool {
        id.utf8.count == 64 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private func hasDirectory() throws -> Bool {
        do {
            let attributes = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard attributes.isDirectory == true, attributes.isSymbolicLink != true else {
                throw SettingsMigrationStore<Scope>.Failure.invalidBatch
            }
            return true
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return false
        }
    }

    private func file(for id: String) -> URL { directory.appendingPathComponent("\(prefix)\(id).json") }
}
