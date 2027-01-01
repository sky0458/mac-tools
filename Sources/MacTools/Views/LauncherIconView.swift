#if os(macOS)
import AppKit
import MacToolsCore

@MainActor
final class LauncherIconView: NSImageView {
    private var pending: Task<Void, Never>?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            pending?.cancel()
            pending = nil
            image = nil
        }
    }

    func show(_ result: LauncherSearchResult, placeholder: String, using loader: LauncherIconLoader?) {
        pending?.cancel()
        pending = nil
        image = NSImage(systemSymbolName: placeholder, accessibilityDescription: nil)
        guard let loader else { return }
        let item = result.item
        pending = Task { [weak self] in
            let icon = await loader.icon(for: item)
            guard let self, !Task.isCancelled else { return }
            if let icon { self.image = icon }
            self.pending = nil
        }
    }
}
#endif
