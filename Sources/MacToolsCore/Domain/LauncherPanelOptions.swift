import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Placement and visibility preferences for the launcher panel.
public struct LauncherPanelOptions: Codable, Equatable, Sendable {
    public enum Position: String, Codable, CaseIterable, Sendable {
        case center, upper

        /// Resolves the origin against the usable bounds of the chosen display.
        public func origin(for size: CGSize, in bounds: CGRect) -> CGPoint {
            let top = bounds.maxY - size.height
            let preferredY = switch self {
            case .center: bounds.midY - size.height / 2 + 38
            case .upper: top - 60
            }
            let centeredX = (bounds.midX - size.width / 2).rounded()
            return CGPoint(x: max(bounds.minX, min(bounds.maxX - size.width, centeredX)),
                           y: max(bounds.minY, min(top, preferredY.rounded())))
        }
    }

    public var position: Position
    public var hidesOnFocusLoss: Bool
    public var closesAfterOpen: Bool

    public init(position: Position = .center, hidesOnFocusLoss: Bool = true, closesAfterOpen: Bool = true) {
        self.position = position
        self.hidesOnFocusLoss = hidesOnFocusLoss
        self.closesAfterOpen = closesAfterOpen
    }
}
