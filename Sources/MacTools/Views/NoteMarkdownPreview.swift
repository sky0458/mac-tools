#if os(macOS)
import AppKit
import MacToolsCore

@MainActor
final class NoteMarkdownPreview: NSScrollView, NSTextViewDelegate {
    private struct ImageSlot {
        let offset: Int
        let reference: NoteAssetReference
        let attachment: NSTextAttachment
    }

    private let storage: NSTextStorage
    private let text: NSTextView
    var onToggleTask: ((Int) -> Void)?
    var loadThumbnail: (@MainActor (NoteAssetReference) async -> Data?)?
    private var slots: [ImageSlot] = []
    private var visibleOffsets: Set<Int> = []
    private var thumbnails: [NoteAssetReference: NSImage] = [:]
    private var missing: Set<NoteAssetReference> = []
    private var scanWork: Task<Void, Never>?
    private var imageWork: Task<Void, Never>?
    private var canLoadImages = true
    private var box = NSSize(width: 210, height: 116)
    private var imagePlaceholder = NSImage()
    private var missingPlaceholder = NSImage()

    override init(frame: NSRect) {
        let backing = NSTextStorage()
        let layout = NoteTaskLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 285, height: CGFloat.greatestFiniteMagnitude))
        backing.addLayoutManager(layout)
        layout.addTextContainer(container)
        storage = backing
        text = NoteReadingTextView(frame: NSRect(x: 0, y: 0, width: 285, height: 280), textContainer: container)
        super.init(frame: frame)
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = true
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainerInset = NSSize(width: 13, height: 13)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.setAccessibilityLabel(localized("Markdown 预览"))
        text.delegate = self
        documentView = text
        hasVerticalScroller = true
        autohidesScrollers = true
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(visibleBoundsChanged),
                                               name: NSView.boundsDidChangeNotification, object: contentView)
    }

    required init?(coder: NSCoder) { return nil }

    func setPaperBackground(_ color: NSColor) {
        backgroundColor = color
        text.backgroundColor = color
    }

    override func layout() {
        super.layout()
        visibleBoundsChanged()
    }

    func clear() {
        resetSlots()
        thumbnails.removeAll()
        text.string = ""
    }

    func pauseImages() {
        canLoadImages = false
        scanWork?.cancel()
        scanWork = nil
        imageWork?.cancel()
        imageWork = nil
        for slot in slots where visibleOffsets.contains(slot.offset) { install(imagePlaceholder, in: slot) }
        visibleOffsets.removeAll()
        thumbnails.removeAll()
    }

    func resumeImages() {
        canLoadImages = true
        visibleBoundsChanged()
    }

    func showUnavailable() {
        clear()
        text.string = localized("正文超过预览大小限制。")
        text.textColor = .secondaryLabelColor
        text.font = .systemFont(ofSize: 13)
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let url = link as? URL, url.scheme == "mactools-note-task", let offset = Int(url.lastPathComponent)
        else { return false }
        onToggleTask?(offset)
        return true
    }

    func show(_ blocks: [NoteMarkdown.Block]) {
        resetSlots()
        let width = max(66, min(232, contentSize.width - 34))
        if box.width != width { thumbnails.removeAll() }
        box.width = width
        imagePlaceholder = symbol("photo")
        missingPlaceholder = symbol("photo.badge.exclamationmark")
        let rendered = NSMutableAttributedString(string: "")
        for (index, block) in blocks.enumerated() {
            let paragraphs = NSMutableParagraphStyle()
            var font = NSFont.systemFont(ofSize: 14)
            var color = NSColor.labelColor
            var marker = ""
            var checkedTask = false
            paragraphs.paragraphSpacing = 4
            switch block.kind {
            case .paragraph, .blank: break
            case .heading(let level):
                font = .systemFont(ofSize: max(15, CGFloat(25 - level * 2)), weight: .semibold)
                paragraphs.paragraphSpacingBefore = 6
                paragraphs.paragraphSpacing = 6
            case .quote:
                color = .secondaryLabelColor
                paragraphs.firstLineHeadIndent = 8
                paragraphs.headIndent = 18
                marker = "│ "
            case .list(let label, let indentation):
                paragraphs.firstLineHeadIndent = CGFloat(indentation) * 5
                paragraphs.headIndent = paragraphs.firstLineHeadIndent + 16
                marker = label.count == 1 ? "•  " : "\(label) "
            case .task(let checked, let indentation):
                checkedTask = checked
                paragraphs.firstLineHeadIndent = CGFloat(indentation) * 5
                paragraphs.headIndent = paragraphs.firstLineHeadIndent + 16
                color = checked ? .secondaryLabelColor : .labelColor
                marker = checked ? "☑︎  " : "☐  "
            case .code:
                font = .monospacedSystemFont(ofSize: 12, weight: .regular)
                paragraphs.firstLineHeadIndent = 8
                paragraphs.headIndent = 8
                paragraphs.paragraphSpacing = 1
            }
            var base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraphs]
            if case .code = block.kind { base[.backgroundColor] = NSColor.labelColor.withAlphaComponent(0.065) }
            if !marker.isEmpty {
                var attributes = base
                if let offset = block.taskOffset, let action = URL(string: "mactools-note-task://marker/\(offset)") {
                    attributes[.link] = action
                }
                rendered.append(NSAttributedString(string: marker, attributes: attributes))
            }
            for span in block.spans {
                if case .image(let reference) = span.style {
                    insertImage(reference, label: span.text, attributes: base, into: rendered)
                    continue
                }
                var attributes = base
                if checkedTask { attributes[.noteTaskWave] = true }
                switch span.style {
                case .plain: break
                case .strong:
                    attributes[.font] = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
                case .emphasis:
                    attributes[.font] = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
                case .code:
                    attributes[.font] = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
                case .strike:
                    if !checkedTask { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                case .link(let url):
                    attributes[.link] = url
                case .image:
                    break
                }
                rendered.append(NSAttributedString(string: span.text, attributes: attributes))
            }
            if index < blocks.count - 1 { rendered.append(NSAttributedString(string: "\n", attributes: base)) }
        }
        storage.setAttributedString(rendered)
        if slots.isEmpty { thumbnails.removeAll() }
        visibleBoundsChanged()
    }

    private func insertImage(
        _ reference: NoteAssetReference?, label: String, attributes: [NSAttributedString.Key: Any],
        into rendered: NSMutableAttributedString
    ) {
        let attachment = NSTextAttachment()
        attachment.bounds = NSRect(origin: .zero, size: box)
        attachment.image = reference == nil ? missingPlaceholder : imagePlaceholder
        let offset = rendered.length
        if let reference { slots.append(ImageSlot(offset: offset, reference: reference, attachment: attachment)) }
        let image = NSMutableAttributedString(attributedString: NSAttributedString(attachment: attachment))
        image.addAttributes(attributes, range: NSRange(location: 0, length: image.length))
        let title = label.isEmpty ? (reference?.fileName ?? localized("图片不可用")) : label
        image.addAttribute(.toolTip, value: title, range: NSRange(location: 0, length: image.length))
        rendered.append(image)
    }

    private func resetSlots() {
        scanWork?.cancel()
        scanWork = nil
        imageWork?.cancel()
        imageWork = nil
        slots.removeAll()
        visibleOffsets.removeAll()
        missing.removeAll()
    }

    @objc private func visibleBoundsChanged() {
        guard canLoadImages, !slots.isEmpty, scanWork == nil else { return }
        scanWork = Task { [weak self] in
            await Task.yield()
            guard let self, !Task.isCancelled else { return }
            self.scanWork = nil
            self.updateVisibleImages()
        }
    }

    private func updateVisibleImages() {
        guard let layout = text.layoutManager, let container = text.textContainer, let loadThumbnail else { return }
        let origin = text.textContainerOrigin
        let bounds = text.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layout.glyphRange(forBoundingRect: bounds, in: container)
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let shown = Array(slots.lazy.filter { NSLocationInRange($0.offset, characters) }.prefix(3))
        let offsets = Set(shown.map(\.offset))
        guard offsets != visibleOffsets else { return }
        imageWork?.cancel()
        let removed = visibleOffsets.subtracting(offsets)
        for slot in slots where removed.contains(slot.offset) { install(imagePlaceholder, in: slot) }
        visibleOffsets = offsets
        let keys = Set(shown.map(\.reference))
        thumbnails = thumbnails.filter { keys.contains($0.key) }
        imageWork = Task { [weak self] in
            guard let self else { return }
            for slot in shown {
                guard !Task.isCancelled else { return }
                if let image = self.thumbnails[slot.reference] {
                    self.install(image, in: slot)
                    continue
                }
                if self.missing.contains(slot.reference) {
                    self.install(self.missingPlaceholder, in: slot)
                    continue
                }
                let data = await loadThumbnail(slot.reference)
                guard !Task.isCancelled, self.visibleOffsets.contains(slot.offset) else { return }
                if let data, let source = NSImage(data: data) {
                    let image = self.fitted(source)
                    self.thumbnails[slot.reference] = image
                    self.install(image, in: slot)
                } else {
                    self.missing.insert(slot.reference)
                    self.install(self.missingPlaceholder, in: slot)
                }
            }
            self.imageWork = nil
        }
    }

    private func install(_ image: NSImage, in slot: ImageSlot) {
        slot.attachment.image = image
        text.layoutManager?.invalidateDisplay(forCharacterRange: NSRange(location: slot.offset, length: 1))
    }

    private func symbol(_ name: String) -> NSImage {
        let icon = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
        return NSImage(size: box, flipped: false) { destination in
            NSColor.quaternaryLabelColor.withAlphaComponent(0.16).setFill()
            NSBezierPath(roundedRect: destination.insetBy(dx: 1, dy: 3), xRadius: 8, yRadius: 8).fill()
            icon?.draw(in: NSRect(x: destination.midX - 12, y: destination.midY - 12, width: 24, height: 24))
            return true
        }
    }

    private func fitted(_ source: NSImage) -> NSImage {
        let image = NSImage(size: box, flipped: false) { destination in
            let size = source.size
            guard size.width > 0, size.height > 0 else { return false }
            let scale = min(destination.width / size.width, destination.height / size.height)
            let width = size.width * scale
            let height = size.height * scale
            source.draw(in: NSRect(x: destination.midX - width / 2, y: destination.midY - height / 2,
                                   width: width, height: height))
            return true
        }
        image.cacheMode = .never
        return image
    }
}

private extension NSAttributedString.Key {
    static let noteTaskWave = Self("MacToolsNoteTaskWave")
}

@MainActor
private final class NoteReadingTextView: NSTextView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
private final class NoteTaskLayoutManager: NSLayoutManager {
    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let textStorage, glyphsToShow.length > 0 else { return }
        let visible = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        NSColor.secondaryLabelColor.setStroke()
        textStorage.enumerateAttribute(.noteTaskWave, in: visible) { checked, range, _ in
            guard checked != nil else { return }
            let glyphs = self.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            self.enumerateLineFragments(forGlyphRange: glyphs) { _, line, container, lineGlyphs, _ in
                let portion = NSIntersectionRange(glyphs, lineGlyphs)
                guard portion.length > 0 else { return }
                let bounds = self.boundingRect(forGlyphRange: portion, in: container)
                guard bounds.width > 0, bounds.width.isFinite else { return }
                let start = origin.x + bounds.minX
                let y = origin.y + line.midY
                let path = NSBezierPath()
                path.lineWidth = 0.9
                path.move(to: NSPoint(x: start, y: y))
                for x in stride(from: start, to: start + bounds.width, by: 5) {
                    let width = min(5, start + bounds.width - x)
                    path.curve(to: NSPoint(x: x + width, y: y),
                               controlPoint1: NSPoint(x: x + width / 3, y: y - 1.6),
                               controlPoint2: NSPoint(x: x + width * 2 / 3, y: y + 1.6))
                }
                path.stroke()
            }
        }
    }
}
#endif
