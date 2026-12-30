#if os(macOS)
import Combine
import Foundation
import MacToolsCore

@MainActor
final class MenuBarAccessHandler: ObservableObject {
    @Published private(set) var settings = SavedSettings()
    @Published private(set) var authorized = false
    @Published private(set) var problem: String?
    private var settingsLoaded = false
    private var recoveryNeeded = false
    private let repository: SettingsRepository?
    private let accessibility = AccessibilityAdapter()

    init() {
        repository = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first.map { SettingsRepository(file: $0.appendingPathComponent("MacTools/settings.json")) }
    }

    var status: ModuleStatus {
        ModuleStatus(enabled: settings.menuBarEnabled, authorized: authorized,
                     runtime: recoveryNeeded ? .needsAttention : .idle)
    }

    func refresh() {
        authorized = accessibility.granted
        guard !settingsLoaded else { return }
        do {
            guard let repository else { throw CocoaError(.fileNoSuchFile) }
            settings = try repository.read()
            settingsLoaded = true
            recoveryNeeded = false
            problem = nil
        } catch {
            recoveryNeeded = true
            problem = "无法读取保存的设置。现有设置已保留。"
        }
    }

    func setEnabled(_ enabled: Bool) {
        refresh()
        guard settingsLoaded, let repository else { return }
        let next = SavedSettings(menuBarEnabled: enabled)
        do {
            try repository.save(next)
            settings = next
            recoveryNeeded = false
            problem = nil
        } catch {
            recoveryNeeded = true
            problem = "无法保存更改，已保留原来的选择。"
        }
    }

    func openPrivacySettings() {
        if !accessibility.openPrivacySettings() {
            problem = "无法打开系统设置。可手动前往「隐私与安全性 → 辅助功能」。"
        }
    }
}
#endif
