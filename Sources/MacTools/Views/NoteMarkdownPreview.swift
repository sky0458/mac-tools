#if os(macOS)
import AppKit
import MacToolsCore

@MainActor
final class NoteMarkdownPreview: NSScrollView, NSTextViewDelegate {
    private let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 285, height: 280))
    var onToggleTask: ((Int) -> Void)?

    override init(frame: NSRect) {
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
        text.setAccessibilityLabel("Markdown 预览")
        text.delegate = self
        documentView = text
        hasVerticalScroller = true
        autohidesScrollers = true
    }

    required init?(coder: NSCoder) { return nil }

    func setPaperBackground(_ color: NSColor) {
        backgroundColor = color
        text.backgroundColor = color
    }

    func clear() { text.string = "" }

    func showUnavailable() {
        text.string = "正文超过预览大小限制。"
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
                marker = checked ? "☑  " : "☐  "
            case .code:
                font = .monospacedSystemFont(ofSize: 12, weight: .regular)
                paragraphs.firstLineHeadIndent = 8
                paragraphs.headIndent = 8
                paragraphs.paragraphSpacing = 1
            }
            let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraphs]
            if !marker.isEmpty {
                var attributes = base
                if let offset = block.taskOffset, let action = URL(string: "mactools-note-task://marker/\(offset)") {
                    attributes[.link] = action
                }
                rendered.append(NSAttributedString(string: marker, attributes: attributes))
            }
            for span in block.spans {
                var attributes = base
                if checkedTask { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                switch span.style {
                case .plain: break
                case .strong:
                    attributes[.font] = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
                case .emphasis:
                    attributes[.font] = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
                case .code:
                    attributes[.font] = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
                case .strike:
                    attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                case .link(let url):
                    attributes[.link] = url
                }
                rendered.append(NSAttributedString(string: span.text, attributes: attributes))
            }
            if index < blocks.count - 1 { rendered.append(NSAttributedString(string: "\n", attributes: base)) }
        }
        text.textStorage?.setAttributedString(rendered)
    }
}
#endif
