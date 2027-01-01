#if os(macOS)
import ApplicationServices

@MainActor
struct AccessibilityAdapter {
    var granted: Bool { AXIsProcessTrusted() }

    func openPrivacySettings() -> Bool {
        PrivacySettingsPane.accessibility.open()
    }
}
#endif
