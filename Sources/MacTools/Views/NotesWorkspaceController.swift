#if os(macOS)
import AppKit
import MacToolsCore

@MainActor
final class NotesWorkspaceController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let notes: NotesHandler
    private let table = NSTableView()
    private let status = NSTextField(labelWithString: "")
    private let add = NSButton()
    private let openButton = NSButton()
    private var rows: [NotesWorkspace.Entry] = []
    private var editors: [UUID: NSPanel] = [:]
    private var loading = false

    init(notes: NotesHandler) {
        self.notes = notes
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { return nil }

    override func loadView() {
        let background = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 335, height: 285))
        background.material = .sidebar
        background.blendingMode = .behindWindow
        view = background

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("note-title"))
        table.addTableColumn(column)
        table.headerView = nil
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.style = .inset
        table.rowHeight = 33
        table.backgroundColor = .clear
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.doubleAction = #selector(openSelected)
        table.setAccessibilityLabel("工作区便签")

        let list = NSScrollView()
        list.documentView = table
        list.hasVerticalScroller = true
        list.autohidesScrollers = true
        list.drawsBackground = false

        add.title = "新建便签"
        add.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        add.imagePosition = .imageLeading
        add.bezelStyle = .rounded
        add.target = self
        add.action = #selector(create)
        openButton.title = "打开"
        openButton.target = self
        openButton.action = #selector(openSelected)
        openButton.bezelStyle = .rounded
        openButton.keyEquivalent = "\r"

        let reload = NSButton(image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "刷新便签") ?? NSImage(),
                              target: self, action: #selector(refresh))
        reload.bezelStyle = .roundRect
        let toolbar = NSStackView(views: [reload, add, openButton])
        toolbar.spacing = 7
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        let divider = NSBox()
        divider.boxType = .separator

        for subview in [toolbar, divider, list, status] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: background.topAnchor, constant: 12),
            toolbar.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -12),
            divider.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 9),
            divider.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 12),
            divider.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -12),
            list.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 4),
            list.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 5),
            list.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -5),
            status.topAnchor.constraint(equalTo: list.bottomAnchor, constant: 6),
            status.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 12),
            status.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -12),
            status.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -11),
        ])
        updateControls()
    }

    func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 335, height: 285),
                            styleMask: [.titled, .closable, .utilityWindow, .resizable], backing: .buffered, defer: false)
        panel.title = "便签"
        panel.minSize = NSSize(width: 290, height: 216)
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentViewController = self
        panel.center()
        return panel
    }

    func show(in panel: NSPanel) {
        _ = view
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(table)
        refresh()
    }

    func finishEditorsForQuit() -> Task<Bool, Never>? {
        let pending = editors.values.compactMap { $0.contentViewController as? NoteEditorController }
            .filter(\.needsFlush)
        guard !pending.isEmpty else { return nil }
        return Task {
            var saved = true
            for editor in pending {
                if !(await editor.finishForQuit()) { saved = false }
            }
            return saved
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        let name = NSTextField(labelWithString: rows[row].metadata.name)
        name.font = .systemFont(ofSize: 13, weight: .medium)
        name.lineBreakMode = .byTruncatingTail
        return name
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateControls() }

    @objc private func refresh() {
        guard start("正在读取便签…") else { return }
        Task { [weak self] in
            guard let self else { return }
            defer { self.finish() }
            do {
                let workspace = try await self.notes.load()
                self.showRows(workspace)
            } catch {
                self.status.stringValue = self.notes.message(for: error)
            }
        }
    }

    @objc private func create() {
        guard editors.count < NotesWorkspace.maximumVisible else {
            status.stringValue = "最多同时打开 12 张便签。"
            return
        }
        guard start("正在新建…") else { return }
        Task { [weak self] in
            guard let self else { return }
            defer { self.finish() }
            do {
                let editor = try await self.notes.create()
                if let workspace = self.notes.workspace { self.showRows(workspace, selected: editor.document.id) }
                self.showEditor(editor)
            } catch {
                self.status.stringValue = self.notes.message(for: error)
            }
        }
    }

    @objc private func openSelected() {
        guard rows.indices.contains(table.selectedRow) else { return }
        let id = rows[table.selectedRow].id
        if let existing = editors[id] {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        guard editors.count < NotesWorkspace.maximumVisible else {
            status.stringValue = "最多同时打开 12 张便签。"
            return
        }
        guard start("正在打开…") else { return }
        Task { [weak self] in
            guard let self else { return }
            defer { self.finish() }
            do {
                self.showEditor(try await self.notes.open(id))
                self.status.stringValue = "\(self.rows.count) 张便签"
            } catch {
                self.status.stringValue = self.notes.message(for: error)
            }
        }
    }

    private func showEditor(_ editor: NoteEditorHandler) {
        let id = editor.document.id
        let controller = NoteEditorController(editor: editor)
        controller.onClose = { [weak self] in self?.editors.removeValue(forKey: id) }
        let panel = controller.makePanel()
        editors[id] = panel
        let offset = CGFloat((editors.count - 1) % 5) * 18
        if let window = view.window {
            panel.setFrameTopLeftPoint(NSPoint(x: window.frame.maxX + 12 + offset, y: window.frame.maxY - offset))
        } else {
            panel.center()
        }
        if let screen = view.window?.screen ?? NSScreen.main {
            panel.setFrame(panel.constrainFrameRect(panel.frame, to: screen), display: false)
        }
        controller.show(in: panel)
    }

    private func showRows(_ workspace: NotesWorkspace, selected: UUID? = nil) {
        let previous = rows.indices.contains(table.selectedRow) ? rows[table.selectedRow].id : nil
        let wanted = selected ?? previous
        rows = workspace.entries.filter { !$0.metadata.trashed }
        table.reloadData()
        if let index = rows.firstIndex(where: { $0.id == wanted }) ?? rows.indices.first {
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            table.scrollRowToVisible(index)
        }
        view.window?.title = workspace.name
        status.stringValue = rows.isEmpty ? "暂无便签" : "\(rows.count) 张便签"
    }

    private func start(_ message: String) -> Bool {
        guard !loading else { return false }
        loading = true
        status.stringValue = message
        updateControls()
        return true
    }

    private func finish() {
        loading = false
        updateControls()
    }

    private func updateControls() {
        add.isEnabled = !loading && notes.workspace != nil
        openButton.isEnabled = !loading && rows.indices.contains(table.selectedRow)
    }
}
#endif
