#if os(macOS)
import Foundation
import MacToolsCore

enum SettingsFile {
    static func repository() -> SettingsRepository? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first.map { SettingsRepository(file: $0.appendingPathComponent("MacTools/settings.json")) }
    }
}
#endif
