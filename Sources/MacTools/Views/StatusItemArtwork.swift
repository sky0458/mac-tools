#if os(macOS)
import AppKit

@MainActor
enum StatusItemArtwork {
    static func make(itemsAreShown: Bool? = nil) -> NSImage {
        let width: CGFloat = itemsAreShown == nil ? 18 : 26
        let image = NSImage(size: NSSize(width: width, height: 18), flipped: false) { _ in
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
            if let itemsAreShown {
                let side: CGFloat = itemsAreShown ? 20 : 24
                let tip: CGFloat = itemsAreShown ? 24 : 20
                let arrow = NSBezierPath()
                arrow.move(to: NSPoint(x: side, y: 12))
                arrow.line(to: NSPoint(x: tip, y: 9))
                arrow.line(to: NSPoint(x: side, y: 6))
                arrow.lineWidth = 1.25
                arrow.lineCapStyle = .round
                arrow.lineJoinStyle = .round
                arrow.stroke()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    static let hiddenDivider = makeDivider(segments: [NSRect(x: 3.35, y: 3, width: 1.3, height: 10)])
    static let alwaysHiddenDivider = makeDivider(segments: [3.0, 6.8, 10.6].map {
        NSRect(x: 3.35, y: $0, width: 1.3, height: 2.4)
    })

    private static func makeDivider(segments: [NSRect]) -> NSImage {
        let image = NSImage(size: NSSize(width: 8, height: 16), flipped: false) { _ in
            NSColor.black.setFill()
            for segment in segments {
                NSBezierPath(roundedRect: segment, xRadius: 0.6, yRadius: 0.6).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
#endif
