#if os(macOS)
import AppKit
import MacToolsCore

@MainActor
final class LauncherGridView: NSScrollView, NSCollectionViewDataSource, NSCollectionViewDelegate {
    static let columns = 4
    private static let cardIdentifier = NSUserInterfaceItemIdentifier("launcher-grid-item")
    private let flow = NSCollectionViewFlowLayout()
    private let collection = LauncherCollectionView()
    private var rows: [LauncherSearchResult] = []
    var icons: LauncherIconLoader?

    var acceptsDrop: ((NSPasteboard) -> Bool)?
    var drop: ((NSPasteboard) -> Bool)?
    var open: ((Int) -> Void)? {
        get { collection.open }
        set { collection.open = newValue }
    }
    var selectedRow: Int { collection.selectionIndexPaths.first?.item ?? -1 }

    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        flow.itemSize = NSSize(width: 108, height: 73)
        flow.minimumInteritemSpacing = 6
        flow.minimumLineSpacing = 8
        flow.sectionInset = NSEdgeInsets(top: 7, left: 8, bottom: 7, right: 8)
        collection.collectionViewLayout = flow
        collection.autoresizingMask = [.width]
        collection.backgroundColors = [.clear]
        collection.isSelectable = true
        collection.dataSource = self
        collection.delegate = self
        collection.setAccessibilityLabel(localized("启动器网格"))
        collection.register(LauncherGridItem.self, forItemWithIdentifier: Self.cardIdentifier)
        collection.registerForDraggedTypes([.fileURL, .URL])
        documentView = collection
    }

    required init?(coder: NSCoder) { return nil }

    override func layout() {
        super.layout()
        let spacing = CGFloat(Self.columns - 1) * flow.minimumInteritemSpacing
        let available = contentView.bounds.width - flow.sectionInset.left - flow.sectionInset.right - spacing
        let width = floor(available / CGFloat(Self.columns))
        if width > 0, width != flow.itemSize.width {
            flow.itemSize = NSSize(width: width, height: flow.itemSize.height)
        }
    }

    func show(_ results: [LauncherSearchResult]) {
        collection.deselectAll(nil)
        rows = results
        collection.reloadData()
    }

    func select(_ row: Int) {
        guard rows.indices.contains(row) else { return }
        let selection: Set<IndexPath> = [IndexPath(item: row, section: 0)]
        collection.selectionIndexPaths = selection
        if contentView.bounds.width > 0, contentView.bounds.height > 0 {
            collection.scrollToItems(at: selection, scrollPosition: .nearestVerticalEdge)
        }
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        rows.count
    }

    func collectionView(
        _ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath
    ) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: Self.cardIdentifier, for: indexPath)
        (item as? LauncherGridItem)?.show(rows[indexPath.item], using: icons)
        return item
    }

    func collectionView(
        _ collectionView: NSCollectionView, validateDrop info: any NSDraggingInfo,
        proposedIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
        dropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>
    ) -> NSDragOperation {
        acceptsDrop?(info.draggingPasteboard) == true ? .copy : []
    }

    func collectionView(
        _ collectionView: NSCollectionView, acceptDrop info: any NSDraggingInfo, indexPath: IndexPath,
        dropOperation: NSCollectionView.DropOperation
    ) -> Bool {
        drop?(info.draggingPasteboard) == true
    }
}

@MainActor
private final class LauncherCollectionView: NSCollectionView {
    var open: ((Int) -> Void)?

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2, let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)) {
            open?(path.item)
        }
    }
}

@MainActor
private final class LauncherGridItem: NSCollectionViewItem {
    private let card = NSBox()
    private let icon = LauncherIconView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let details = NSTextField(labelWithString: "")
    private let pin = NSImageView()

    override var isSelected: Bool { didSet { updateColors() } }

    override func loadView() {
        card.boxType = .custom
        card.borderType = .noBorder
        card.cornerRadius = 8
        card.contentViewMargins = .zero
        view = card

        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        nameLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        details.font = .systemFont(ofSize: 10)
        for label in [nameLabel, details] {
            label.alignment = .center
            label.lineBreakMode = .byTruncatingMiddle
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        let labels = NSStackView(views: [icon, nameLabel, details])
        labels.orientation = .vertical
        labels.alignment = .centerX
        labels.spacing = 3
        labels.translatesAutoresizingMaskIntoConstraints = false
        pin.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .medium)
        pin.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)
        pin.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(labels)
        card.addSubview(pin)
        NSLayoutConstraint.activate([
            icon.heightAnchor.constraint(equalToConstant: 24),
            labels.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            labels.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 6),
            labels.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -6),
            nameLabel.widthAnchor.constraint(lessThanOrEqualTo: labels.widthAnchor),
            details.widthAnchor.constraint(lessThanOrEqualTo: labels.widthAnchor),
            pin.topAnchor.constraint(equalTo: card.topAnchor, constant: 6),
            pin.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -6),
        ])
        updateColors()
    }

    func show(_ result: LauncherSearchResult, using icons: LauncherIconLoader?) {
        _ = view
        let appearance = LauncherResultAppearance(result)
        nameLabel.stringValue = result.item.name
        details.stringValue = appearance.compactDetails
        icon.show(result, placeholder: appearance.symbol, using: icons)
        card.toolTip = appearance.details
        pin.isHidden = !result.item.isPinned
        let pinnedText = result.item.isPinned ? localized("，已置顶") : ""
        card.setAccessibilityLabel("\(result.item.name)，\(appearance.details)\(pinnedText)")
    }

    private func updateColors() {
        card.fillColor = isSelected ? .selectedContentBackgroundColor : .controlBackgroundColor.withAlphaComponent(0.55)
        nameLabel.textColor = isSelected ? .alternateSelectedControlTextColor : .labelColor
        details.textColor = isSelected ? .alternateSelectedControlTextColor : .secondaryLabelColor
        icon.contentTintColor = isSelected ? .alternateSelectedControlTextColor : .secondaryLabelColor
        pin.contentTintColor = icon.contentTintColor
    }
}
#endif
