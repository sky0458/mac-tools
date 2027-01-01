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
    private var thumbnailTail: Task<Void, Never>?
    private var thumbnailSequence: UInt64 = 0

    static func validatesWorkspaceImage(_ bytes: Data) -> Bool {
        let options = [kCGImageSourceShouldCache as String: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(bytes as CFData, options), let type = CGImageSourceGetType(source),
              [UTType.png.identifier, UTType.jpeg.identifier].contains(type as String),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [String: Any],
              let width = (properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue,
              (try? NoteImage.validateDimensions(width: width, height: height)) != nil else { return false }
        let thumbnail: [String: Any] = [kCGImageSourceCreateThumbnailFromImageAlways as String: true,
                                       kCGImageSourceThumbnailMaxPixelSize as String: 32]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnail as CFDictionary) != nil
            && CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
    }

    func prepare(_ input: Input) throws -> NoteImage {
        let bytes: Data
        let mayConvert: Bool
        switch input {
        case .file(let url):
            guard let loaded = try BoundedFileReader.read(url, limit: NotesWorkspace.maximumAssetBytes) else {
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

    func thumbnail(_ reference: NoteAssetReference, workspace: UUID, note: UUID, store: NotesWorkspaceStore) async throws -> Data? {
        let preceding = thumbnailTail
        thumbnailSequence &+= 1
        let sequence = thumbnailSequence
        let work = Task<Data?, Error> {
            await preceding?.value
            try Task.checkCancellation()
            guard let bytes = try await store.image(reference, workspace: workspace, note: note) else { return nil }
            try Task.checkCancellation()
            return try makeThumbnail(bytes)
        }
        thumbnailTail = Task { _ = try? await work.value }
        defer { if thumbnailSequence == sequence { thumbnailTail = nil } }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    private func makeThumbnail(_ bytes: Data) throws -> Data {
        let options = [kCGImageSourceShouldCache as String: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(bytes as CFData, options), let type = CGImageSourceGetType(source),
              [UTType.png.identifier, UTType.jpeg.identifier].contains(type as String),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [String: Any],
              let width = (properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue
        else { throw NoteImage.Failure.unsupported }
        try NoteImage.validateDimensions(width: width, height: height)
        let thumbnail: [String: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways as String: true,
            kCGImageSourceCreateThumbnailWithTransform as String: true,
            kCGImageSourceThumbnailMaxPixelSize as String: 256,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnail as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw NoteImage.Failure.unsupported }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                     bytesPerRow: image.width * 4, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw NoteImage.Failure.unsupported }
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let fitted = bitmap.makeImage() else { throw NoteImage.Failure.unsupported }
        return try pngBytes(fitted)
    }

    private func encodePNG(_ source: CGImageSource) throws -> Data {
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw NoteImage.Failure.unsupported }
        return try pngBytes(image)
    }

    private func pngBytes(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil)
        else { throw NoteImage.Failure.unsupported }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw NoteImage.Failure.unsupported }
        guard data.length <= NotesWorkspace.maximumAssetBytes else { throw NoteImage.Failure.limits }
        return data as Data
    }
}
#endif
