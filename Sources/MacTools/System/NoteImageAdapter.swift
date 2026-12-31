#if os(macOS)
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import MacToolsCore
import UniformTypeIdentifiers

/// Inspects local images and clipboard encodings before any full-resolution decode.
actor NoteImageAdapter {
    enum Input: Sendable {
        case file(URL)
        case clipboard(Data)
    }

    func prepare(_ input: Input) throws -> NoteImage {
        let bytes: Data
        let mayConvert: Bool
        switch input {
        case .file(let url):
            guard let loaded = try NotesFileReader.read(url, limit: NotesWorkspace.maximumAssetBytes) else {
                throw NoteImage.Failure.unsupported
            }
            (bytes, mayConvert) = (loaded, false)
        case .clipboard(let data):
            (bytes, mayConvert) = (data, true)
        }
        guard bytes.count <= NotesWorkspace.maximumAssetBytes else { throw NoteImage.Failure.limits }
        let options = [kCGImageSourceShouldCache as String: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(bytes as CFData, options),
              CGImageSourceGetCount(source) > 0, CGImageSourceGetStatus(source) == .statusComplete,
              let type = CGImageSourceGetType(source),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [String: Any],
              let width = (properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue
        else { throw NoteImage.Failure.unsupported }
        try NoteImage.validateDimensions(width: width, height: height)
        try Task.checkCancellation()

        let format: NoteImage.Format
        let contents: Data
        let identifier = type as String
        switch identifier {
        case UTType.png.identifier:
            (format, contents) = (.png, bytes)
        case UTType.jpeg.identifier:
            (format, contents) = (.jpeg, bytes)
        case UTType.tiff.identifier where mayConvert:
            (format, contents) = (.png, try encodePNG(source))
        default:
            throw NoteImage.Failure.unsupported
        }
        if identifier != UTType.tiff.identifier {
            let thumbnailOptions: [String: Any] = [kCGImageSourceCreateThumbnailFromImageAlways as String: true,
                                                   kCGImageSourceThumbnailMaxPixelSize as String: 32]
            guard CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) != nil,
                  CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
                throw NoteImage.Failure.unsupported
            }
        }
        try Task.checkCancellation()
        let digest = SHA256.hash(data: contents).map { String(format: "%02x", $0) }.joined()
        return try NoteImage(bytes: contents, format: format, width: width, height: height, contentID: digest)
    }

    private func encodePNG(_ source: CGImageSource) throws -> Data {
        let data = NSMutableData()
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil)
        else { throw NoteImage.Failure.unsupported }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw NoteImage.Failure.unsupported }
        guard data.length <= NotesWorkspace.maximumAssetBytes else { throw NoteImage.Failure.limits }
        return data as Data
    }
}
#endif
