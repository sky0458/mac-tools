#if os(macOS)
import AppKit
import MacToolsCore

@MainActor
final class MenuBarListController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let handler = MenuBarInventoryHandler()
    private let search = NSSearchField()
    private let table = NSTableView()
    private let feedback = NSTextField(labelWithString: "正在读取…")
    private var rows: [MenuBarTextItem] = []
    private var loading = false

    init() { super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { return nil }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 390))
        search.placeholderString = "搜索应用或菜单栏项目"
        search.setAccessibilityLabel("搜索菜单栏项目")
        search.delegate = self
        feedback.textColor = .secondaryLabelColor
        feedback.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        let refresh = NSButton(title: "刷新", target: self, action: #selector(reload))
        let tools = NSStackView(views: [search, refresh])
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
        table.setAccessibilityLabel("菜单栏候选列表")

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder

        let content = NSStackView(views: [tools, scroll, feedback])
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

    @objc private func reload() {
        guard !loading else { return }
        loading = true
        feedback.stringValue = "正在读取…"
        Task { [weak self] in
            guard let self else { return }
            await handler.reload()
            loading = false
            updateResults()
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        updateResults()
    }

    private func updateResults() {
        rows = handler.items(matching: search.stringValue)
        table.reloadData()
        if loading { return }
        if !handler.available {
            feedback.stringValue = "无法读取窗口元数据，可稍后刷新。"
        } else if rows.isEmpty {
            feedback.stringValue = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "没有找到可见候选项。" : "没有匹配的菜单栏项目。"
        } else {
            feedback.stringValue = "可见候选 \(rows.count) 项。此列表可能省略部分项目。"
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = rows[row]
        let cell = NSTableCellView()
        let title = NSTextField(labelWithString: item.name)
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        let detail = NSTextField(labelWithString: "\(item.applicationName) · \(item.isKnownLocked ? "系统锁定" : "移动能力未核验")")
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
#endif
