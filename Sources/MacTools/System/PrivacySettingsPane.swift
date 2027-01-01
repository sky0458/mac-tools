#if os(macOS)
import AppKit

enum PrivacySettingsPane: String {
    case accessibility = "Privacy_Accessibility"
    case inputMonitoring = "Privacy_ListenEvent"
    case automation = "Privacy_Automation"

    @MainActor
    func open() -> Bool {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(rawValue)") else { return false }
        return NSWorkspace.shared.open(url)
    }
}
#endif
