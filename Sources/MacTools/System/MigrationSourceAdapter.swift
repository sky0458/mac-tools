#if os(macOS)
import CryptoKit
import Foundation
import MacToolsCore

enum MigrationSourceAdapter {
    static func file(_ source: URL, limit: Int) throws -> Data {
        guard let data = try BoundedFileReader.read(source, limit: limit) else { throw CocoaError(.fileReadNoSuchFile) }
        return data
    }

    static func fingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
#endif
