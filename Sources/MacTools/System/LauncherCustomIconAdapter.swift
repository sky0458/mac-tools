#if os(macOS)
import CoreGraphics
import Foundation
import ImageIO
import MacToolsCore
import UniformTypeIdentifiers

enum LauncherCustomIconAdapter {
    struct Selection: Sendable {
        let assets: [String: LauncherCustomIcon]
        let skipped: Int
    }

    static func inspect(_ directory: URL, preview: RolanMigrationPreview, batch: String) throws -> Selection {
        try verifyDirectory(directory)
        let prefix = LauncherTargetSystem.rolanPrefix(format: preview.format, batch: batch)
        var seen: Set<String> = []
        var images: [String: LauncherCustomIcon] = [:]
        var references: [String: LauncherCustomIcon] = [:]
        var skipped = 0
        for item in preview.groups.flatMap(\.items) {
            try Task.checkCancellation()
            guard let name = item.customIconFile else { continue }
            if seen.count < 128, seen.insert(name).inserted {
                images[name] = try? prepare(directory.appendingPathComponent(name, isDirectory: false))
            }
            if let icon = images[name] { references[prefix + item.id] = icon }
            else { skipped += 1 }
        }
        return Selection(assets: references, skipped: skipped)
    }

    static func readStoredIcon(_ file: URL) -> CGImage? {
        guard (try? verifyDirectory(file.deletingLastPathComponent())) != nil,
              let bytes = try? BoundedFileReader.read(file, limit: LauncherCustomIcon.maximumBytes),
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let type = CGImageSourceGetType(source), type as String == UTType.png.identifier,
              validSize(source, maximum: LauncherCustomIcon.maximumEdge) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func prepare(_ url: URL) throws -> LauncherCustomIcon {
        let options = [kCGImageSourceShouldCache as String: false] as CFDictionary
        guard let bytes = try BoundedFileReader.read(url, limit: 512 * 1024),
              let source = CGImageSourceCreateWithData(bytes as CFData, options), let type = CGImageSourceGetType(source),
              [UTType.png.identifier, UTType.jpeg.identifier, UTType.tiff.identifier, "com.apple.icns"].contains(type as String),
              validSize(source, maximum: 2_048) else { throw LauncherCustomIcon.Failure.invalidImage }
        let thumbnailOptions: [String: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways as String: true,
            kCGImageSourceCreateThumbnailWithTransform as String: true,
            kCGImageSourceThumbnailMaxPixelSize as String: LauncherCustomIcon.maximumEdge,
        ]
        guard let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw LauncherCustomIcon.Failure.invalidImage }
        let converted = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(converted as CFMutableData, UTType.png.identifier as CFString, 1, nil)
        else { throw LauncherCustomIcon.Failure.invalidImage }
        CGImageDestinationAddImage(destination, bitmap, nil)
        guard CGImageDestinationFinalize(destination) else { throw LauncherCustomIcon.Failure.invalidImage }
        let payload = converted as Data
        return try LauncherCustomIcon(id: MigrationSourceAdapter.fingerprint(payload), bytes: payload)
    }

    private static func validSize(_ source: CGImageSource, maximum: Int) -> Bool {
        let options = [kCGImageSourceShouldCache as String: false] as CFDictionary
        guard (1...32).contains(CGImageSourceGetCount(source)),
              let values = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [String: Any],
              let width = (values[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue,
              let height = (values[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue else { return false }
        return (1...maximum).contains(width) && (1...maximum).contains(height)
    }

    private static func verifyDirectory(_ directory: URL) throws {
        let properties = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard properties.isDirectory == true, properties.isSymbolicLink != true else { throw BoundedFileReader.Failure.unsafeFile }
    }
}
#endif
