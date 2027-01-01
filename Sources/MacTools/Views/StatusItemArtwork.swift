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
}
#endif
