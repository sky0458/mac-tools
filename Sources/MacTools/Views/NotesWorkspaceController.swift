#if os(macOS)
import AppKit
import MacToolsCore

@MainActor
final class NotesWorkspaceController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let notes: NotesHandler
    private let table = NSTableView()
    private let status = NSTextField(labelWithString: "")
    private let add = NSButton()
    private let openButton = NSButton()
    private let manage = NSButton()
    private let groups = NSPopUpButton()
    private let search = NSSearchField()
    private var rows: [NotesWorkspace.Entry] = []
    private var editors: [UUID: NSPanel] = [:]
    private var session = NotesWindowSession()
    private var lastBackup: URL?
    private weak var activeMenu: NSMenu?
    private var observingDisplays = false
    private var loading = false
    private var preparingToDisable = false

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
        table.setAccessibilityLabel(localized("工作区便签"))

        let list = NSScrollView()
        list.documentView = table
        list.hasVerticalScroller = true
        list.autohidesScrollers = true
        list.drawsBackground = false

        add.title = localized("新建便签")
        add.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        add.imagePosition = .imageLeading
        add.bezelStyle = .rounded
        add.target = self
        add.action = #selector(create)
        openButton.title = localized("打开")
        openButton.target = self
        openButton.action = #selector(openSelected)
        openButton.bezelStyle = .rounded
        openButton.keyEquivalent = "\r"
        manage.title = localized("管理")
        manage.bezelStyle = .rounded
        manage.target = self
        manage.action = #selector(showManagement(_:))

        let reload = NSButton(image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: localized("刷新便签")) ?? NSImage(),
                              target: self, action: #selector(refresh))
        reload.bezelStyle = .roundRect
        let toolbar = NSStackView(views: [reload, manage, add, openButton])
        toolbar.spacing = 7
        groups.action = #selector(changeFilter)
        groups.target = self
        groups.setAccessibilityLabel(localized("按便签分组筛选"))
        search.delegate = self
        search.placeholderString = localized("搜索标题")
        search.setAccessibilityLabel(localized("搜索便签标题"))
        search.maximumRecents = 0
        let filters = NSStackView(views: [groups, search])
        filters.spacing = 7
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        let divider = NSBox()
        divider.boxType = .separator

        for subview in [toolbar, filters, divider, list, status] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: background.topAnchor, constant: 12),
            toolbar.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -12),
            filters.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 9),
            filters.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 12),
            filters.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -12),
            groups.widthAnchor.constraint(lessThanOrEqualToConstant: 140),
            divider.topAnchor.constraint(equalTo: filters.bottomAnchor, constant: 8),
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
        panel.title = localized("便签")
        panel.minSize = NSSize(width: 290, height: 216)
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.contentViewController = self
        panel.center()
        return panel
    }

    func show(in panel: NSPanel) {
        showManager(in: panel)
    }

    func showImported(_ directory: URL, in panel: NSPanel) {
        showManager(in: panel, loadWorkspace: false)
        switchWorkspace(.open(directory))
    }

    func toggle(in panel: NSPanel) {
        let trace = PerformanceTrace.begin("Toggle Note Windows")
        defer { PerformanceTrace.end("Toggle Note Windows", trace) }
        let hasVisiblePaper = editors.values.contains(where: \.isVisible)
        if hasVisiblePaper || (editors.isEmpty && panel.isVisible) {
            session.setPresented(false)
            updateDisplayObservation()
            activeMenu?.cancelTracking()
            groups.menu?.cancelTracking()
            for editor in editors.values {
                if let controller = editor.contentViewController as? NoteEditorController {
                    controller.commitComposition()
                    controller.suspendPreview(preservingText: true)
                }
                editor.orderOut(nil)
            }
            panel.orderOut(nil)
        } else if editors.isEmpty {
            showManager(in: panel)
        } else {
            revealPapers()
        }
    }

    private func showManager(in panel: NSPanel, loadWorkspace: Bool = true) {
        _ = view
        NSApp.activate()
        if !session.isPresented { revealPapers() }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(table)
        if loadWorkspace, notes.workspace == nil { refresh() }
    }

    private func revealPapers() {
        session.setPresented(true)
        repositionPapers()
        updateDisplayObservation()
        for id in session.visibleNotes {
            guard let paper = editors[id] else { continue }
            paper.orderFrontRegardless()
            (paper.contentViewController as? NoteEditorController)?.resumePreview()
        }
    }

    func finishEditorsForQuit() -> Task<Bool, Never>? {
        let pending = editors.values.compactMap { $0.contentViewController as? NoteEditorController }
            .filter(\.needsFlush)
        let placements = notes.finishPlacementWrites()
        guard !pending.isEmpty || placements != nil else { return nil }
        return Task {
            var saved = true
            for editor in pending {
                if !(await editor.finishForQuit()) { saved = false }
            }
            await placements?.value
            return saved
        }
    }

    func prepareToDisable() async -> Bool {
        let papers = editors.values.compactMap { $0.contentViewController as? NoteEditorController }
        guard papers.allSatisfy(\.canSuspendForDisable), start(localized("正在保存便签…")) else { return false }
        preparingToDisable = true
        activeMenu?.cancelTracking()
        groups.menu?.cancelTracking()
        for paper in papers { paper.pauseEditing() }
        for paper in papers {
            guard await paper.pauseEditingAndSave() else { return false }
        }
        return await notes.flushPlacements()
    }

    func finishDisabling(close: Bool) {
        guard preparingToDisable else { return }
        preparingToDisable = false
        if close {
            session.setPresented(false)
            updateDisplayObservation()
            for paper in Array(editors.values) { paper.close() }
        } else {
            for paper in editors.values {
                (paper.contentViewController as? NoteEditorController)?.resumeEditing()
            }
            status.stringValue = localized("便签仍可编辑。")
            finish()
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        let metadata = rows[row].metadata
        let name = NSTextField(labelWithString: metadata.name)
        name.font = .systemFont(ofSize: 13, weight: .medium)
        name.lineBreakMode = .byTruncatingTail
        guard metadata.pinned, let image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: localized("已置顶"))
        else { return name }
        let pin = NSImageView(image: image)
        pin.contentTintColor = .secondaryLabelColor
        pin.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
        let cell = NSStackView(views: [pin, name])
        cell.spacing = 6
        cell.alignment = .centerY
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateControls() }

    func controlTextDidChange(_ notification: Notification) { reloadRows() }

    @objc private func changeFilter() { reloadRows() }

    @objc private func refresh() {
        guard start(localized("正在读取便签…")) else { return }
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
        guard session.canOpenAnother else {
            status.stringValue = localized("最多同时打开 12 张便签。")
            return
        }
        guard scope != .trash else { return }
        let group = selectedGroup
        guard start(localized("正在新建…")) else { return }
        Task { [weak self] in
            guard let self else { return }
            defer { self.finish() }
            do {
                let editor = try await self.notes.create(group: group)
                if let workspace = self.notes.workspace { self.showRows(workspace, selected: editor.document.id) }
                self.showEditor(editor)
            } catch {
                self.status.stringValue = self.notes.message(for: error)
            }
        }
    }

    @objc private func openSelected() {
        guard let selectedEntry else { return }
        let id = selectedEntry.id
        if selectedEntry.metadata.trashed {
            edit(.setTrashed(id: id, trashed: false))
            return
        }
        if let existing = editors[id] {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        guard session.canOpenAnother else {
            status.stringValue = localized("最多同时打开 12 张便签。")
            return
        }
        guard start(localized("正在打开…")) else { return }
        let trace = PerformanceTrace.begin("Open Note")
        Task { [weak self] in
            defer { PerformanceTrace.end("Open Note", trace) }
            guard let self else { return }
            defer { self.finish() }
            do {
                self.showEditor(try await self.notes.open(id))
                self.status.stringValue = localized("%@ 张便签", self.rows.count.formatted())
            } catch {
                self.status.stringValue = self.notes.message(for: error)
            }
        }
    }

    @objc private func showRememberedPapers() {
        let opened = Set(session.openNotes)
        let capacity = NotesWorkspace.maximumVisible - opened.count
        guard capacity > 0 else {
            status.stringValue = localized("最多同时打开 12 张便签。")
            return
        }
        guard start(localized("正在打开保存的便签…")) else { return }
        Task { [weak self] in
            guard let self else { return }
            defer { self.finish() }
            do {
                let result = try await self.notes.openRemembered(excluding: opened, limit: capacity)
                for editor in result.editors { self.showEditor(editor) }
                if result.unavailable > 0 {
                    self.status.stringValue = localized("已打开 %@ 张，%@ 张无法读取。", result.editors.count.formatted(), result.unavailable.formatted())
                } else if result.deferred > 0 {
                    self.status.stringValue = localized("已打开 %@ 张，其余可在有空位时打开。", result.editors.count.formatted())
                } else {
                    self.status.stringValue = localized("已打开 %@ 张便签。", result.editors.count.formatted())
                }
            } catch {
                self.status.stringValue = self.notes.message(for: error)
            }
        }
    }

    private func showEditor(_ editor: NoteEditorHandler) {
        let id = editor.document.id
        guard session.open(id) else { return }
        let workspaceID = editor.document.workspaceID
        let controller = NoteEditorController(editor: editor, placement: notes.placement(for: id))
        controller.onClose = { [weak self] in
            self?.session.close(id)
            self?.editors.removeValue(forKey: id)
            self?.updateDisplayObservation()
        }
        controller.onPlacement = { [weak self] placement in
            guard let self, !preparingToDisable else { return }
            notes.remember(placement, for: id, in: workspaceID)
        }
        controller.onPinnedChange = { [weak self, weak controller] pinned in
            self?.edit(.setPinned(id: id, pinned: pinned)) { message in
                controller?.reportPaperProblem(message)
            }
        }
        let panel = controller.makePanel()
        editors[id] = panel
        let offset = CGFloat((editors.count - 1) % 5) * 18
        let topLeft = view.window.map { NSPoint(x: $0.frame.maxX + 12 + offset, y: $0.frame.maxY - offset) }
        controller.reposition(panel, using: NotesDisplayAdapter.available(), fallbackID: fallbackDisplayID,
                              initialTopLeft: topLeft)
        updateDisplayObservation()
        if session.isPresented { controller.show(in: panel) }
    }

    private var fallbackDisplayID: String? {
        (view.window?.screen ?? NSScreen.main).map(NotesDisplayAdapter.identifier(for:))
    }

    private func updateDisplayObservation() {
        let shouldObserve = session.isPresented && !editors.isEmpty
        guard shouldObserve != observingDisplays else { return }
        observingDisplays = shouldObserve
        if shouldObserve {
            NotificationCenter.default.addObserver(self, selector: #selector(displayConfigurationChanged),
                                                   name: NSApplication.didChangeScreenParametersNotification, object: nil)
        } else {
            NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        }
    }

    @objc private func displayConfigurationChanged() { repositionPapers() }

    private func repositionPapers() {
        let displays = NotesDisplayAdapter.available()
        let fallback = fallbackDisplayID
        for panel in editors.values {
            (panel.contentViewController as? NoteEditorController)?.reposition(panel, using: displays, fallbackID: fallback)
        }
    }

    private func showRows(_ workspace: NotesWorkspace, selected: UUID? = nil, filter: NotesWorkspace.Scope? = nil) {
        installFilters(workspace, selecting: filter ?? scope)
        view.window?.title = workspace.name
        reloadRows(selected: selected)
    }

    private func reloadRows(selected: UUID? = nil) {
        let previous = rows.indices.contains(table.selectedRow) ? rows[table.selectedRow].id : nil
        let wanted = selected ?? previous
        rows = notes.search(search.stringValue, in: scope)
        table.reloadData()
        if let index = rows.firstIndex(where: { $0.id == wanted }) ?? rows.indices.first {
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            table.scrollRowToVisible(index)
        }
        status.stringValue = rows.isEmpty ? localized("没有匹配的便签") : localized("%@ 张便签", rows.count.formatted())
        updateControls()
    }

    private var selectedEntry: NotesWorkspace.Entry? {
        rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil
    }

    private var scope: NotesWorkspace.Scope {
        if let group = selectedGroup { return .group(group) }
        return groups.selectedItem?.representedObject as? String == "trash" ? .trash : .all
    }

    private var selectedGroup: UUID? { groups.selectedItem?.representedObject as? UUID }

    private func installFilters(_ workspace: NotesWorkspace, selecting current: NotesWorkspace.Scope) {
        groups.removeAllItems()
        groups.addItem(withTitle: localized("全部便签"))
        for group in workspace.orderedGroups {
            let item = NSMenuItem(title: group.name, action: nil, keyEquivalent: "")
            item.representedObject = group.id
            groups.menu?.addItem(item)
        }
        let trash = NSMenuItem(title: localized("回收区"), action: nil, keyEquivalent: "")
        trash.representedObject = "trash"
        groups.menu?.addItem(trash)
        switch current {
        case .all: groups.selectItem(at: 0)
        case .group(let id):
            let index = groups.itemArray.firstIndex { $0.representedObject as? UUID == id } ?? 0
            groups.selectItem(at: index)
        case .trash: groups.selectItem(at: groups.numberOfItems - 1)
        }
    }

    @objc private func showManagement(_ sender: NSButton) {
        let menu = NSMenu()
        menu.addItem(command(localized("新建工作区…"), #selector(createWorkspace)))
        menu.addItem(command(localized("打开工作区…"), #selector(openWorkspace)))
        if notes.workspace != nil { menu.addItem(command(localized("备份工作区…"), #selector(backUpWorkspace))) }
        if lastBackup != nil { menu.addItem(command(localized("在访达中查看备份"), #selector(revealBackup))) }
        if notes.reference != nil {
            menu.addItem(command(localized("重新定位工作区…"), #selector(relocateWorkspace)))
            menu.addItem(command(localized("打开默认工作区"), #selector(openBuiltInWorkspace)))
        }
        if let workspace = notes.workspace {
            let opened = Set(session.openNotes)
            if workspace.entries.contains(where: { $0.metadata.open && !opened.contains($0.id) }) {
                menu.addItem(command(localized("打开已保存的便签窗口"), #selector(showRememberedPapers)))
            }
            menu.addItem(.separator())
            addManagementItems(to: menu, workspace: workspace)
        }
        activeMenu = menu
        defer { activeMenu = nil }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }

    private func addManagementItems(to menu: NSMenu, workspace: NotesWorkspace) {
        menu.addItem(command(localized("新建分组…"), #selector(addGroup)))
        if selectedGroup != nil {
            menu.addItem(command(localized("重命名分组…"), #selector(renameGroup)))
            menu.addItem(command(localized("移除分组…"), #selector(removeGroup)))
        }
        guard let selectedEntry else { return }
        menu.addItem(.separator())
        if selectedEntry.metadata.trashed {
            menu.addItem(command(localized("恢复便签"), #selector(openSelected)))
            return
        }
        menu.addItem(command(selectedEntry.metadata.pinned ? localized("取消置顶") : localized("置顶便签"), #selector(togglePin)))
        let paper = NSMenuItem(title: localized("纸色"), action: nil, keyEquivalent: "")
        let colors = NSMenu()
        for color in NotesWorkspace.Paper.allCases {
            let title = switch color {
            case .yellow: localized("暖黄")
            case .blue: localized("淡蓝")
            case .green: localized("浅绿")
            case .rose: localized("浅玫瑰")
            case .plain: localized("系统底色")
            }
            let choice = command(title, #selector(changePaper(_:)))
            choice.representedObject = color.rawValue
            choice.state = selectedEntry.metadata.paper == color ? .on : .off
            colors.addItem(choice)
        }
        paper.submenu = colors
        menu.addItem(paper)
        menu.addItem(command(localized("重命名便签…"), #selector(renameNote)))
        let move = NSMenuItem(title: localized("移动到"), action: nil, keyEquivalent: "")
        let destinations = NSMenu()
        destinations.addItem(command(localized("未分组"), #selector(moveNote(_:))))
        for group in workspace.orderedGroups where group.id != selectedEntry.metadata.group {
            let choice = command(group.name, #selector(moveNote(_:)))
            choice.representedObject = group.id
            destinations.addItem(choice)
        }
        move.submenu = destinations
        menu.addItem(move)
        menu.addItem(command(localized("移到回收区"), #selector(trashNote)))
    }

    private func command(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func createWorkspace() {
        guard let directory = chooseDirectory(localized("选择用于新建工作区的空文件夹"), label: localized("选取空文件夹"), allowNew: true),
              let name = prompt(localized("工作区名称"), current: directory.lastPathComponent) else { return }
        switchWorkspace(.create(directory, name: name))
    }

    @objc private func openWorkspace() {
        guard let directory = chooseDirectory(localized("选择已有便签工作区"), label: localized("打开")) else { return }
        switchWorkspace(.open(directory))
    }

    @objc private func relocateWorkspace() {
        guard let reference = notes.reference,
              let directory = chooseDirectory(localized("选择原工作区的新位置"), label: localized("重新定位")) else { return }
        switchWorkspace(.relocate(directory, expected: reference.id))
    }

    @objc private func openBuiltInWorkspace() { switchWorkspace(.builtIn) }

    @objc private func backUpWorkspace() {
        guard let directory = chooseDirectory(localized("选择备份存放位置"), label: localized("备份"), allowNew: true) else { return }
        preservingOpenEditors(localized("正在备份工作区…")) { [weak self] _ in
            guard let self else { return }
            let archive = try await self.notes.backup(to: directory)
            self.lastBackup = archive
            self.status.stringValue = localized("已保存工作区备份。")
        }
    }

    @objc private func revealBackup() {
        if let lastBackup { NSWorkspace.shared.activateFileViewerSelecting([lastBackup]) }
    }

    private func chooseDirectory(_ title: String, label: String, allowNew: Bool = false) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = allowNew
        panel.allowsMultipleSelection = false
        panel.message = title
        panel.prompt = label
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func switchWorkspace(_ choice: NotesHandler.WorkspaceChoice) {
        preservingOpenEditors(localized("正在切换工作区…")) { [weak self] oldPanels in
            guard let self else { return }
            let previousID = self.notes.workspace?.id
            let previousLocation = self.notes.reference?.directory.standardizedFileURL
            let workspace = try await self.notes.select(choice)
            if workspace.id != previousID || self.notes.reference?.directory.standardizedFileURL != previousLocation {
                for panel in oldPanels { panel.close() }
                self.lastFocusedEditor = nil
                self.lastBackup = nil
                self.search.stringValue = ""
                self.showRows(workspace, filter: .all)
            } else {
                self.showRows(workspace)
            }
        }
    }

    private func preservingOpenEditors(_ message: String, perform: @escaping @MainActor ([NSPanel]) async throws -> Void) {
        guard start(message) else { return }
        Task { [weak self] in
            guard let self else { return }
            let oldPanels = Array(self.editors.values)
            let oldEditors = oldPanels.compactMap { $0.contentViewController as? NoteEditorController }
            defer {
                for editor in oldEditors { editor.resumeEditing() }
                self.finish()
            }
            for editor in oldEditors {
                guard await editor.pauseEditingAndSave() else {
                    self.status.stringValue = localized("请先保存便签或另存为 Markdown。")
                    return
                }
            }
            do {
                try await perform(oldPanels)
            } catch {
                self.status.stringValue = self.notes.message(for: error)
            }
        }
    }

    @objc private func addGroup() {
        guard let name = prompt(localized("新建分组"), current: "") else { return }
        let id = UUID()
        edit(.addGroup(id: id, name: name), selecting: .group(id))
    }

    @objc private func renameGroup() {
        guard let id = selectedGroup, let group = notes.workspace?.orderedGroups.first(where: { $0.id == id }),
              let name = prompt(localized("重命名分组"), current: group.name) else { return }
        edit(.renameGroup(id: id, name: name))
    }

    @objc private func removeGroup() {
        guard let id = selectedGroup else { return }
        let alert = NSAlert()
        alert.messageText = localized("移除所选分组？")
        alert.informativeText = localized("其中的便签会移到未分组。")
        alert.addButton(withTitle: localized("取消"))
        alert.addButton(withTitle: localized("移除分组"))
        if alert.runModal() == .alertSecondButtonReturn { edit(.removeGroup(id), selecting: .all) }
    }

    @objc private func renameNote() {
        guard let selectedEntry, let title = prompt(localized("重命名便签"), current: selectedEntry.metadata.name) else { return }
        edit(.renameNote(id: selectedEntry.id, title: title))
    }

    @objc private func togglePin() {
        guard let selectedEntry else { return }
        edit(.setPinned(id: selectedEntry.id, pinned: !selectedEntry.metadata.pinned))
    }

    @objc private func changePaper(_ sender: NSMenuItem) {
        guard let selectedEntry, let raw = sender.representedObject as? String,
              let paper = NotesWorkspace.Paper(rawValue: raw) else { return }
        edit(.setPaper(id: selectedEntry.id, paper: paper))
    }

    @objc private func moveNote(_ sender: NSMenuItem) {
        guard let selectedEntry else { return }
        edit(.moveNote(id: selectedEntry.id, group: sender.representedObject as? UUID))
    }

    @objc private func trashNote() {
        guard let selectedEntry else { return }
        edit(.setTrashed(id: selectedEntry.id, trashed: true), closing: editors[selectedEntry.id])
    }

    private func edit(_ edit: NotesWorkspace.Edit, selecting filter: NotesWorkspace.Scope? = nil, closing panel: NSPanel? = nil,
                      onFailure: ((String) -> Void)? = nil) {
        guard start(localized("正在保存…")) else { return }
        Task { [weak self] in
            guard let self else { return }
            let editor = panel?.contentViewController as? NoteEditorController
            defer {
                editor?.resumeEditing()
                self.finish()
            }
            if let editor, !(await editor.pauseEditingAndSave()) {
                self.status.stringValue = localized("请先保存便签或另存为 Markdown。")
                return
            }
            do {
                let workspace = try await self.notes.edit(edit)
                panel?.close()
                for entry in workspace.entries {
                    if let editorPanel = self.editors[entry.id],
                       let controller = editorPanel.contentViewController as? NoteEditorController {
                        controller.applyMetadata(entry.metadata, to: editorPanel)
                    }
                }
                self.installFilters(workspace, selecting: filter ?? self.scope)
                self.reloadRows()
            } catch {
                let message = self.notes.message(for: error)
                self.status.stringValue = message
                onFailure?(message)
            }
        }
    }

    private func prompt(_ message: String, current: String) -> String? {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: localized("保存"))
        alert.addButton(withTitle: localized("取消"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 235, height: 24))
        field.stringValue = current
        field.setAccessibilityLabel(localized("名称"))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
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
        add.isEnabled = !loading && notes.workspace != nil && scope != .trash
        manage.isEnabled = !loading
        openButton.isEnabled = !loading && rows.indices.contains(table.selectedRow)
        openButton.title = scope == .trash ? localized("恢复") : localized("打开")
    }
}
#endif
