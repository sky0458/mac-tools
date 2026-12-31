#if os(macOS)
import CryptoKit
import Foundation
import MacToolsCore

enum MigrationSourceAdapter {
    struct KeySwitchInput: Sendable {
        let bytes: Data
        let isJSON: Bool
        let hasRecovery: Bool
    }

    static func file(_ source: URL, limit: Int) throws -> Data {
        guard let data = try BoundedFileReader.read(source, limit: limit) else { throw CocoaError(.fileReadNoSuchFile) }
        return data
    }

    static func fingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func keySwitch(_ source: URL) throws -> KeySwitchInput {
        let properties = try source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard properties.isSymbolicLink != true else { throw BoundedFileReader.Failure.unsafeFile }
        let limit = KeySwitchMigrationPreview.maximumBytes
        if properties.isDirectory == true {
            let config = source.appendingPathComponent("configuration.json")
            let bytes = try file(config, limit: limit)
            let legacy = source.appendingPathComponent("recovery.json")
            let hasRecovery = FileManager.default.fileExists(atPath: legacy.path)
                || hasKeyboardTransactions(in: source.appendingPathComponent("transactions", isDirectory: true))
            return KeySwitchInput(bytes: bytes, isJSON: true, hasRecovery: hasRecovery)
        }
        return KeySwitchInput(bytes: try file(source, limit: limit), isJSON: source.pathExtension.lowercased() == "json",
                              hasRecovery: false)
    }

    private static func hasKeyboardTransactions(in directory: URL) -> Bool {
        guard let attributes = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
            return false
        }
        if attributes.isSymbolicLink == true { return true }
        guard attributes.isDirectory == true else { return false }
        guard let rows = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return true }
        return rows.contains { $0.hasSuffix(".json") }
    }
}
#endif
