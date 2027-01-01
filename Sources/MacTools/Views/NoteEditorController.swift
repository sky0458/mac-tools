#if os(macOS)
import AppKit
import MacToolsCore
import UniformTypeIdentifiers

@MainActor
final class NoteEditorController: NSViewController, NSWindowDelegate, NSTextViewDelegate {
    private static let renderer = NoteMarkdownRenderer()
    private let editor: NoteEditorHandler
    private let text = NoteTextView(frame: NSRect(x: 0, y: 0, width: 370, height: 290))
    private let scroll = NSScrollView()
    private let split = NSSplitView()
    private let status = NSTextField(labelWithString: "")
    private let export = NSButton()
    private let reveal = NSButton()
    private let previewButton = NSButton()
    private let imageButton = NSButton()
    private var closing = false
    private var paper: NotesWorkspace.Paper
    private var placement: NoteWindowPlacement?
    private var placing = false
    private var preview: NoteMarkdownPreview?
    private var previewWork: Task<Void, Never>?
    private var previewFrames: (original: CGRect, expanded: CGRect)?
    private var sourceRevision: UInt64 = 0
    private var previewRevision: UInt64?
    private var attachmentWork: Task<Void, Never>?
    private var pendingAttachment: NoteAttachment?
    var onClose: (() -> Void)?
    var onPlacement: ((NoteWindowPlacement) -> Void)?

    var needsFlush: Bool { editor.needsFlush || text.hasMarkedText() }
    var canSuspendForDisable: Bool { !closing && attachmentWork == nil && pendingAttachment == nil }

    init(editor: NoteEditorHandler, placement: NoteWindowPlacement? = nil) {
        self.editor = editor
        paper = editor.document.metadata.paper
        self.placement = placement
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
        text.setAccessibilityLabel(localized("Markdown 正文"))
        text.onImage = { [weak self] input in self?.attachImage(input) ?? false }
        text.registerForDraggedTypes(Array(Set(text.registeredDraggedTypes + [.fileURL, .png, .tiff])))

        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = paperColor
        split.isVertical = true
        split.dividerStyle = .thin
        split.addArrangedSubview(scroll)
        let divider = NSBox()
        divider.boxType = .separator

        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        configureFooterButton(export, symbol: "square.and.arrow.up", title: localized("另存为…"), action: #selector(exportCopy))
        configureFooterButton(reveal, symbol: "clock.arrow.circlepath", title: localized("查看恢复稿"), action: #selector(revealRecovery))
        configureFooterButton(previewButton, symbol: "rectangle.split.2x1", title: localized("预览"), action: #selector(togglePreview))
        configureFooterButton(imageButton, symbol: "photo", title: localized("图片…"), action: #selector(chooseImage))
        let footer = NSStackView(views: [status, reveal, export, imageButton, previewButton])
        footer.spacing = 5
        footer.alignment = .centerY

        for subview in [split, divider, footer] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            split.topAnchor.constraint(equalTo: background.topAnchor),
            split.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            divider.topAnchor.constraint(equalTo: split.bottomAnchor),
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

    private func configureFooterButton(_ button: NSButton, symbol: String, title: String, action: Selector) {
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.target = self
        button.action = action
        updateFooterButton(button, symbol: symbol, title: title)
    }

    private func updateFooterButton(_ button: NSButton, symbol: String, title: String) {
        button.title = title
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        button.imagePosition = button.image == nil ? .noImage : .imageOnly
        button.toolTip = title
        button.setAccessibilityLabel(title)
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
            preview?.setPaperBackground(color)
        }
    }

    func reposition(_ panel: NSPanel, using displays: [NotesDisplayAdapter.Display], fallbackID: String?,
                    initialTopLeft: NSPoint? = nil) {
        let preferred = placement.flatMap { saved in displays.first { $0.id == saved.displayID } }
        let fallback = displays.first { $0.id == fallbackID } ?? displays.first
        guard let display = preferred ?? fallback else { return }
        var initial = panel.frame
        if let initialTopLeft {
            initial.origin = NSPoint(x: initialTopLeft.x, y: initialTopLeft.y - initial.height)
        }
        let suggested = placement ?? NoteWindowPlacement(displayID: display.id, frame: initial,
                                                        visibleBounds: display.visibleBounds)
        let fitted = suggested.frame(in: display.visibleBounds, minimumSize: panel.minSize)
        if panel.frame != fitted {
            placing = true
            panel.setFrame(fitted, display: panel.isVisible)
            placing = false
        }
        if placement == nil {
            updatePlacement(NoteWindowPlacement(displayID: display.id, frame: panel.frame, visibleBounds: display.visibleBounds))
        }
    }

    func show(in panel: NSPanel) {
        _ = view
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(text)
    }

    func textDidChange(_ notification: Notification) {
        guard !text.hasMarkedText() else { return }
        sourceDidChange()
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText(),
              textView.selectedRange().length == 0,
              let edit = NoteMarkdown.continueList(in: textView.string, at: textView.selectedRange().location)
        else { return false }
        apply(edit, preservingSelection: false)
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !closing, text.isEditable else { return false }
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

    func windowWillClose(_ notification: Notification) {
        suspendPreview()
        attachmentWork?.cancel()
        onClose?()
    }

    func windowDidMove(_ notification: Notification) {
        guard !placing, NSEvent.pressedMouseButtons != 0, let window = notification.object as? NSWindow else { return }
        recordPlacement(window)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        if !placing, let window = notification.object as? NSWindow { recordPlacement(window) }
    }

    private func recordPlacement(_ window: NSWindow) {
        let middle = NSPoint(x: window.frame.midX, y: window.frame.midY)
        let display = window.screen ?? NSScreen.screens.first { $0.frame.contains(middle) }
        guard let display else { return }
        updatePlacement(NoteWindowPlacement(displayID: NotesDisplayAdapter.identifier(for: display), frame: window.frame,
                                            visibleBounds: display.visibleFrame))
    }

    private func updatePlacement(_ next: NoteWindowPlacement) {
        guard next.isValid, next != placement else { return }
        placement = next
        onPlacement?(next)
    }

    func finishForQuit() async -> Bool {
        let safe = await pauseEditingAndSave()
        resumeEditing()
        return safe
    }

    func pauseEditingAndSave() async -> Bool {
        if text.isEditable { pauseEditing() }
        let safe = await editor.flush()
        if !safe { view.window?.makeKeyAndOrderFront(nil) }
        return safe
    }

    func pauseEditing() {
        commitComposition()
        text.isEditable = false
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
        sourceDidChange()
    }

    private func sourceDidChange() {
        sourceRevision &+= 1
        editor.replaceText(text.string)
        refreshPreview()
    }

    private func toggleTask(at offset: Int) {
        guard text.isEditable, previewRevision == sourceRevision, !text.hasMarkedText(),
              let edit = NoteMarkdown.toggleTask(in: text.string, at: offset) else { return }
        view.window?.makeFirstResponder(text)
        apply(edit, preservingSelection: true)
    }

    private func apply(_ edit: NoteMarkdown.TextEdit, preservingSelection: Bool) {
        replaceSource(edit.replacement, in: edit.range, preservingSelection: preservingSelection)
    }

    private func replaceSource(_ replacement: String, in range: NSRange, preservingSelection: Bool = false) {
        let selection = text.selectedRange()
        let undo = text.undoManager
        text.breakUndoCoalescing()
        undo?.beginUndoGrouping()
        defer {
            undo?.endUndoGrouping()
            text.breakUndoCoalescing()
        }
        text.insertText(replacement, replacementRange: range)
        if preservingSelection { text.setSelectedRange(selection) }
    }

    @objc private func chooseImage() {
        guard text.isEditable else { return }
        if let pendingAttachment {
            commitComposition()
            self.pendingAttachment = nil
            updateFooterButton(imageButton, symbol: "photo", title: localized("图片…"))
            replaceSource(pendingAttachment.markdown, in: text.selectedRange())
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        _ = attachImage(.file(url))
    }

    private func attachImage(_ input: NoteImageAdapter.Input) -> Bool {
        guard attachmentWork == nil, pendingAttachment == nil, text.isEditable, !closing else { return false }
        commitComposition()
        let selected = text.selectedRange()
        let revision = sourceRevision
        status.stringValue = localized("正在保存图片…")
        imageButton.isEnabled = false
        attachmentWork = Task { [weak self] in
            guard let self else { return }
            defer {
                self.attachmentWork = nil
                self.imageButton.isEnabled = true
            }
            do {
                let attachment = try await self.editor.attach(input)
                guard !Task.isCancelled else { return }
                if self.sourceRevision == revision, self.text.selectedRange() == selected,
                   self.text.isEditable, !self.text.hasMarkedText() {
                    self.replaceSource(attachment.markdown, in: selected)
                } else {
                    self.pendingAttachment = attachment
                    self.updateFooterButton(self.imageButton, symbol: "paperclip", title: localized("插入图片"))
                    self.status.stringValue = localized("附件已保存，可在当前光标处插入。")
                }
            } catch is CancellationError {
                return
            } catch {
                self.status.stringValue = self.editor.attachmentMessage(error)
            }
        }
        return true
    }

    @objc private func togglePreview() {
        commitComposition()
        if let existing = preview {
            suspendPreview()
            split.removeArrangedSubview(existing)
            existing.removeFromSuperview()
            preview = nil
            updateFooterButton(previewButton, symbol: "rectangle.split.2x1", title: localized("预览"))
            if let panel = view.window, let frames = previewFrames, panel.frame == frames.expanded {
                placing = true
                panel.setFrame(frames.original, display: true)
                placing = false
            }
            previewFrames = nil
        } else {
            expandForPreview()
            let view = NoteMarkdownPreview(frame: .zero)
            view.setPaperBackground(paperColor)
            view.onToggleTask = { [weak self] offset in self?.toggleTask(at: offset) }
            view.loadThumbnail = { [weak self] reference in await self?.editor.thumbnail(for: reference) }
            split.addArrangedSubview(view)
            preview = view
            updateFooterButton(previewButton, symbol: "rectangle.split.2x1.fill", title: localized("关闭预览"))
            split.setPosition(split.bounds.width / 2, ofDividerAt: 0)
            refreshPreview()
        }
    }

    func refreshPreview() {
        guard let preview else { return }
        previewWork?.cancel()
        let source = text.string
        let revision = sourceRevision
        previewWork = Task { [weak self, weak preview] in
            do {
                try await Task.sleep(for: .milliseconds(45))
                let blocks = try await Self.renderer.project(source)
                guard !Task.isCancelled else { return }
                preview?.show(blocks)
                self?.previewRevision = revision
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                preview?.showUnavailable()
                self?.previewRevision = nil
            }
            self?.previewWork = nil
        }
    }

    func suspendPreview() {
        previewWork?.cancel()
        previewWork = nil
        previewRevision = nil
        preview?.clear()
    }

    private func expandForPreview() {
        guard let panel = view.window, let bounds = panel.screen?.visibleFrame else { return }
        let original = panel.frame
        let width = min(bounds.width, 620)
        guard width > original.width else { return }
        var expanded = original
        expanded.size.width = width
        expanded.origin.x = max(bounds.minX, min(bounds.maxX - width, original.midX - width / 2))
        placing = true
        panel.setFrame(expanded, display: true)
        placing = false
        previewFrames = (original, panel.frame)
    }

    private func updateStatus() {
        defer { status.toolTip = status.stringValue }
        export.isHidden = true
        reveal.isHidden = editor.recovery == nil
        view.window?.isDocumentEdited = editor.needsFlush
        switch editor.status {
        case .saved: status.stringValue = localized("已保存")
        case .pending: status.stringValue = localized("等待保存…")
        case .saving: status.stringValue = localized("正在保存…")
        case .recoveryFound: status.stringValue = localized("有可查看的恢复稿")
        case .copySaved: status.stringValue = localized("已另存 Markdown 副本")
        case .needsAttention(let issue, let draft):
            export.isHidden = false
            switch issue {
            case .tooLarge:
                status.stringValue = localized("正文超过 256 KiB，可另存为 Markdown。")
            case .externalChange:
                status.stringValue = draft == nil ? localized("磁盘正文已变更，请另存。") : localized("磁盘正文已变更，恢复稿已保存。")
            case .unavailable:
                status.stringValue = draft == nil ? localized("保存失败，请另存。") : localized("保存失败，恢复稿已保存。")
            }
        }
    }

    @objc private func revealRecovery() {
        guard let window = view.window, window.attachedSheet == nil else { return }
        Task { [weak self, weak window] in
            guard let self, let window else { return }
            guard let comparison = try? await self.editor.recoveryComparison() else {
                self.status.stringValue = localized("无法读取配对的恢复稿。")
                return
            }
            guard window.isVisible, window.attachedSheet == nil else { return }
            let alert = NSAlert()
            alert.messageText = localized("比较便签恢复稿")
            alert.accessoryView = self.recoveryColumns(stored: comparison.stored, draft: comparison.draft)
            alert.addButton(withTitle: localized("关闭比较"))
            alert.addButton(withTitle: localized("在访达显示"))
            let location = comparison.location
            alert.beginSheetModal(for: window) { response in
                MainActor.assumeIsolated {
                    if response == .alertSecondButtonReturn {
                        NSWorkspace.shared.activateFileViewerSelecting([location])
                    }
                }
            }
        }
    }

    private func recoveryColumns(stored: String, draft: String) -> NSView {
        let size = NSSize(width: 280, height: 240)
        let columns = [(localized("磁盘正文"), stored), (localized("恢复稿"), draft)].map { title, contents -> NSStackView in
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
            let text = NSTextView(frame: NSRect(origin: .zero, size: size))
            text.isEditable = false
            text.isRichText = false
            text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            text.textContainerInset = NSSize(width: 8, height: 8)
            text.isVerticallyResizable = true
            text.autoresizingMask = [.width]
            text.textContainer?.widthTracksTextView = true
            text.string = contents
            text.setAccessibilityLabel(title)
            let scroll = NSScrollView(frame: NSRect(origin: .zero, size: size))
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            scroll.documentView = text
            scroll.widthAnchor.constraint(equalToConstant: size.width).isActive = true
            scroll.heightAnchor.constraint(equalToConstant: size.height).isActive = true
            let column = NSStackView(views: [label, scroll])
            column.orientation = .vertical
            column.alignment = .leading
            return column
        }
        let view = NSStackView(views: columns)
        view.orientation = .horizontal
        view.spacing = 14
        view.frame = NSRect(x: 0, y: 0, width: size.width * 2 + view.spacing, height: size.height + 26)
        return view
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
                self.status.stringValue = localized("无法写入副本，请选择其他位置。")
            }
        }
    }
}
#endif
