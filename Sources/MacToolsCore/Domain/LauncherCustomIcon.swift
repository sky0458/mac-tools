import Foundation

/// A bounded content-addressed launcher image produced by the native image adapter.
public struct LauncherCustomIcon: Sendable {
    public enum Failure: Error, Equatable { case invalidImage, conflictingImage, directoryLimit }

    public static let maximumBytes = 128 * 1024
    public static let maximumEdge = 128
    public static let maximumStored = 1_024
    public let id: String
    public let bytes: Data

    public init(id: String, bytes: Data) throws {
        let signature: [UInt8] = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
        guard Self.validID(id), bytes.count <= Self.maximumBytes, bytes.starts(with: signature) else {
            throw Failure.invalidImage
        }
        self.id = id
        self.bytes = bytes
    }

    public static func validID(_ id: String) -> Bool {
        id.utf8.count == 64 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}
