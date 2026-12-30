#if os(macOS)
import ApplicationServices
import AppKit

@MainActor
struct AccessibilityAdapter {
    var granted: Bool { AXIsProcessTrusted() }

    func openPrivacySettings() -> Bool {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        else { return false }
        return NSWorkspace.shared.open(url)
    }
}
#endif
