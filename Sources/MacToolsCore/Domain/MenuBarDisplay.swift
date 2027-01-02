import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A display's menu-bar band in global Quartz coordinates.
public struct MenuBarDisplay: Sendable {
    public let id: UInt32
    public let band: CGRect

    public init?(id: UInt32, bounds: CGRect, menuBarHeight: CGFloat) {
        guard id != 0, !bounds.isEmpty, bounds.minX.isFinite, bounds.minY.isFinite,
              bounds.width.isFinite, bounds.height.isFinite, menuBarHeight.isFinite, menuBarHeight > 0 else { return nil }
        self.id = id
        band = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: min(menuBarHeight, bounds.height))
    }

    /// A native menu extends below this display's bar and may have a small gap at the top.
    public func hasAttachedMenu(_ frame: CGRect) -> Bool {
        frame.width >= 8 && frame.height >= 8 && frame.maxY > band.maxY + 1
            && frame.intersects(band.insetBy(dx: 0, dy: -8))
    }

    /// Avoids choosing a display when mirrored or overlapping bands make a frame ambiguous.
    public static func containing(_ frame: CGRect, among displays: [Self]) -> Self? {
        guard !frame.isEmpty, frame.midX.isFinite, frame.midY.isFinite else { return nil }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        var match: Self?
        for display in displays where display.band.contains(center) {
            guard match == nil else { return nil }
            match = display
        }
        return match
    }
}
