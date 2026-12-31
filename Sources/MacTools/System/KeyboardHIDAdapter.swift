#if os(macOS)
import AppKit
import KeyboardHIDBridge
import MacToolsCore

struct KeyboardHIDAdapter: Sendable {
    private enum Failure: Error {
        case inventoryUnavailable
    }

    var authorized: Bool { MKInputMonitoringGranted() }

    func requestAccess() { _ = MKRequestInputMonitoring() }

    func devices() throws -> [LocalKeyboardDevice] {
        try autoreleasepool {
            guard let data = MKExternalKeyboardsJSON() else { throw Failure.inventoryUnavailable }
            return try JSONDecoder().decode([LocalKeyboardDevice].self, from: data)
        }
    }

    @MainActor
    func openPrivacySettings() -> Bool {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
        else { return false }
        return NSWorkspace.shared.open(url)
    }
}
#endif
