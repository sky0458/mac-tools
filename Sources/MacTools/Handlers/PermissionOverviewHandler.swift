#if os(macOS)
import Combine

@MainActor
final class PermissionOverviewHandler: ObservableObject {
    @Published private(set) var accessibilityGranted = false
    @Published private(set) var inputMonitoringGranted = false
    @Published private(set) var problem: String?

    func refresh() {
        accessibilityGranted = AccessibilityAdapter().granted
        inputMonitoringGranted = KeyboardHIDAdapter().authorized
    }

    func open(_ pane: PrivacySettingsPane) {
        problem = pane.open() ? nil : localized("无法打开系统设置。请前往「隐私与安全性」。")
    }
}
#endif
