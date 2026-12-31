import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A paper window's size and offsets from the top left of its last display.
public struct NoteWindowPlacement: Codable, Equatable, Sendable {
    public let displayID: String
    public let left: Double
    public let top: Double
    public let width: Double
    public let height: Double

    public init(displayID: String, frame: CGRect, visibleBounds: CGRect) {
        self.displayID = displayID
        left = Double(frame.minX - visibleBounds.minX)
        top = Double(visibleBounds.maxY - frame.maxY)
        width = Double(frame.width)
        height = Double(frame.height)
    }

    public var isValid: Bool {
        !displayID.isEmpty && displayID.utf8.count <= 128 && left.isFinite && top.isFinite
            && width.isFinite && width > 0 && height.isFinite && height > 0
    }

    /// Fits the same placement on a changed display or on the available fallback display.
    public func frame(in bounds: CGRect, minimumSize: CGSize) -> CGRect {
        let fittedWidth = min(bounds.width, max(minimumSize.width, CGFloat(width)))
        let fittedHeight = min(bounds.height, max(minimumSize.height, CGFloat(height)))
        let x = max(bounds.minX, min(bounds.maxX - fittedWidth, bounds.minX + CGFloat(left)))
        let y = max(bounds.minY, min(bounds.maxY - fittedHeight, bounds.maxY - CGFloat(top) - fittedHeight))
        return CGRect(x: x, y: y, width: fittedWidth, height: fittedHeight)
    }
}
