#if os(macOS)
import Combine
import MacToolsCore

/// Coordinates authorized discovery and retains only a current, explicitly selected keyboard.
@MainActor
final class LocalKeyboardHandler: ObservableObject {
    @Published private(set) var selection = LocalKeyboardSelection()
    @Published private(set) var authorized = false
    @Published private(set) var refreshing = false
    @Published private(set) var problem: String?
    private let keyboard = KeyboardHIDAdapter()
    private var visible = false
    private var sleeping = false
    private var refreshTask: Task<Void, Never>?

    func setVisible(_ visible: Bool) {
        self.visible = visible
        if visible { refresh() }
        else { cancelRefresh() }
    }

    func setSleeping(_ sleeping: Bool) {
        self.sleeping = sleeping
        if sleeping {
            cancelRefresh()
            selection.replace(with: [])
        } else {
            refresh()
        }
    }

    func refresh() {
        guard visible, !sleeping else { return }
        authorized = keyboard.authorized
        guard authorized else {
            cancelRefresh()
            selection.replace(with: [])
            return
        }
        guard refreshTask == nil else { return }
        problem = nil
        refreshing = true
        refreshTask = Task { [weak self, keyboard] in
            let result = await Task.detached(priority: .userInitiated) { try keyboard.devices() }.result
            guard let self, !Task.isCancelled else { return }
            self.refreshing = false
            self.refreshTask = nil
            self.authorized = keyboard.authorized
            guard self.authorized else {
                self.selection.replace(with: [])
                return
            }
            switch result {
            case .success(let devices):
                self.selection.replace(with: devices)
            case .failure:
                self.selection.replace(with: [])
                self.problem = "无法读取外接键盘。请检查连接和输入监控权限。"
            }
        }
    }

    func select(_ id: UInt64?) {
        guard !refreshing, keyboard.authorized else {
            refresh()
            return
        }
        selection.select(id)
    }

    func requestPermission() {
        keyboard.requestAccess()
        refresh()
    }

    func openPrivacySettings() {
        if !keyboard.openPrivacySettings() {
            problem = "请在「隐私与安全性 → 输入监控」中检查授权。"
        }
    }

    private func cancelRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
        refreshing = false
    }
}
#endif
