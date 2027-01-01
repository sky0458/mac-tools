#if os(macOS)
import AppKit
import MacToolsCore

@MainActor
final class MenuBarListController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private static let rowDragType = NSPasteboard.PasteboardType("io.github.sky0458.mactools.menubar-item")
    private let handler = MenuBarInventoryHandler()
    private let search = NSSearchField()
    private let table = NSTableView()
    private let feedback = NSTextField(labelWithString: localized("正在读取…"))
    private let actionFeedback = NSTextField(wrappingLabelWithString: "")
    private lazy var authorization = NSButton(title: localized("打开辅助功能设置…"), target: self,
                                              action: #selector(openPrivacySettings))
    private let destination = NSPopUpButton()
    private let shelving: MenuBarShelvingHandler
    private let sections: MenuBarSectionsHandler
    private var rows: [MenuBarTextItem] = []
    private var loading = false
    private var reloadRequested = false
    private var opening = false

    init(shelving: MenuBarShelvingHandler, sections: MenuBarSectionsHandler) {
        self.shelving = shelving
        self.sections = sections
        super.init(nibName: nil, bundle: nil)
        sections.onLayoutChanged = { [weak self] in
            guard let self, isViewLoaded, view.window?.isVisible == true else { return }
            reload()
        }
    }
    required init?(coder: NSCoder) { return nil }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 390))
        search.placeholderString = localized("搜索应用或菜单栏项目")
        search.setAccessibilityLabel(localized("搜索菜单栏项目"))
        search.delegate = self
        feedback.textColor = .secondaryLabelColor
        feedback.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        let refresh = NSButton(title: localized("刷新"), target: self, action: #selector(reload))
        let open = NSButton(title: localized("打开"), target: self, action: #selector(openSelectedItem))
        open.keyEquivalent = "\r"
        open.setAccessibilityLabel(localized("打开选中的菜单栏项目"))
        let earlier = NSButton(title: localized("前移"), target: self, action: #selector(moveEarlier))
        let later = NSButton(title: localized("后移"), target: self, action: #selector(moveLater))
        earlier.setAccessibilityLabel(localized("在当前区前移选中项目"))
        later.setAccessibilityLabel(localized("在当前区后移选中项目"))
        let tools = NSStackView(views: sections.usesNativeLayout
                                ? [search, refresh, open, authorization] : [search, refresh, open, earlier, later])
        tools.spacing = 10
        tools.orientation = .horizontal

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("entry"))
        table.addTableColumn(column)
        table.headerView = nil
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 46
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openSelectedItem)
        table.setAccessibilityLabel(localized("菜单栏候选列表"))
        if !sections.usesNativeLayout {
            table.setDraggingSourceOperationMask(.move, forLocal: true)
            table.registerForDraggedTypes([Self.rowDragType])
        }

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder

        let actions = NSStackView(views: [
            NSButton(title: localized("准备收纳选中项…"), target: self, action: #selector(prepareShelving)),
            NSButton(title: localized("确认收纳"), target: self, action: #selector(confirmShelving)),
            NSButton(title: localized("恢复显示"), target: self, action: #selector(restoreShelving)),
            NSButton(title: localized("撤销移动"), target: self, action: #selector(undoMove)),
        ])
        actions.orientation = .horizontal
        actions.spacing = 10
        destination.addItems(withTitles: MenuBarSectionsHandler.Destination.allCases.map(\.name))
        destination.selectItem(at: MenuBarSectionsHandler.Destination.hidden.rawValue)
        destination.setAccessibilityLabel(localized("菜单栏项目移动目标"))
        let move = ItemMoveButton(title: localized("移动"), target: self, action: #selector(moveSelectedItem))
        move.toolTip = localized("可选择一行后点击或按键盘，也可把项目拖到此处。")
        move.registerForDraggedTypes([Self.rowDragType])
        move.acceptsDrop = { [weak self] sender in self?.draggedItem(from: sender) != nil }
        move.submitDrop = { [weak self] sender in
            guard let self, let item = draggedItem(from: sender) else { return false }
            moveItem(item)
            return true
        }
        let configure: [NSView] = [
            NSButton(title: localized("配置三区…"), target: self, action: #selector(prepareSections)),
            NSButton(title: localized("确认三区"), target: self, action: #selector(confirmSections)),
            NSButton(title: localized("展开全部以拖拽"), target: self, action: #selector(showForDragging)),
        ]
        let sectionActions = NSStackView(views: sections.usesNativeLayout
            ? configure + [NSButton(title: localized("恢复显示"), target: self, action: #selector(restoreShelving))]
            : configure + [destination, move])
        sectionActions.orientation = .horizontal
        sectionActions.spacing = 10
        actionFeedback.textColor = .secondaryLabelColor
        let content = NSStackView(views: sections.usesNativeLayout
            ? [tools, scroll, feedback, sectionActions, actionFeedback]
            : [tools, scroll, feedback, actions, sectionActions, actionFeedback])
        content.orientation = .vertical
        content.spacing = 12
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            content.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
        ])
    }

    func showInventory() {
        view.window?.makeFirstResponder(search)
        reload()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard let window = view.window else { return }
        sections.setInventoryKey(window.isKeyWindow)
        NotificationCenter.default.addObserver(self, selector: #selector(keyStateChanged),
                                               name: NSWindow.didBecomeKeyNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(keyStateChanged),
                                               name: NSWindow.didResignKeyNotification, object: window)
    }

    override func viewWillDisappear() {
        NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        sections.setInventoryKey(false)
        super.viewWillDisappear()
    }

    @objc private func keyStateChanged(_ notification: Notification) {
        sections.setInventoryKey(notification.name == NSWindow.didBecomeKeyNotification)
    }

    func showFeedback(_ text: String) {
        actionFeedback.stringValue = text
    }

    @objc private func reload() {
        if loading {
            reloadRequested = true
            return
        }
        loading = true
        feedback.stringValue = localized("正在读取…")
        let trace = PerformanceTrace.begin("Menu Bar Inventory")
        Task { [weak self] in
            defer { PerformanceTrace.end("Menu Bar Inventory", trace) }
            guard let self else { return }
            await handler.reload(knownItems: sections.inventoryWhileRestricted)
            loading = false
            updateResults()
            if reloadRequested {
                reloadRequested = false
                reload()
            }
        }
    }

    @objc private func openPrivacySettings() {
        if !handler.openPrivacySettings() {
            showFeedback(localized("无法打开系统设置。可手动前往「隐私与安全性 → 辅助功能」。"))
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        updateResults()
    }

    @objc private func openSelectedItem() {
        guard !opening else { return }
        guard rows.indices.contains(table.selectedRow) else {
            showFeedback(localized("先选择要打开的菜单栏项目。"))
            return
        }
        let selected = rows[table.selectedRow]
        opening = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.opening = false }
            showFeedback(await handler.open(selected))
        }
    }

    @objc private func prepareShelving() {
        guard !sections.hasDividers else {
            actionFeedback.stringValue = localized("先恢复三区，再使用单项收纳。")
            return
        }
        guard rows.indices.contains(table.selectedRow) else {
            actionFeedback.stringValue = localized("先选择要收纳的第三方菜单栏项目。")
            return
        }
        actionFeedback.stringValue = shelving.prepare(rows[table.selectedRow])
    }

    @objc private func confirmShelving() {
        Task { [weak self] in
            guard let self else { return }
            actionFeedback.stringValue = await shelving.shelve()
            reload()
        }
    }

    @objc private func restoreShelving() {
        if sections.hasDividers {
            sections.restore()
            actionFeedback.stringValue = localized("已移除两个分隔线并恢复显示。")
            reload()
            return
        }
        Task { [weak self] in
            guard let self else { return }
            actionFeedback.stringValue = await shelving.restoreChecked()
            reload()
        }
    }

    @objc private func prepareSections() {
        shelving.restore()
        showFeedback(sections.prepare().text)
    }

    @objc private func confirmSections() {
        Task { [weak self] in
            guard let self else { return }
            showFeedback(await sections.confirm().text)
            reload()
        }
    }

    @objc private func showForDragging() {
        Task { [weak self] in
            guard let self else { return }
            showFeedback(await sections.showForDragging().text)
            reload()
        }
    }

    @objc private func moveSelectedItem() {
        guard rows.indices.contains(table.selectedRow) else {
            showFeedback(localized("先选择要移动的项目。"))
            return
        }
        moveItem(rows[table.selectedRow])
    }

    private func moveItem(_ selection: MenuBarTextItem) {
        guard let section = MenuBarSectionsHandler.Destination(rawValue: destination.indexOfSelectedItem) else { return }
        Task { [weak self] in
            guard let self else { return }
            showFeedback(await sections.move(selection, to: section).text)
            reload()
        }
    }

    @objc private func moveEarlier() { reorderSelected(.before) }
    @objc private func moveLater() { reorderSelected(.after) }

    @objc private func undoMove() {
        Task { [weak self] in
            guard let self else { return }
            showFeedback(await sections.undoLastMove().text)
            reload()
        }
    }

    private func reorderSelected(_ edge: MenuBarRelocation.Edge) {
        guard rows.indices.contains(table.selectedRow) else {
            showFeedback(localized("先选择要调整顺序的项目。"))
            return
        }
        let selection = rows[table.selectedRow]
        Task { [weak self] in
            guard let self else { return }
            showFeedback(await sections.reorder(selection, direction: edge).text)
            reload()
        }
    }

    private func dropTarget(at row: Int) -> (selection: MenuBarTextItem, edge: MenuBarRelocation.Edge)? {
        if rows.indices.contains(row) { return (rows[row], .before) }
        if row == rows.count, let last = rows.last { return (last, .after) }
        return nil
    }

    func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        guard let item = draggedItem(from: info), let target = dropTarget(at: row),
              sections.canReorder(item, beside: target.selection) else { return [] }
        tableView.setDropRow(row, dropOperation: .above)
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        guard let item = draggedItem(from: info), let target = dropTarget(at: row),
              sections.canReorder(item, beside: target.selection) else { return false }
        Task { [weak self] in
            guard let self else { return }
            showFeedback(await sections.reorder(item, beside: target.selection, edge: target.edge).text)
            reload()
        }
        return true
    }

    private func draggedItem(from sender: any NSDraggingInfo) -> MenuBarTextItem? {
        guard (sender.draggingSource as? NSTableView) === table,
              let rowID = sender.draggingPasteboard.string(forType: Self.rowDragType).flatMap(UInt32.init)
        else { return nil }
        return rows.first { $0.id == rowID }
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        guard !sections.usesNativeLayout, rows.indices.contains(row), !rows[row].isKnownLocked else { return nil }
        let item = NSPasteboardItem()
        item.setString(String(rows[row].id), forType: Self.rowDragType)
        return item
    }

    private func updateResults() {
        let selected = rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil
        rows = sections.orderedItems(handler.items(matching: search.stringValue))
        table.reloadData()
        if let selected, let row = rows.firstIndex(where: { selected.matchesVisibleActivation($0) }) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        if loading { return }
        authorization.isHidden = !handler.needsAuthorization
        if handler.needsAuthorization {
            feedback.stringValue = localized("授予辅助功能权限后，点刷新读取菜单栏项目。")
        } else if !handler.available {
            feedback.stringValue = localized("无法读取窗口元数据，可稍后刷新。")
        } else if rows.isEmpty {
            feedback.stringValue = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? localized("请先显示系统菜单栏，再刷新项目。") : localized("没有匹配的菜单栏项目。")
        } else {
            feedback.stringValue = localized("%@ 个菜单栏项目", rows.count.formatted())
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = rows[row]
        let cell = NSTableCellView()
        let name = item.name
        let title = NSTextField(labelWithString: item.isKnownLocked || name == "未知状态项" ? localized(name) : name)
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        let application = item.applicationName
        var details = [application == "未知应用" ? localized(application) : application]
        if let section = sections.section(of: item) { details.append(section.name) }
        if item.isKnownLocked { details.append(localized("系统锁定")) }
        let detail = NSTextField(labelWithString: details.joined(separator: " · "))
        detail.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        let text = NSStackView(views: [title, detail])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(text)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -10),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}

@MainActor
private final class ItemMoveButton: NSButton {
    var acceptsDrop: ((any NSDraggingInfo) -> Bool)?
    var submitDrop: ((any NSDraggingInfo) -> Bool)?

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        acceptsDrop?(sender) == true ? .move : []
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        acceptsDrop?(sender) == true
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        submitDrop?(sender) == true
    }
}
#endif
