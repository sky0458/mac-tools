#if os(macOS)
import AppKit
import MacToolsCore

@MainActor
final class LauncherPanelController: NSViewController, NSWindowDelegate, NSSearchFieldDelegate,
    NSTableViewDelegate, NSTableViewDataSource
{
    private let handler: LauncherHandler
    private let search = NSSearchField()
    private let groupPicker = NSPopUpButton()
    private let layoutPicker = NSSegmentedControl()
    private let table = NSTableView()
    private let resultsView = NSView()
    private let listResults = NSScrollView()
    private let footer = NSTextField(labelWithString: "")
    private var gridResults: LauncherGridView?
    private var icons: LauncherIconLoader?
    private var rows: [LauncherSearchResult] = []
    private var showingResults = false
    private var usingGrid = false
    private var opening: Task<Void, Never>?
    private var openingID: UUID?
    private var confirmingSystemAction = false
    private var appliedPosition: LauncherPanelOptions.Position?

    init(handler: LauncherHandler) {
        self.handler = handler
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { return nil }

    override func loadView() {
        let background = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 490, height: 274))
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .followsWindowActiveState
        view = background

        search.controlSize = .large
        search.font = .systemFont(ofSize: 16)
        search.placeholderString = localized("搜索项目")
        search.maximumRecents = 0
        search.delegate = self
        search.setAccessibilityLabel(localized("搜索启动器项目"))
        groupPicker.target = self
        groupPicker.action = #selector(changeGroup)
        groupPicker.setAccessibilityLabel(localized("按分组筛选"))
        groupPicker.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        layoutPicker.segmentCount = 2
        layoutPicker.trackingMode = .selectOne
        layoutPicker.segmentStyle = .rounded
        layoutPicker.target = self
        layoutPicker.action = #selector(changeLayout)
        layoutPicker.setAccessibilityLabel(localized("结果布局"))
        for (index, symbol, title) in [(0, "square.grid.2x2", localized("网格")), (1, "list.bullet", localized("列表"))] {
            layoutPicker.setImage(NSImage(systemSymbolName: symbol, accessibilityDescription: title), forSegment: index)
            layoutPicker.setToolTip(title, forSegment: index)
            layoutPicker.setWidth(27, forSegment: index)
        }
        let tools = NSStackView(views: [search, groupPicker, layoutPicker])
        tools.orientation = .horizontal
        tools.spacing = 8

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("launcher-item"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.style = .inset
        table.rowHeight = 43
        table.backgroundColor = .clear
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.doubleAction = #selector(openClicked)
        table.setAccessibilityLabel(localized("启动器搜索结果"))
        table.registerForDraggedTypes([.fileURL, .URL])

        listResults.documentView = table
        listResults.drawsBackground = false
        listResults.hasVerticalScroller = true
        listResults.autohidesScrollers = true
        addResultsView(listResults)

        let divider = NSBox()
        divider.boxType = .separator
        footer.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        footer.textColor = .secondaryLabelColor
        footer.lineBreakMode = .byTruncatingTail

        for subview in [tools, divider, resultsView, footer] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            tools.topAnchor.constraint(equalTo: background.topAnchor, constant: 18),
            tools.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 16),
            tools.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -16),
            groupPicker.widthAnchor.constraint(lessThanOrEqualToConstant: 145),
            divider.topAnchor.constraint(equalTo: tools.bottomAnchor, constant: 12),
            divider.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 16),
            divider.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -16),
            resultsView.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 5),
            resultsView.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 7),
            resultsView.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -7),
            footer.topAnchor.constraint(equalTo: resultsView.bottomAnchor, constant: 5),
            footer.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 17),
            footer.trailingAnchor.constraint(lessThanOrEqualTo: background.trailingAnchor, constant: -17),
            footer.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -12),
        ])
        handler.onCatalogChange = { [weak self] in self?.updateGroups() }
        handler.onSearchIndexChange = { [weak self] in self?.reloadResults() }
    }

    func makePanel() -> NSPanel {
        let panel = LauncherPanel(
            contentRect: NSRect(x: 0, y: 0, width: 490, height: 274),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        panel.title = localized("启动器")
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = panelOptions.hidesOnFocusLoss
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentViewController = self
        panel.delegate = self
        panel.open = { [weak self] row in self?.open(row: row) }
        panel.onHide = { [weak self] in self?.releaseResults() }
        return panel
    }

    func focus(in panel: NSPanel) {
        _ = view
        search.stringValue = ""
        showingResults = true
        if icons == nil { icons = LauncherIconLoader() }
        let pointer = NSEvent.mouseLocation
        let display = NSScreen.screens.first { $0.frame.contains(pointer) }
        appliedPosition = nil
        applyPanelOptions(to: panel, on: display)
        handler.setSearchVisible(true)
        handler.loadIfNeeded()
        updateGroups()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(search)
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !confirmingSystemAction, panelOptions.hidesOnFocusLoss else { return }
        view.window?.orderOut(nil)
    }

    func controlTextDidChange(_ notification: Notification) {
        let trace = PerformanceTrace.begin("Launcher Query")
        defer { PerformanceTrace.end("Launcher Query", trace) }
        reloadResults(keepingSelection: false)
    }

    @objc private func changeGroup() { reloadResults(keepingSelection: false) }

    @objc private func changeLayout() {
        handler.edit(.setLayout(layoutPicker.selectedSegment == 0 ? .grid : .list))
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        let step = usingGrid ? LauncherGridView.columns : 1
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            changeSelection(by: step)
            return true
        case #selector(NSResponder.moveUp(_:)):
            changeSelection(by: -step)
            return true
        case #selector(NSResponder.moveLeft(_:)) where usingGrid && search.stringValue.isEmpty:
            changeSelection(by: -1)
            return true
        case #selector(NSResponder.moveRight(_:)) where usingGrid && search.stringValue.isEmpty:
            changeSelection(by: 1)
            return true
        default:
            return false
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        let cell = tableView.makeView(withIdentifier: LauncherResultCell.reuseIdentifier, owner: self)
            as? LauncherResultCell ?? LauncherResultCell(frame: .zero)
        cell.show(rows[row], using: icons)
        return cell
    }

    func tableView(
        _ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
        proposedDropOperation operation: NSTableView.DropOperation
    ) -> NSDragOperation {
        guard acceptsDrop(info.draggingPasteboard) else { return [] }
        tableView.setDropRow(-1, dropOperation: .on)
        return .copy
    }

    func tableView(
        _ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation
    ) -> Bool {
        addDrop(info.draggingPasteboard)
    }

    private var dropGroup: String? {
        let saved = handler.library?.groups ?? []
        let selected = groupPicker.selectedItem?.representedObject as? String
        if let selected, !saved.contains(where: { $0.id == selected }) { return nil }
        return selected ?? saved.first?.id
    }

    private var selectedRow: Int { usingGrid ? gridResults?.selectedRow ?? -1 : table.selectedRow }
    private var panelOptions: LauncherPanelOptions { handler.library?.panelOptions ?? LauncherPanelOptions() }

    private func applyPanelOptions(to panel: NSPanel, on display: NSScreen? = nil) {
        let options = panelOptions
        panel.hidesOnDeactivate = options.hidesOnFocusLoss
        guard appliedPosition != options.position, let bounds = (display ?? panel.screen ?? NSScreen.main)?.visibleFrame
        else { return }
        panel.setFrameOrigin(options.position.origin(for: panel.frame.size, in: bounds))
        appliedPosition = options.position
    }

    private func acceptsDrop(_ pasteboard: NSPasteboard) -> Bool {
        dropGroup != nil && !handler.working && pasteboard.availableType(from: [.fileURL, .URL]) != nil
    }

    private func addDrop(_ pasteboard: NSPasteboard) -> Bool {
        guard let group = dropGroup else { return false }
        let objects = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) ?? []
        return handler.addTargets(objects.compactMap { $0 as? URL }, group: group)
    }

    private func addResultsView(_ content: NSView) {
        content.translatesAutoresizingMaskIntoConstraints = false
        resultsView.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: resultsView.topAnchor),
            content.leadingAnchor.constraint(equalTo: resultsView.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: resultsView.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: resultsView.bottomAnchor),
        ])
    }

    private func updateLayout() {
        let showGrid = (handler.library?.layout ?? .grid) == .grid
        layoutPicker.isEnabled = handler.library != nil && !handler.working
        layoutPicker.selectedSegment = showGrid ? 0 : 1
        if showGrid, gridResults == nil {
            let grid = LauncherGridView(frame: .zero)
            grid.icons = icons
            grid.open = { [weak self] row in self?.open(row: row) }
            grid.acceptsDrop = { [weak self] pasteboard in self?.acceptsDrop(pasteboard) ?? false }
            grid.drop = { [weak self] pasteboard in self?.addDrop(pasteboard) ?? false }
            addResultsView(grid)
            gridResults = grid
        }
        if !showGrid { releaseGrid() }
        usingGrid = showGrid
        listResults.isHidden = showGrid
    }

    private func releaseGrid() {
        gridResults?.removeFromSuperview()
        gridResults = nil
    }

    private func releaseResults() {
        guard showingResults else { return }
        showingResults = false
        opening?.cancel()
        opening = nil
        openingID = nil
        handler.setSearchVisible(false)
        icons?.stop()
        icons = nil
        rows.removeAll()
        table.reloadData()
        releaseGrid()
        usingGrid = false
    }

    private func reloadResults(keepingSelection: Bool = true) {
        guard showingResults else { return }
        let row = selectedRow
        let selection = keepingSelection && rows.indices.contains(row) ? rows[row].id : nil
        updateLayout()
        rows = handler.search(search.stringValue, group: groupPicker.selectedItem?.representedObject as? String)
        if usingGrid {
            gridResults?.show(rows)
        } else {
            table.reloadData()
        }
        if rows.isEmpty {
            table.deselectAll(nil)
            let loading = handler.working || handler.indexing
            footer.stringValue = handler.problem ?? handler.notice ?? (loading ? localized("正在准备搜索…") : localized("没有匹配的项目。"))
        } else {
            select(rows.firstIndex { $0.id == selection } ?? 0)
            let arrows = usingGrid && search.stringValue.isEmpty ? "← ↑ ↓ →" : "↑ ↓"
            footer.stringValue = handler.problem ?? handler.notice
                ?? localized("%@ 选择     ↩ 打开     ⌘1–9 快速打开     Esc 关闭", arrows)
        }
    }

    private func updateGroups() {
        guard showingResults else { return }
        if let panel = view.window as? NSPanel { applyPanelOptions(to: panel) }
        let selected = groupPicker.selectedItem?.representedObject as? String
        groupPicker.removeAllItems()
        groupPicker.addItem(withTitle: localized("全部分组"))
        for group in handler.searchGroups {
            let item = NSMenuItem(title: group.name, action: nil, keyEquivalent: "")
            item.representedObject = group.id
            groupPicker.menu?.addItem(item)
        }
        let index = groupPicker.itemArray.firstIndex { $0.representedObject as? String == selected } ?? 0
        groupPicker.selectItem(at: index)
        reloadResults()
    }

    private func changeSelection(by offset: Int) {
        guard !rows.isEmpty else { return }
        let row = min(rows.count - 1, max(0, selectedRow + offset))
        select(row)
    }

    private func select(_ row: Int) {
        if usingGrid {
            gridResults?.select(row)
        } else {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }
    }

    @objc private func openClicked() { open(row: table.clickedRow) }

    private func open(row: Int?) {
        let selected = row ?? selectedRow
        guard rows.indices.contains(selected) else { return }
        open(rows[selected].item)
    }

    func open(_ item: LauncherItem) {
        guard opening == nil, !confirmingSystemAction else { return }
        let confirmed: Bool
        if case .system(let action, let reviewed) = item.target, reviewed && action.requiresConfirmation {
            confirmed = confirm(action)
            guard confirmed else { return }
        } else {
            confirmed = false
        }
        let request = UUID()
        openingID = request
        opening = Task { [weak self, handler] in
            let result = await handler.open(item, systemConfirmed: confirmed)
            guard let self, self.openingID == request else { return }
            self.opening = nil
            self.openingID = nil
            guard !Task.isCancelled else { return }
            self.show(result, for: item)
        }
    }

    func show(_ result: LauncherHandler.OpenResult, for item: LauncherItem) {
        switch result {
        case .opened:
            if panelOptions.closesAfterOpen {
                view.window?.orderOut(nil)
            } else {
                footer.stringValue = localized("已打开「%@」。", item.name)
            }
        case .unavailable:
            footer.stringValue = localized("无法打开「%@」。", item.name)
        case .scriptNeedsReview:
            footer.stringValue = localized("请先在启动器设置中核验脚本。")
        case .actionNeedsReview:
            footer.stringValue = localized("请先在启动器设置中核验系统操作。")
        case .confirmationRequired:
            footer.stringValue = localized("需要确认才能执行此系统操作。")
        case .automationUnavailable:
            footer.stringValue = localized("系统操作未完成，请检查自动化权限。")
        }
    }

    private func confirm(_ action: LauncherSystemAction) -> Bool {
        confirmingSystemAction = true
        defer { confirmingSystemAction = false }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "\(action.title)？"
        alert.addButton(withTitle: localized("取消"))
        alert.addButton(withTitle: action.title)
        return alert.runModal() == .alertSecondButtonReturn
    }
}

@MainActor
private final class LauncherPanel: NSPanel {
    var open: ((Int?) -> Void)?
    var onHide: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        onHide?()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, (firstResponder as? NSTextView)?.hasMarkedText() != true {
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if modifiers == .command, let characters = event.charactersIgnoringModifiers,
               let digit = Int(characters), (1...9).contains(digit) {
                open?(digit - 1)
                return
            }
            if modifiers.isEmpty {
                switch event.keyCode {
                case 36, 76: open?(nil); return
                case 53: orderOut(nil); return
                default: break
                }
            }
        }
        super.sendEvent(event)
    }
}

@MainActor
private final class LauncherResultCell: NSTableCellView {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("launcher-result")
    private let icon = LauncherIconView()
    private let title = NSTextField(labelWithString: "")
    private let alias = NSTextField(labelWithString: "")
    private let pin = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.reuseIdentifier
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        icon.contentTintColor = .secondaryLabelColor
        textField = title
        imageView = icon
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        alias.font = .systemFont(ofSize: 11)
        alias.textColor = .secondaryLabelColor
        alias.lineBreakMode = .byTruncatingMiddle
        alias.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pin.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
        pin.contentTintColor = .secondaryLabelColor
        pin.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: localized("已置顶"))
        let heading = NSStackView(views: [title, pin])
        heading.alignment = .centerY
        heading.spacing = 4
        let labels = NSStackView(views: [heading, alias])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        let content = NSStackView(views: [icon, labels])
        content.alignment = .centerY
        content.spacing = 10
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 30),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -9),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { return nil }

    func show(_ result: LauncherSearchResult, using icons: LauncherIconLoader?) {
        let appearance = LauncherResultAppearance(result)
        title.stringValue = result.item.name
        alias.stringValue = appearance.details
        icon.show(result, placeholder: appearance.symbol, using: icons)
        pin.isHidden = !result.item.isPinned
    }
}

@MainActor
struct LauncherResultAppearance {
    let symbol: String
    let details: String
    let compactDetails: String

    init(_ result: LauncherSearchResult) {
        let item = result.item
        let kind: String
        let source: String?
        switch item.target {
        case .folder(let reference):
            (kind, symbol, source) = (localized("文件夹"), "folder", reference.location.path)
        case .file(let reference):
            (kind, symbol, source) = (localized("文件"), "doc", reference.location.path)
        case .website(let address):
            (kind, symbol, source) = (localized("网址"), "globe", address.absoluteString)
        case .script(let script):
            (kind, symbol, source) = (localized("脚本"), "terminal", script.reference.location.path)
        case .system(let action, _):
            (kind, symbol, source) = (localized("系统操作"), "gearshape", action.title)
        case .needsLocation(_, let original):
            (kind, symbol, source) = (localized("待定位"), "questionmark.folder", original)
        case .application(let identifier, let location):
            kind = localized("应用")
            source = location?.path ?? item.aliases.first ?? identifier
            symbol = switch item.id {
            case "com.apple.finder": "folder"
            case "com.apple.systempreferences": "gearshape"
            case "com.apple.calculator": "plusminus"
            default: "app"
            }
        }
        var labels = [result.groupName, kind]
        if let source, source != item.name { labels.append(source) }
        details = labels.joined(separator: " · ")
        if let source, source != item.name {
            let compactSource = source.split(separator: "/").suffix(2).joined(separator: "/")
            compactDetails = [result.groupName, compactSource].joined(separator: " · ")
        } else {
            compactDetails = labels.joined(separator: " · ")
        }
    }
}
#endif
