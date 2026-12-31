import Foundation

/// A validated PNG or JPEG ready to be stored with a note.
public struct NoteImage: Sendable {
    public enum Format: String, Sendable { case png, jpeg = "jpg" }
    public enum Failure: Error, Equatable { case unsupported, limits, invalidIdentifier, assetConflict }

    public static let maximumEdge = 8192
    public static let maximumPixels = 12_000_000

    public let bytes: Data
    public let format: Format
    public let contentID: String

    public init(bytes: Data, format: Format, width: Int, height: Int, contentID: String) throws {
        guard bytes.count <= NotesWorkspace.maximumAssetBytes else { throw Failure.limits }
        try Self.validateDimensions(width: width, height: height)
        let signature: [UInt8] = switch format {
        case .png: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        case .jpeg: [0xFF, 0xD8, 0xFF]
        }
        guard bytes.starts(with: signature) else { throw Failure.unsupported }
        guard contentID.utf8.count == 64,
              contentID.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw Failure.invalidIdentifier
        }
        self.bytes = bytes
        self.format = format
        self.contentID = contentID
    }

    public static func validateDimensions(width: Int, height: Int) throws {
        guard (1...maximumEdge).contains(width), (1...maximumEdge).contains(height), width <= maximumPixels / height else {
            throw Failure.limits
        }
    }
}

public struct NoteAttachment: Equatable, Sendable {
    public let fileName: String
    public var markdown: String { "![图片](../assets/\(fileName))" }
}

/// A single file in the active workspace's assets directory.
public struct NoteAssetReference: Hashable, Sendable {
    public let fileName: String

    public init?(markdownPath: String) {
        let trimmed = markdownPath.trimmingCharacters(in: .whitespaces)
        let path = trimmed.hasPrefix("<") && trimmed.hasSuffix(">") ? String(trimmed.dropFirst().dropLast()) : trimmed
        let prefix = "../assets/"
        guard path.hasPrefix(prefix), let name = String(path.dropFirst(prefix.count)).removingPercentEncoding,
              !name.hasPrefix("."), !name.hasSuffix(" "), !name.hasSuffix("."),
              name.utf8.count <= 240, name.contains("."),
              !name.contains(where: { "/\\:?#".contains($0) }),
              name.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 }),
              let ext = name.split(separator: ".").last?.lowercased(),
              ["png", "jpg", "jpeg"].contains(ext) else { return nil }
        fileName = name
    }
}
