#if os(macOS)
import Combine
import Foundation
import MacToolsCore

@MainActor
final class MenuBarAccessHandler: ObservableObject {
    @Published private(set) var settings = SavedSettings()
    @Published private(set) var authorized = false
    @Published private(set) var problem: String?
    @Published private var running = false
    private var settingsLoaded = false
    private var recoveryNeeded = false
    private let repository: SettingsRepository?
    private let accessibility = AccessibilityAdapter()
    private let onDisabled: () -> Void

    init(onDisabled: @escaping () -> Void) {
        repository = SettingsFile.repository()
        self.onDisabled = onDisabled
    }

    var status: ModuleStatus {
        ModuleStatus(enabled: settings.menuBarEnabled, authorized: authorized,
                     runtime: recoveryNeeded ? .needsAttention : (running ? .running : .idle))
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

    func showShelvingState(_ active: Bool) {
        running = active
    }

    func setEnabled(_ enabled: Bool) {
        refresh()
        guard settingsLoaded, let repository else { return }
        do {
            settings = try repository.update { $0.menuBarEnabled = enabled }
            recoveryNeeded = false
            problem = nil
            if !enabled { onDisabled() }
        } catch {
            recoveryNeeded = true
            problem = "无法保存更改，已保留原来的选择。"
        }
    }

    func setCollapseDelay(_ delay: Int) {
        refresh()
        guard settingsLoaded, let repository else { return }
        do {
            settings = try repository.update { $0.menuBarCollapseDelay = min(max(delay, 2), 30) }
            problem = nil
        } catch {
            problem = "无法保存自动收起延时。"
        }
    }

    func openPrivacySettings() {
        if !accessibility.openPrivacySettings() {
            problem = "无法打开系统设置。可手动前往「隐私与安全性 → 辅助功能」。"
        }
    }
}
#endif
