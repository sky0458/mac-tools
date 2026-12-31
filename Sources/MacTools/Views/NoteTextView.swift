#if os(macOS)
import AppKit
import UniformTypeIdentifiers

@MainActor
final class NoteTextView: NSTextView {
    var onImage: ((NoteImageAdapter.Input) -> Bool)?

    override func paste(_ sender: Any?) {
        if let image = imageInput(from: .general) {
            _ = onImage?(image)
        } else {
            super.paste(sender)
        }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        supportsImage(sender.draggingPasteboard) ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        supportsImage(sender.draggingPasteboard) ? .copy : super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if let image = imageInput(from: sender.draggingPasteboard) {
            let point = convert(sender.draggingLocation, from: nil)
            let insertion = characterIndexForInsertion(at: point)
            if (0...string.utf16.count).contains(insertion) {
                setSelectedRange(NSRange(location: insertion, length: 0))
            }
            return onImage?(image) == true
        }
        return super.performDragOperation(sender)
    }

    private func supportsImage(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: [.png, .tiff]) != nil || imageFile(in: pasteboard) != nil
    }

    private func imageInput(from pasteboard: NSPasteboard) -> NoteImageAdapter.Input? {
        if let file = imageFile(in: pasteboard) { return .file(file) }
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pasteboard.data(forType: type) { return .clipboard(data) }
        }
        return nil
    }

    private func imageFile(in pasteboard: NSPasteboard) -> URL? {
        guard pasteboard.availableType(from: [.fileURL]) != nil else { return nil }
        return pasteboard.readObjects(forClasses: [NSURL.self], options: nil)?.compactMap { $0 as? URL }.first { url in
            let type = UTType(filenameExtension: url.pathExtension)
            return url.isFileURL && (type == .png || type == .jpeg)
        }
    }
}
#endif
