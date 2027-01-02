#if os(macOS)
import AppKit

@MainActor
enum StatusItemArtwork {
    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            NSColor.black.setStroke()

            let shell = NSBezierPath(roundedRect: NSRect(x: 1.75, y: 3.25, width: 14.5, height: 11.5),
                                     xRadius: 3.1, yRadius: 3.1)
            shell.lineWidth = 1.5
            shell.stroke()
            NSBezierPath(roundedRect: NSRect(x: 4.5, y: 10.5, width: 9, height: 1.35),
                         xRadius: 0.67, yRadius: 0.67).fill()
            NSBezierPath(roundedRect: NSRect(x: 4.5, y: 5.9, width: 3.9, height: 2.55),
                         xRadius: 0.78, yRadius: 0.78).fill()
            NSBezierPath(roundedRect: NSRect(x: 9.5, y: 5.9, width: 4, height: 2.55),
                         xRadius: 0.78, yRadius: 0.78).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    static let expandHiddenItems = makeChevron(pointsRight: false)
    static let collapseHiddenItems = makeChevron(pointsRight: true)

    private static func makeChevron(pointsRight: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            let side: CGFloat = pointsRight ? 6 : 12
            let tip: CGFloat = pointsRight ? 12 : 6
            let arrow = NSBezierPath()
            arrow.move(to: NSPoint(x: side, y: 12.5))
            arrow.line(to: NSPoint(x: tip, y: 9))
            arrow.line(to: NSPoint(x: side, y: 5.5))
            arrow.lineWidth = 1.35
            arrow.lineCapStyle = .round
            arrow.lineJoinStyle = .round
            arrow.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }

    static let alwaysHiddenMarker: NSImage? = {
        let image = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        image?.isTemplate = true
        return image
    }()
}
#endif
