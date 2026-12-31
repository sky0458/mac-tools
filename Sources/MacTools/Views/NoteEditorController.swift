#if os(macOS)
import AppKit
import MacToolsCore
import UniformTypeIdentifiers

@MainActor
final class NoteEditorController: NSViewController, NSWindowDelegate, NSTextViewDelegate {
    private let editor: NoteEditorHandler
    private let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 370, height: 290))
    private let scroll = NSScrollView()
    private let status = NSTextField(labelWithString: "")
    private let export = NSButton()
    private let reveal = NSButton()
    private var closing = false
    private var paper: NotesWorkspace.Paper
    var onClose: (() -> Void)?

    var needsFlush: Bool { editor.needsFlush || text.hasMarkedText() }

    init(editor: NoteEditorHandler) {
        self.editor = editor
        paper = editor.document.metadata.paper
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { return nil }

    override func loadView() {
        let background = NSView(frame: NSRect(x: 0, y: 0, width: 370, height: 318))
        view = background

        text.string = editor.document.text
        text.isRichText = false
        text.importsGraphics = false
        text.allowsUndo = true
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.font = .systemFont(ofSize: 15)
        text.textColor = .labelColor
        text.insertionPointColor = .labelColor
        text.backgroundColor = paperColor
        text.textContainerInset = NSSize(width: 15, height: 13)
        text.isHorizontallyResizable = false
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.delegate = self
        text.setAccessibilityLabel("Markdown 正文")

        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = paperColor
        let divider = NSBox()
        divider.boxType = .separator

        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        export.title = "另存为…"
        export.bezelStyle = .rounded
        export.controlSize = .small
        export.target = self
        export.action = #selector(exportCopy)
        reveal.title = "查看恢复稿"
        reveal.bezelStyle = .rounded
        reveal.controlSize = .small
        reveal.target = self
        reveal.action = #selector(revealRecovery)
        let footer = NSStackView(views: [status, reveal, export])
        footer.spacing = 5
        footer.alignment = .centerY

        for subview in [scroll, divider, footer] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: background.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            divider.topAnchor.constraint(equalTo: scroll.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            footer.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 6),
            footer.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -6),
            footer.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 10),
            footer.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -10),
        ])
        editor.onStatusChange = { [weak self] in self?.updateStatus() }
        updateStatus()
    }

    func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 370, height: 318),
                            styleMask: [.titled, .closable, .utilityWindow, .resizable], backing: .buffered, defer: false)
        panel.minSize = NSSize(width: 290, height: 170)
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.contentViewController = self
        panel.delegate = self
        applyMetadata(editor.document.metadata, to: panel)
        return panel
    }

    func applyMetadata(_ metadata: NotesWorkspace.Metadata, to panel: NSPanel) {
        panel.title = metadata.name
        panel.isFloatingPanel = metadata.pinned
        panel.level = metadata.pinned ? .floating : .normal
        if paper != metadata.paper {
            paper = metadata.paper
            let color = paperColor
            text.backgroundColor = color
            scroll.backgroundColor = color
        }
    }

    func show(in panel: NSPanel) {
        _ = view
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(text)
    }

    func textDidChange(_ notification: Notification) {
        guard !text.hasMarkedText() else { return }
        editor.replaceText(text.string)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !closing else { return false }
        commitComposition()
        guard needsFlush else { return true }
        closing = true
        Task { [weak self, weak sender] in
            guard let self else { return }
            let preserved = await self.finishForQuit()
            self.closing = false
            if preserved { sender?.close() }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) { onClose?() }

    func finishForQuit() async -> Bool {
        let safe = await pauseEditingAndSave()
        resumeEditing()
        return safe
    }

    func pauseEditingAndSave() async -> Bool {
        commitComposition()
        text.isEditable = false
        let safe = await editor.flush()
        if !safe { view.window?.makeKeyAndOrderFront(nil) }
        return safe
    }

    func resumeEditing() { text.isEditable = true }

    private var paperColor: NSColor {
        NSColor(name: nil) { [paper] appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let rgb: (CGFloat, CGFloat, CGFloat)
            switch paper {
            case .yellow: rgb = dark ? (0.16, 0.15, 0.13) : (1, 0.981, 0.925)
            case .blue: rgb = dark ? (0.105, 0.143, 0.188) : (0.922, 0.957, 1)
            case .green: rgb = dark ? (0.12, 0.16, 0.128) : (0.935, 0.98, 0.94)
            case .rose: rgb = dark ? (0.18, 0.128, 0.145) : (0.99, 0.943, 0.95)
            case .plain: return .textBackgroundColor
            }
            return NSColor(calibratedRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        }
    }

    func commitComposition() {
        guard text.hasMarkedText() else { return }
        text.unmarkText()
        editor.replaceText(text.string)
    }

    private func updateStatus() {
        export.isHidden = true
        reveal.isHidden = editor.recovery == nil
        view.window?.isDocumentEdited = editor.needsFlush
        switch editor.status {
        case .saved: status.stringValue = "已保存"
        case .pending: status.stringValue = "等待保存…"
        case .saving: status.stringValue = "正在保存…"
        case .recoveryFound: status.stringValue = "有可查看的恢复稿"
        case .copySaved: status.stringValue = "已另存 Markdown 副本"
        case .needsAttention(let issue, let draft):
            export.isHidden = false
            switch issue {
            case .tooLarge:
                status.stringValue = "正文超过 256 KiB，可另存为 Markdown。"
            case .externalChange:
                status.stringValue = draft == nil ? "磁盘正文已变更，请另存。" : "磁盘正文已变更，恢复稿已保存。"
            case .unavailable:
                status.stringValue = draft == nil ? "保存失败，请另存。" : "保存失败，恢复稿已保存。"
            }
        }
    }

    @objc private func revealRecovery() {
        if let recovery = editor.recovery { NSWorkspace.shared.activateFileViewerSelecting([recovery]) }
    }

    @objc private func exportCopy() {
        commitComposition()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText]
        let name = (view.window?.title ?? editor.document.metadata.name).replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(name).md"
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.editor.export(to: destination)
            } catch {
                self.status.stringValue = "无法写入副本，请选择其他位置。"
            }
        }
    }
}
#endif
