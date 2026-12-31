#if os(macOS)
import Foundation
import MacToolsCore

enum MigrationSourceAdapter {
    static func file(_ source: URL, limit: Int) throws -> Data {
        guard let data = try BoundedFileReader.read(source, limit: limit) else { throw CocoaError(.fileReadNoSuchFile) }
        return data
    }
}
#endif
