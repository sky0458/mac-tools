#if os(macOS)
import AppKit

/// Binds the arrow to the ordinary divider so macOS reorders them together.
@MainActor
final class MenuBarVisibilityButton: NSObject {
    static let length: CGFloat = 26

    var onToggle: ((Bool) -> Void)?
    private weak var button: NSStatusBarButton?
    private var trailingImage: NSImageView?
    private var isExpanded: Bool?

    func attach(to button: NSStatusBarButton, expanded: Bool, alignRight: Bool) {
        detach()
        self.button = button
        button.target = self
        button.action = #selector(press(_:))
        button.sendAction(on: .leftMouseUp)

        if alignRight {
            // The legacy spacer grows to the left. Keep the control at its visible edge.
            button.image = nil
            let image = StatusImageView()
            image.imageScaling = .scaleNone
            image.contentTintColor = .labelColor
            image.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(image)
            NSLayoutConstraint.activate([
                image.trailingAnchor.constraint(equalTo: button.trailingAnchor),
                image.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: Self.length),
                image.heightAnchor.constraint(equalToConstant: 18),
            ])
            trailingImage = image
        }
        setExpanded(expanded)
    }

    func setExpanded(_ expanded: Bool) {
        guard let button, isExpanded != expanded else { return }
        isExpanded = expanded
        let artwork = expanded ? StatusItemArtwork.collapseHiddenItems : StatusItemArtwork.expandHiddenItems
        if let trailingImage { trailingImage.image = artwork }
        else { button.image = artwork }
        let title = expanded ? localized("收起菜单栏项目") : localized("展开隐藏项目")
        button.setAccessibilityLabel(title)
        button.toolTip = title + " · " + localized("⌥ 点击切换全部")
    }

    func detach() {
        button?.target = nil
        button?.action = nil
        button?.image = nil
        trailingImage?.removeFromSuperview()
        trailingImage = nil
        button = nil
        isExpanded = nil
    }

    @objc private func press(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let modifiers = event?.modifierFlags ?? []
        guard !modifiers.contains(.command) else { return }
        if trailingImage != nil, let event, event.type == .leftMouseUp,
           sender.convert(event.locationInWindow, from: nil).x < sender.bounds.maxX - Self.length { return }
        onToggle?(modifiers.contains(.option))
    }
}

@MainActor
private final class StatusImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
#endif
